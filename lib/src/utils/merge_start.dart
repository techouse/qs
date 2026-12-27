// `MergePhase.start` source-first dispatch handlers for `_MergeSession`.
//
// Responsibilities:
// - Implements `_stepStart` and its strict source-first dispatch sub-steps
//   (`_startNonMapSource` -> iterable/map/other target, `_startNonMapTarget`
//   -> iterable/overflow-shift/combined, and `_startMapMap`).
// - Branch order is strictly source-first; reordering overlapping
//   `Undefined`, `null`, `Iterable`, `List`, `Set`, `SparseList`, `Map`,
//   overflow, or conflict checks changes merge semantics.
//
// Dependencies: `_MergeSession` (`merge.dart`), `metadata.dart`,
// `list_limits.dart`, `map_keys.dart`, `copy.dart`, `SparseList`,
// `Undefined`, `Utils.maxSafeArrayIndex`, and `_countWork`.

part of '../utils.dart';

extension _MergeStart on _MergeSession {
  void _stepStart(final MergeFrame frame) {
    final dynamic currentTarget =
        _resolveReplacement(frame.target, widenedReplacements);
    final dynamic currentSource =
        _resolveReplacement(frame.source, widenedReplacements);

    // Only the absence of a value merges to nothing: `null`, `''`, `0` and
    // `false` are values to merge, like any other (Node qs 6.17.2).
    if (currentSource is Undefined) {
      stack.removeLast();
      frame.onResult(currentTarget);
      return;
    }

    if (currentSource is! Map) {
      _startNonMapSource(frame, currentTarget, currentSource);
      return;
    }

    if (currentTarget == null || currentTarget is! Map) {
      _startNonMapTarget(frame, currentTarget, currentSource);
      return;
    }

    _startMapMap(frame, currentTarget, currentSource);
  }

  void _startNonMapSource(
    final MergeFrame frame,
    final dynamic currentTarget,
    final dynamic currentSource,
  ) {
    if (currentTarget is Iterable) {
      _startNonMapSourceIterableTarget(frame, currentTarget, currentSource);
    } else if (currentTarget is Map) {
      _startNonMapSourceMapTarget(frame, currentTarget, currentSource);
    } else {
      _startNonMapSourceOtherTarget(frame, currentTarget, currentSource);
    }
  }

