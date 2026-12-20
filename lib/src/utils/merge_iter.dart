// `MergePhase.mapIter` and `MergePhase.listIter` iteration handlers for `_MergeSession`.
//
// Responsibilities:
// - Implements `_stepMapIter`: live container replacement and widening,
//   synthesized numeric-slot key resolution, collision appending vs child-frame
//   recursion, post-key metadata propagation, and map-frame finalization.
// - Implements `_stepListIter`: positional list/set element merging, sparse-list
//   promotion and alias rewiring, `Set` element compaction, and list-limit
//   finalization.
//
// Dependencies: `_MergeSession` (`merge.dart`), `metadata.dart`,
// `list_limits.dart`, `map_keys.dart`, `copy.dart`, `compact.dart`,
// `SparseList`, `Undefined`, and `_countWork`.

part of '../utils.dart';

extension _MergeIter on _MergeSession {
  void _stepMapIter(final MergeFrame frame) {
    final Set<Object>? copiedContainers = this.copiedContainers;
    final Map<Object, Object>? widenedReplacements = this.widenedReplacements;

    Map<dynamic, dynamic> mergeTarget =
        _resolveReplacement(frame.mergeTarget!, widenedReplacements)
            as Map<dynamic, dynamic>;
    frame.mergeTarget = mergeTarget;
    final Map<dynamic, dynamic>? liveSourceMap = frame.sourceMap != null
        ? _resolveReplacement(frame.sourceMap!, widenedReplacements)
            as Map<dynamic, dynamic>
        : null;
    bool liveSourceIsPure = frame.sourceIsPureIdentity ||
        (liveSourceMap != null && _isPureIdentityMap(liveSourceMap));
    if (liveSourceIsPure) {
      frame.sourceIsPureIdentity = true;
    }
    if (liveSourceMap != null &&
        !identical(liveSourceMap, frame.lastCheckedSourceMap)) {
      frame.lastCheckedSourceMap = liveSourceMap;
      final _MapKeyMode liveTargetMode = _mapKeyMode(mergeTarget);
      final _MapKeyMode liveSourceMode = _mapKeyMode(liveSourceMap);
      if (liveSourceMode == _MapKeyMode.pureIdentity) {
        liveSourceIsPure = true;
        frame.sourceIsPureIdentity = true;
      }
      final _MapKeyMode combinedLiveMode =
          _combineKeyModes(liveTargetMode, liveSourceMode);
      if (combinedLiveMode != liveTargetMode) {
        final Map<dynamic, dynamic> widened = _createDestinationMap(
          combinedLiveMode,
          stringKeyed: mergeTarget is Map<String, dynamic> &&
              liveSourceMap is Map<String, dynamic>,
        );
        assert(_countWork(mergeTarget.length));
        for (final MapEntry<dynamic, dynamic> entry in mergeTarget.entries) {
          widened[entry.key] = entry.value;
        }
        _copyMapMetadata(mergeTarget, widened);
        if (copiedContainers != null &&
            copiedContainers.contains(mergeTarget)) {
          copiedContainers.add(widened);
          if (widenedReplacements != null) {
            widenedReplacements[mergeTarget] = widened;
          }
          onTargetWidened(mergeTarget, widened);
        }
        mergeTarget = widened;
        frame.mergeTarget = widened;
      }
    }

    if (frame.sourceKeyIndex < frame.sourceKeys!.length) {
      final int keyPos = frame.sourceKeyIndex++;
      final dynamic rawKey = frame.sourceKeys![keyPos];
      final dynamic rawEntryValue = liveSourceMap != null
          ? liveSourceMap[rawKey]
          : frame.sourceList![frame.sourceListIndices![keyPos]];
      final dynamic entryValue =
          _resolveReplacement(rawEntryValue, widenedReplacements);
      dynamic targetKey = rawKey;

      final bool sourceCurrentlyOverflow =
          liveSourceMap != null && _isOverflow(liveSourceMap);
      if (rawKey is String &&
          !liveSourceIsPure &&
          !mergeTarget.containsKey(rawKey) &&
          frame.preExistingUniqueStringKeys != null &&
          (frame.sourceMap == null ||
              _isOverflow(mergeTarget) ||
              sourceCurrentlyOverflow ||
              _isConflict(mergeTarget))) {
        bool isSynthesizedSlot = _parseCanonicalIndex(rawKey) != null;
        if (!isSynthesizedSlot && _isOverflow(mergeTarget)) {
          if (_parseLiveGeneratedIndex(mergeTarget, rawKey) != null) {
            isSynthesizedSlot = true;
          } else {
            final Set<BigInt>? liveGen = _overflowGeneratedIndices[mergeTarget];
            if (liveGen != null && liveGen.isNotEmpty) {
              final int maxDigits =
                  _getOverflowIndex(mergeTarget).toString().length;
              final BigInt? genIdx =
                  _parseBoundedGeneratedIndex(rawKey, maxDigits);
              if (genIdx != null && liveGen.contains(genIdx)) {
                isSynthesizedSlot = true;
              }
            }
          }
        }
        if (!isSynthesizedSlot &&
            sourceCurrentlyOverflow &&
            _parseLiveGeneratedIndex(liveSourceMap, rawKey) != null) {
          isSynthesizedSlot = true;
        }
        if (isSynthesizedSlot) {
          final String? existingRef =
              frame.preExistingUniqueStringKeys![rawKey];
          if (existingRef != null) {
            targetKey = existingRef;
          }
        }
      }

      if (mergeTarget.containsKey(targetKey)) {
        final dynamic childTarget = mergeTarget[targetKey];
        if (frame.appendCollisions &&
            !(_isMergeContainer(childTarget) &&
                _isMergeContainer(entryValue))) {
          // Taken index, not two containers: append after the highest one.
          final bool exactScan = _needsExactStringKeyScan(mergeTarget);
          final (BigInt nextIndex, String nextKey) = _nextFreeIndex(
            mergeTarget,
            _getOverflowIndex(mergeTarget),
            liveNumericKeys:
                exactScan ? getLiveUniqueNumericKeys(mergeTarget) : null,
            assumeDirectContainsKey: !exactScan,
          );
          mergeTarget[nextKey] = entryValue;
          recordLiveNumericKey(mergeTarget, nextKey);
          _setOverflowIndex(mergeTarget, nextIndex);
          _recordOverflowGenerated(mergeTarget, nextIndex, nextKey);
          return;
        }
        frame.hasPendingWriteKey = true;
        frame.pendingWriteKey = targetKey;
        stack.add(
          MergeFrame(
            target: childTarget,
            source: entryValue,
            options: frame.options,
            onResult: (final dynamic value) {
              final dynamic writeKey = frame.pendingWriteKey;
              frame.hasPendingWriteKey = false;
              frame.pendingWriteKey = null;
              final Map<dynamic, dynamic> activeTarget = _resolveReplacement(
                frame.mergeTarget!,
                widenedReplacements,
              ) as Map<dynamic, dynamic>;
              frame.mergeTarget = activeTarget;
              activeTarget[writeKey] = value;
              recordLiveNumericKey(activeTarget, writeKey);
              final Map<dynamic, dynamic>? activeSource =
                  frame.sourceMap != null
                      ? _resolveReplacement(
                          frame.sourceMap!,
                          widenedReplacements,
                        ) as Map<dynamic, dynamic>
                      : null;
              _applyPostKeyMetadata(
                activeTarget,
                activeSource,
                rawKey,
                writeKey,
                appendCollisions: frame.appendCollisions,
              );
            },
          ),
        );
        return;
      }

      mergeTarget[targetKey] = entryValue;
      recordLiveNumericKey(mergeTarget, targetKey);
      _applyPostKeyMetadata(
        mergeTarget,
        liveSourceMap,
        rawKey,
        targetKey,
        appendCollisions: frame.appendCollisions,
      );
      if (frame.appendCollisions &&
          (rawKey is! String ||
              (_parseCanonicalIndex(rawKey) == null &&
                  _parseLiveGeneratedIndex(mergeTarget, targetKey) == null))) {
        _markNamedOverflow(mergeTarget);
      }
      return;
    }

    if (!frame.appendCollisions &&
        liveSourceMap != null &&
        _isOverflow(liveSourceMap)) {
      final BigInt sMax = _getOverflowIndex(liveSourceMap);
      if (!_isOverflow(mergeTarget)) {
        _markOverflowBigInt(
          mergeTarget,
          _maxCanonicalNumericIndex(mergeTarget, sMax),
        );
      } else if (sMax > _getOverflowIndex(mergeTarget)) {
        _setOverflowIndex(mergeTarget, sMax);
      }
    }

    // An object merged into an overflow map makes it an object past
    // `listLimit`, no longer a stand-in for an array.
    if (!frame.appendCollisions &&
        frame.sourceKeys!.isNotEmpty &&
        _isOverflow(mergeTarget)) {
      _markNamedOverflow(mergeTarget);
    }

    releaseActivePair(frame);
    stack.removeLast();
    frame.onResult(mergeTarget);
  }