  void _startNonMapSourceIterableTarget(
    final MergeFrame frame,
    final Iterable<dynamic> currentTarget,
    final dynamic currentSource,
  ) {
    final Map<Object, Object>? copyMemo = this.copyMemo;
    final Set<Object>? copiedContainers = this.copiedContainers;
    final Map<Object, Object>? widenedReplacements = this.widenedReplacements;

    if (currentSource is Iterable) {
      if (!enterActivePair(frame, currentTarget, currentSource)) {
        stack.removeLast();
        frame.onResult(currentTarget);
        return;
      }
      final bool copyTargetElements =
          copyMemo != null && currentTarget is! List;
      final bool canReuseList = copiedContainers != null &&
          currentTarget is List &&
          copiedContainers.contains(currentTarget);
      final List<dynamic> targetList = copyTargetElements
          ? <dynamic>[
              for (final dynamic el
                  in budget?.watched(currentTarget) ?? currentTarget)
                _resolveReplacement(
                  copiedContainers != null &&
                          el is Object &&
                          copiedContainers.contains(el)
                      ? el
                      : _copyInputValue(el, copyMemo, copiedContainers, budget),
                  widenedReplacements,
                ),
            ]
          : canReuseList
              ? currentTarget
              : currentTarget is List
                  ? List<dynamic>.of(currentTarget)
                  : <dynamic>[
                      for (final dynamic el
                          in budget?.watched(currentTarget) ?? currentTarget)
                        el,
                    ];
      final List<dynamic> sourceList = currentSource is List
          ? (identical(targetList, currentSource)
              ? (currentSource is SparseList
                  ? currentSource.cloneDetached()
                  : List<dynamic>.of(currentSource))
              : currentSource)
          : <dynamic>[
              for (final dynamic el
                  in budget?.watched(currentSource) ?? currentSource)
                el,
            ];
      if (!canReuseList) {
        assert(_countWork(targetList.length));
        budget?.read(currentTarget, targetList.length, targetList);
        frame.counted = targetList.length;
      }
      if (!canReuseList && currentTarget is! Set && copiedContainers != null) {
        // A copy made here is ours, so later merges can extend it in place.
        copiedContainers.add(targetList);
      }

      frame.targetList = targetList;
      frame.sourceList = sourceList;
      frame.sourceListLength = sourceList.length;
      frame.targetIsSet = currentTarget is Set;
      frame.copySourceElements = copyMemo != null && currentSource is! List;
      frame.targetConflictIndex =
          (currentTarget is List && _isConflict(currentTarget))
              ? _getConflictIndex(currentTarget)
              : null;
      // Only the defined elements of a sparse source need a visit.
      if (sourceList is SparseList) {
        frame.sourceListIndices =
            sourceList.definedIndices.toList(growable: false);
        frame.sourceListLength = frame.sourceListIndices!.length;
      }
      budget?.read(currentSource, frame.sourceListLength, sourceList);
      frame.counted += frame.sourceListLength;
      frame.listIndex = 0;
      frame.phase = MergePhase.listIter;
      return;
    }

    if (currentTarget is List) {
      final int nextIndex = currentTarget.length;
      final bool mayBeFull =
          frame.options != null && nextIndex >= frame.options!.listLimit;
      // One list, however many steps below read it.
      budget?.note(currentTarget, nextIndex);
      if (mayBeFull) _pass(frame, _scannedCount(currentTarget));
      if (mayBeFull &&
          _countDefinedElements(currentTarget) >= frame.options!.listLimit) {
        if (frame.options!.throwOnLimitExceeded) {
          _throwListLimitExceeded(frame.options!.listLimit);
        }
        _pass(frame, _definedCount(currentTarget));
        final Map<String, dynamic> overflow =
            _createDefinedIndexMap(currentTarget);
        overflow[nextIndex.toString()] = currentSource;
        stack.removeLast();
        frame.onResult(_markOverflow(overflow, nextIndex));
        return;
      }
      if (frame.options?.parseLists == false) {
        _pass(frame, _scannedCount(currentTarget));
      }
      final bool willPromoteSparse = frame.options?.parseLists == false &&
          _hasUndefinedHoles(currentTarget);
      if (willPromoteSparse) {
        _pass(frame, currentTarget.length);
        final List<dynamic> merged = List<dynamic>.of(currentTarget)
          ..add(currentSource);
        stack.removeLast();
        frame.onResult(_createDefinedIndexMap(merged));
        return;
      }
      final bool canReuseList =
          copiedContainers != null && copiedContainers.contains(currentTarget);
      final List<dynamic> merged = canReuseList
          ? (currentTarget..add(currentSource))
          : (List<dynamic>.of(currentTarget)..add(currentSource));
      if (!canReuseList) {
        assert(_countWork(merged.length));
        _pass(frame, currentTarget.length);
        copiedContainers?.add(merged);
      }
      if (!canReuseList && _isConflict(currentTarget)) {
        _markConflict(merged, _getConflictIndex(currentTarget));
      }
      stack.removeLast();
      frame.onResult(merged);
      return;
    }

    if (currentTarget is Set) {
      // Counted as they are read: a set of the caller may have no length, and
      // may tell elements apart that the copy holds for equal.
      int read = 0;
      final Set<dynamic> merged = <dynamic>{};
      for (final dynamic el
          in budget?.watched(currentTarget) ?? currentTarget) {
        read++;
        merged.add(
          _resolveReplacement(
            copiedContainers != null &&
                    el is Object &&
                    copiedContainers.contains(el)
                ? el
                : copyMemo != null
                    ? _copyInputValue(el, copyMemo, copiedContainers, budget)
                    : el,
            widenedReplacements,
          ),
        );
      }
      budget?.read(currentTarget, read);
      merged.add(currentSource);
      copiedContainers?.add(merged);
      stack.removeLast();
      frame.onResult(merged);
      return;
    }

    stack.removeLast();
    frame.onResult(_limitedPair(currentTarget, currentSource, frame.options));
  }

  void _startNonMapSourceMapTarget(
    final MergeFrame frame,
    final Map<dynamic, dynamic> currentTarget,
    final dynamic currentSource,
  ) {
    final Map<Object, Object>? copyMemo = this.copyMemo;
    final Set<Object>? copiedContainers = this.copiedContainers;

    if (currentSource is Iterable) {
      if (!enterActivePair(frame, currentTarget, currentSource)) {
        stack.removeLast();
        frame.onResult(currentTarget);
        return;
      }
      if (currentSource is List) {
        final _MapKeyMode targetMode = _mapKeyMode(currentTarget);
        final bool targetIsCopied = copiedContainers != null &&
            copiedContainers.contains(currentTarget);
        final Map<dynamic, dynamic> mergeTarget = targetIsCopied
            ? currentTarget
            : _createDestinationMap(
                targetMode,
                stringKeyed: currentTarget is Map<String, dynamic>,
              );
        if (!targetIsCopied) {
          assert(_countWork(currentTarget.length));
          budget?.read(currentTarget, currentTarget.length);
          for (final MapEntry<dynamic, dynamic> entry
              in currentTarget.entries) {
            mergeTarget[entry.key] = entry.value;
          }
          _copyMapMetadata(currentTarget, mergeTarget);
          // The copy is ours: later merges may extend it in place.
          copiedContainers?.add(mergeTarget);
        }
        final List<int> definedIndices = <int>[];
        final List<String> definedKeys = <String>[];
        assert(_countWork(_definedCount(currentSource)));
        for (final int i in _definedIndices(currentSource)) {
          if (currentSource[i] is! Undefined) {
            definedIndices.add(i);
            definedKeys.add(i.toString());
          }
        }
        budget?.read(currentSource, _definedCount(currentSource));
        final bool destIsPureIdentity = targetMode == _MapKeyMode.pureIdentity;
        frame.sourceIsPureIdentity = false;
        if (destIsPureIdentity && definedKeys.isNotEmpty) {
          frame.preExistingUniqueStringKeys =
              capturePreExistingUniqueNumericKeys(
            mergeTarget,
            definedKeys,
          );
        }
        // An overflow map standing for an array takes an array the way
        // an array does (see `MergeFrame.appendCollisions`).
        frame.appendCollisions =
            _isOverflow(currentTarget) && !_isNamedOverflow(currentTarget);
        frame.mergeTarget = mergeTarget;
        frame.sourceMap = null;
        frame.lastCheckedSourceMap = null;
        frame.sourceList = currentSource;
        frame.sourceListIndices = definedIndices;
        frame.sourceKeys = definedKeys;
        frame.sourceKeyIndex = 0;
        frame.phase = MergePhase.mapIter;
        return;
      }
      final bool copySourceElements = copyMemo != null;
      final Map<String, dynamic> sourceMap = <String, dynamic>{};
      int read = 0;
      for (final dynamic item
          in budget?.watched(currentSource) ?? currentSource) {
        final int i = read++;
        if (item is! Undefined) {
          sourceMap[i.toString()] = copySourceElements
              ? _copyInputValue(item, copyMemo, copiedContainers, budget)
              : item;
        }
      }
      // An `Undefined` is left out, but was read like the rest.
      budget?.read(currentSource, read, sourceMap.values);
      frame.source = sourceMap;
      frame.phase = MergePhase.start;
      return;
    }

    if (_isOverflow(currentTarget)) {
      final Map<dynamic, dynamic> appendTarget =
          _owned(currentTarget, copyMemo, copiedContainers);
      if (!identical(appendTarget, currentTarget)) {
        budget?.read(currentTarget, currentTarget.length);
      }
      final bool exactScan = _needsExactStringKeyScan(appendTarget);
      final (BigInt newIndex, String newKeyStr) = _nextFreeIndex(
        appendTarget,
        _getOverflowIndex(appendTarget),
        liveNumericKeys:
            exactScan ? getLiveUniqueNumericKeys(appendTarget) : null,
        assumeDirectContainsKey: !exactScan,
      );
      appendTarget[newKeyStr] = currentSource;
      recordLiveNumericKey(appendTarget, newKeyStr);
      _setOverflowIndex(appendTarget, newIndex);
      _recordOverflowGenerated(appendTarget, newIndex, newKeyStr);
      stack.removeLast();
      frame.onResult(appendTarget);
      return;
    }

    if ((frame.options?.strictMerge ?? true) && _isConflict(currentTarget)) {
      final Map<dynamic, dynamic> appendTarget =
          _owned(currentTarget, copyMemo, copiedContainers);
      if (!identical(appendTarget, currentTarget)) {
        budget?.read(currentTarget, currentTarget.length);
      }
      final bool exactScan = _needsExactStringKeyScan(appendTarget);
      final (BigInt nextConflict, String nextKeyStr) = _nextFreeIndex(
        appendTarget,
        _getConflictIndex(appendTarget),
        liveNumericKeys:
            exactScan ? getLiveUniqueNumericKeys(appendTarget) : null,
        assumeDirectContainsKey: !exactScan,
      );
      if (frame.options != null &&
          frame.options!.throwOnLimitExceeded &&
          nextConflict >= BigInt.from(frame.options!.listLimit)) {
        _throwListLimitExceeded(frame.options!.listLimit);
      }
      appendTarget[nextKeyStr] = currentSource;
      recordLiveNumericKey(appendTarget, nextKeyStr);
      _setConflictIndex(appendTarget, nextConflict, candidateKey: nextKeyStr);
      stack.removeLast();
      frame.onResult(appendTarget);
      return;
    }

    if (frame.options?.strictMerge ?? true) {
      final dynamic conflict = _limitedPair(
        currentTarget,
        currentSource,
        frame.options,
      );
      stack.removeLast();
      frame.onResult(
        conflict is List ? _markConflict(conflict, BigInt.one) : conflict,
      );
      return;
    }

    final String? key = _legacyScalarMergeKey(currentSource);
    if (key == null && currentSource != null && currentSource != '') {
      // A Date, a Uri or another opaque object is a value, not a key:
      // it pairs with the target instead of being dropped.
      stack.removeLast();
      frame.onResult(_limitedPair(currentTarget, currentSource, frame.options));
      return;
    }
    if (key == null || _isProtectedObjectKey(key)) {
      stack.removeLast();
      frame.onResult(currentTarget);
      return;
    }
    if (copiedContainers != null && copiedContainers.contains(currentTarget)) {
      currentTarget[key] = true;
      recordLiveNumericKey(currentTarget, key);
      stack.removeLast();
      frame.onResult(currentTarget);
      return;
    }
    final Map<dynamic, dynamic> mergeTarget = _createDestinationMap(
      _mapKeyMode(currentTarget),
      stringKeyed: currentTarget is Map<String, dynamic>,
    );
    assert(_countWork(currentTarget.length));
    budget?.read(currentTarget, currentTarget.length);
    for (final MapEntry<dynamic, dynamic> entry in currentTarget.entries) {
      mergeTarget[entry.key] = entry.value;
    }
    mergeTarget[key] = true;
    copiedContainers?.add(mergeTarget);
    stack.removeLast();
    frame.onResult(mergeTarget);
  }