  void _stepListIter(final MergeFrame frame) {
    final Map<Object, Object>? copyMemo = this.copyMemo;
    final Set<Object>? copiedContainers = this.copiedContainers;
    final Map<Object, Object>? widenedReplacements = this.widenedReplacements;

    List<dynamic> targetList = frame.targetList!;
    if (frame.listIndex >= frame.sourceListLength) {
      releaseActivePair(frame);
      if (frame.targetIsSet) {
        stack.removeLast();
        final Set<dynamic> out = <dynamic>{};
        final Map<Object, Object>? setCopies =
            copiedContainers == null ? Map<Object, Object>.identity() : null;
        final Set<Object>? setClean =
            copiedContainers == null ? Set<Object>.identity() : null;
        for (final int i in _definedIndices(targetList)) {
          final dynamic el = targetList[i];
          if (el is! Undefined) {
            out.add(
              copiedContainers != null
                  ? el
                  : _compactForSet(el, copies: setCopies, clean: setClean),
            );
          }
        }
        copiedContainers?.add(out);
        frame.onResult(out);
        return;
      }
      if (frame.options != null &&
          targetList.length > frame.options!.listLimit &&
          _countDefinedElements(targetList) > frame.options!.listLimit) {
        if (frame.options!.throwOnLimitExceeded) {
          _throwListLimitExceeded(frame.options!.listLimit);
        }
        final Map<String, dynamic> overflow = _markOverflow(
          _createDefinedIndexMap(targetList),
          targetList.length - 1,
        );
        stack.removeLast();
        frame.onResult(overflow);
        return;
      }
      if (frame.options?.parseLists == false &&
          _hasUndefinedHoles(targetList)) {
        stack.removeLast();
        frame.onResult(_createDefinedIndexMap(targetList));
        return;
      }
      if (frame.targetConflictIndex != null) {
        _markConflict(targetList, frame.targetConflictIndex!);
      }
      stack.removeLast();
      frame.onResult(targetList);
      return;
    }

    assert(_countWork(1));
    final int position = frame.listIndex++;
    final int idx = frame.sourceList is SparseList
        ? frame.sourceListIndices![position]
        : position;
    final dynamic rawItem =
        _resolveReplacement(frame.sourceList![idx], widenedReplacements);
    if (rawItem is Undefined) {
      return;
    }
    final dynamic item = frame.copySourceElements
        ? _copyInputValue(rawItem, copyMemo!, copiedContainers)
        : rawItem;

    if (idx < targetList.length && targetList[idx] is! Undefined) {
      final dynamic childTarget = targetList[idx];
      if (_isMergeContainer(childTarget) && _isMergeContainer(item)) {
        stack.add(
          MergeFrame(
            target: childTarget,
            source: item,
            options: frame.options,
            onResult: (final dynamic value) {
              final List<dynamic> liveTarget = frame.targetList!;
              liveTarget[idx] = value;
            },
          ),
        );
        return;
      }
      targetList.add(item);
      return;
    }

    // A wide gap (or repeated striding past `_maxPaddedGap`) in a list of our
    // own — or in a temporary positional Set buffer — is kept sparse instead
    // of padded with holes. Input-copied lists retain their `origin` identity
    // so aliases and cycles stay intact on compaction.
    final bool canPromoteTarget = targetList is! SparseList &&
        (frame.targetIsSet ||
            (copiedContainers != null &&
                copiedContainers.contains(targetList)));
    if (canPromoteTarget &&
        (idx - targetList.length > _maxPaddedGap ||
            (idx > targetList.length && targetList.length >= _maxPaddedGap))) {
      final List<dynamic> oldList = targetList;
      final bool mayBeAliased = _copiedInputList[oldList] == true;
      final SparseList sparse = SparseList.from(
        oldList,
        origin: mayBeAliased ? oldList : null,
      );
      if (_isConflict(oldList)) {
        _markConflict(sparse, _getConflictIndex(oldList));
      }
      if (mayBeAliased) {
        rewireSparseList(oldList, sparse);
      }
      targetList = sparse;
      if (!frame.targetIsSet) copiedContainers?.add(targetList);
      frame.targetList = targetList;
    }
    if (targetList is SparseList) {
      targetList.put(idx, item);
      return;
    }
    while (targetList.length < idx) {
      assert(_countWork(1));
      targetList.add(const Undefined());
    }
    if (targetList.length == idx) {
      targetList.add(item);
    } else {
      targetList[idx] = item;
    }
  }
}