  void _startNonMapSourceOtherTarget(
    final MergeFrame frame,
    final dynamic currentTarget,
    final dynamic currentSource,
  ) {
    final Map<Object, Object>? copyMemo = this.copyMemo;
    final Set<Object>? copiedContainers = this.copiedContainers;

    if (currentSource is Iterable) {
      final bool copySourceElements =
          copyMemo != null && currentSource is! List;
      if (currentSource is SparseList) {
        // The target goes first; the sparse elements move up by one.
        final SparseList shifted = SparseList(currentSource.length + 1)
          ..[0] = currentTarget;
        budget?.read(currentSource, currentSource.definedCount);
        for (final int i in currentSource.definedIndices) {
          shifted[i + 1] = currentSource[i];
        }
        copiedContainers?.add(shifted);
        stack.removeLast();
        frame.onResult(_enforceListLimit(
          shifted,
          frame.options,
          budget,
          counted: currentSource.definedCount,
        ));
        return;
      }
      int read = 0;
      final List<dynamic> merged = currentSource is List
          ? <dynamic>[currentTarget, ...currentSource]
          : <dynamic>[currentTarget];
      if (currentSource is! List) {
        for (final dynamic item
            in budget?.watched(currentSource) ?? currentSource) {
          read++;
          if (item is! Undefined) {
            merged.add(
              copySourceElements
                  ? _copyInputValue(item, copyMemo, copiedContainers, budget)
                  : item,
            );
          }
        }
      }
      // An `Undefined` is left out, but was read like the rest.
      budget?.read(
        currentSource,
        currentSource is List ? merged.length - 1 : read,
        merged,
      );
      stack.removeLast();
      frame.onResult(_enforceListLimit(
        merged,
        frame.options,
        budget,
        counted: merged.length - 1,
      ));
      return;
    }

    stack.removeLast();
    frame.onResult(_limitedPair(currentTarget, currentSource, frame.options));
  }

  void _startNonMapTarget(
    final MergeFrame frame,
    final dynamic currentTarget,
    final Map<dynamic, dynamic> currentSource,
  ) {
    final Map<Object, Object>? copyMemo = this.copyMemo;
    final Set<Object>? copiedContainers = this.copiedContainers;

    if (currentTarget is Iterable) {
      if (!enterActivePair(frame, currentTarget, currentSource)) {
        stack.removeLast();
        frame.onResult(currentTarget);
        return;
      }
      final _MapKeyMode sourceMode = _mapKeyMode(currentSource);
      final Map<dynamic, dynamic> mergeTarget = _createDestinationMap(
        sourceMode,
        stringKeyed: currentSource is Map<String, dynamic>,
      );
      copiedContainers?.add(mergeTarget);
      final bool copyTargetElements =
          copyMemo != null && currentTarget is! List;
      if (currentTarget is List) {
        assert(_countWork(_definedCount(currentTarget)));
      }
      final Iterable<(int, dynamic)> targetElements =
          currentTarget is SparseList
              ? currentTarget.definedIndices
                  .map((final int i) => (i, currentTarget[i]))
              : (budget?.watched(currentTarget) ?? currentTarget).indexed;
      int read = 0;
      for (final (int i, dynamic item) in targetElements) {
        read = i + 1;
        if (item is! Undefined) {
          mergeTarget[i.toString()] = copyTargetElements
              ? _copyInputValue(item, copyMemo, copiedContainers, budget)
              : item;
        }
      }
      budget?.read(
        currentTarget,
        currentTarget is List ? _definedCount(currentTarget) : read,
        mergeTarget.values,
      );
      if (currentTarget is List && _isConflict(currentTarget)) {
        _markConflict(mergeTarget, BigInt.from(currentTarget.length - 1));
      } else if (currentTarget is List && _isOverflow(currentSource)) {
        // An overflow map is an array past `listLimit`: an array that
        // meets it becomes one too, and the two merge as arrays.
        _markOverflowBigInt(
          mergeTarget,
          BigInt.from(currentTarget.length - 1),
        );
        frame.appendCollisions = true;
      }
      final List<dynamic> snapshotKeys =
          currentSource.keys.toList(growable: false);
      budget?.read(currentSource, snapshotKeys.length);
      frame.sourceIsPureIdentity = sourceMode == _MapKeyMode.pureIdentity;
      frame.mergeTarget = mergeTarget;
      frame.sourceMap = currentSource;
      frame.lastCheckedSourceMap = currentSource;
      frame.sourceKeys = snapshotKeys;
      frame.sourceKeyIndex = 0;
      frame.phase = MergePhase.mapIter;
      return;
    }

    if (_isOverflow(currentSource)) {
      _startScalarIntoOverflowMap(frame, currentTarget, currentSource);
      return;
    }

    stack.removeLast();
    final List<dynamic> combined = <dynamic>[
      if (currentTarget is! Undefined) currentTarget,
      currentSource,
    ];
    final dynamic limited = _enforceListLimit(combined, frame.options, budget);
    // A scalar meeting an object under `strictMerge` starts a conflict
    // list, so that later conflicts on the path append to it.
    frame.onResult(
      identical(limited, combined) &&
              currentTarget is! Undefined &&
              (frame.options?.strictMerge ?? true)
          ? _markConflict(combined, BigInt.from(combined.length - 1))
          : limited,
    );
  }

  void _startScalarIntoOverflowMap(
    final MergeFrame frame,
    final dynamic currentTarget,
    final Map<dynamic, dynamic> currentSource,
  ) {
    final _MapKeyMode mode = _mapKeyMode(currentSource);
    final Map<dynamic, dynamic> resultMap = _createDestinationMap(
      mode,
      stringKeyed: currentSource is Map<String, dynamic>,
    );
    copiedContainers?.add(resultMap);
    budget?.read(currentSource, currentSource.length);
    if (currentTarget is Undefined) {
      for (final MapEntry<dynamic, dynamic> entry in currentSource.entries) {
        resultMap[entry.key] = entry.value;
      }
      _copyMapMetadata(currentSource, resultMap);
      stack.removeLast();
      frame.onResult(resultMap);
      return;
    }
    // The target goes at 0. A source that already holds 0 is an
    // appended list and shifts by 1, but one without 0 (like `a[20]`
    // past `listLimit`) keeps the indices it was given.
    if (!currentSource.keys.any((final dynamic k) => k == '0')) {
      resultMap['0'] = currentTarget;
      for (final MapEntry<dynamic, dynamic> entry in currentSource.entries) {
        resultMap[entry.key] = entry.value;
      }
      _copyMapMetadata(currentSource, resultMap);
      stack.removeLast();
      frame.onResult(resultMap);
      return;
    }
    final BigInt sourceMax = _getOverflowIndex(currentSource);
    final BigInt shift = BigInt.one;
    final bool isPureIdentity = mode == _MapKeyMode.pureIdentity;
    final bool sourceUsesKeyRefs = _usesGeneratedKeyRefs(currentSource);

    final Set<BigInt>? sourceGenIndices =
        _overflowGeneratedIndices[currentSource];
    final bool hasSourceGen =
        sourceGenIndices != null && sourceGenIndices.isNotEmpty;
    final int sourceMaxDigits = hasSourceGen ? sourceMax.toString().length : 0;
    final Set<String>? sourceGenRefs = (hasSourceGen && sourceUsesKeyRefs)
        ? _overflowGeneratedKeyRefs[currentSource]
        : null;

    final List<MapEntry<dynamic, dynamic>> entries =
        currentSource.entries.toList(growable: false);
    final Set<String> explicitStringKeys = HashSet<String>()..add('0');
    final List<(BigInt, int)> shiftable = <(BigInt, int)>[];

    for (int entryPos = 0; entryPos < entries.length; entryPos++) {
      final dynamic k = entries[entryPos].key;
      if (k is String) {
        final BigInt? canonical = _parseCanonicalIndex(k);
        if (canonical != null) {
          shiftable.add((canonical, entryPos));
          continue;
        }
        if (hasSourceGen) {
          final bool refMatches = !sourceUsesKeyRefs ||
              (sourceGenRefs != null && sourceGenRefs.contains(k));
          if (refMatches) {
            final BigInt? genIdx =
                _parseBoundedGeneratedIndex(k, sourceMaxDigits);
            if (genIdx != null && sourceGenIndices.contains(genIdx)) {
              shiftable.add((genIdx, entryPos));
              continue;
            }
          }
        }
        explicitStringKeys.add(k);
      }
    }

    shiftable.sort((final (BigInt, int) a, final (BigInt, int) b) {
      final int cmp = a.$1.compareTo(b.$1);
      return cmp != 0 ? cmp : a.$2.compareTo(b.$2);
    });

    final Map<int, String> destKeyByEntryPos = <int, String>{};
    Set<BigInt>? resultGeneratedIndices;
    Set<String>? resultGeneratedKeyRefs;
    BigInt resultMax = sourceMax + shift;
    BigInt? lastAssignedDest;

    for (final (BigInt oldIdx, int entryPos) in shiftable) {
      final BigInt base = oldIdx + shift;
      BigInt dest;
      if (lastAssignedDest != null) {
        final BigInt minNext = lastAssignedDest + BigInt.one;
        dest = base >= minNext ? base : minNext;
      } else {
        dest = base;
      }
      String destStr = dest.toString();
      while (explicitStringKeys.contains(destStr)) {
        dest += BigInt.one;
        destStr = dest.toString();
      }
      destKeyByEntryPos[entryPos] = destStr;
      lastAssignedDest = dest;
      if (dest > Utils.maxSafeArrayIndex) {
        (resultGeneratedIndices ??= <BigInt>{}).add(dest);
        if (isPureIdentity) {
          (resultGeneratedKeyRefs ??= Set<String>.identity()).add(destStr);
        }
      }
      if (dest > resultMax) {
        resultMax = dest;
      }
    }

    resultMap['0'] = currentTarget;
    for (int entryPos = 0; entryPos < entries.length; entryPos++) {
      final MapEntry<dynamic, dynamic> entry = entries[entryPos];
      final String? shiftedKey = destKeyByEntryPos[entryPos];
      resultMap[shiftedKey ?? entry.key] = entry.value;
    }

    stack.removeLast();
    frame.onResult(
      _markOverflowBigInt(
        resultMap,
        resultMax,
        generatedIndices: resultGeneratedIndices,
        generatedKeyRefs: resultGeneratedKeyRefs,
      ),
    );
  }

  void _startMapMap(
    final MergeFrame frame,
    final Map<dynamic, dynamic> currentTarget,
    final Map<dynamic, dynamic> currentSource,
  ) {
    final Set<Object>? copiedContainers = this.copiedContainers;
    final Map<Object, Object>? widenedReplacements = this.widenedReplacements;

    if (!enterActivePair(frame, currentTarget, currentSource)) {
      stack.removeLast();
      frame.onResult(currentTarget);
      return;
    }

    final bool targetOverflow = _isOverflow(currentTarget);
    final _MapKeyMode targetMode = _mapKeyMode(currentTarget);
    final _MapKeyMode sourceMode = _mapKeyMode(currentSource);
    final _MapKeyMode combinedMode = _combineKeyModes(targetMode, sourceMode);
    final bool stringKeyed = currentTarget is Map<String, dynamic> &&
        currentSource is Map<String, dynamic>;
    final bool targetIsCopied =
        copiedContainers != null && copiedContainers.contains(currentTarget);
    final bool canReuseMap = targetIsCopied &&
        targetMode == combinedMode &&
        (currentTarget is! Map<String, dynamic> ||
            currentSource is Map<String, dynamic> ||
            !currentSource.keys.any((final dynamic k) => k is! String));
    final Map<dynamic, dynamic> mergeTarget = canReuseMap
        ? currentTarget
        : _createDestinationMap(
            combinedMode,
            stringKeyed: stringKeyed,
          );
    final bool destIsPureIdentity = combinedMode == _MapKeyMode.pureIdentity;
    if (!canReuseMap) {
      assert(_countWork(currentTarget.length));
      budget?.read(currentTarget, currentTarget.length);
      for (final MapEntry<dynamic, dynamic> entry in currentTarget.entries) {
        mergeTarget[entry.key] = entry.value;
      }
      if (targetOverflow) {
        final (Set<BigInt>? liveGen, Set<String>? liveRefs) =
            _extractLiveGeneratedFromTarget(
          currentTarget,
          destIsPureIdentity,
        );
        _markOverflowBigInt(
          mergeTarget,
          _getOverflowIndex(currentTarget),
          generatedIndices: liveGen,
          generatedKeyRefs: liveRefs,
        );
        if (_isNamedOverflow(currentTarget)) {
          _markNamedOverflow(mergeTarget);
        }
      }
      if (_isConflict(currentTarget)) {
        _markConflict(mergeTarget, _getConflictIndex(currentTarget));
      }
      copiedContainers?.add(mergeTarget);
      if (targetIsCopied) {
        if (widenedReplacements != null) {
          widenedReplacements[currentTarget] = mergeTarget;
        }
        onTargetWidened(currentTarget, mergeTarget);
      }
    }

    frame.appendCollisions = targetOverflow &&
        _isOverflow(currentSource) &&
        !_isNamedOverflow(currentTarget) &&
        !_isConflict(currentTarget);
    final List<dynamic> snapshotKeys =
        currentSource.keys.toList(growable: false);
    budget?.read(currentSource, snapshotKeys.length);
    frame.sourceIsPureIdentity = sourceMode == _MapKeyMode.pureIdentity;
    if (destIsPureIdentity && !frame.sourceIsPureIdentity) {
      frame.preExistingUniqueStringKeys =
          capturePreExistingUniqueNumericKeys(mergeTarget, snapshotKeys);
    }

    frame.mergeTarget = mergeTarget;
    frame.sourceMap = currentSource;
    frame.lastCheckedSourceMap = currentSource;
    frame.sourceKeys = snapshotKeys;
    frame.sourceKeyIndex = 0;
    frame.phase = MergePhase.mapIter;
  }
}
