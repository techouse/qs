// Iterative deep-merge orchestration and merge-only support helpers.
//
// Responsibilities:
// - Implements the stack-safe iterative `_merge` state machine (`MergePhase` /
//   `MergeFrame`) handling maps, lists, sparse lists, sets, overflow maps,
//   strict-merge conflicts, cycle tracking, and key-mode widening.
// - Owns merge-only helpers (`_maxPaddedGap`, `_owned`, `_isMergeContainer`,
//   `_limitedPair`, `_enforceListLimit`, `_extractLiveGeneratedFromTarget`,
//   `_applyPostKeyMetadata`, `_legacyScalarMergeKey`, `_isProtectedObjectKey`).
//
// Dependencies: `metadata.dart`, `list_limits.dart`, `map_keys.dart`,
// `copy.dart`, `compact.dart`, `combine.dart`, `Utils.maxSafeArrayIndex`,
// `Utils.toJsString`, and `_countWork`.

part of '../utils.dart';

/// The largest gap a list is padded across before it is kept sparse.
const int _maxPaddedGap = 8;

/// [map] itself, or a copy when the decoder does not own it: a custom decoder
/// can return a map from an earlier result, which must not change. Structured
/// input has been copied up front.
Map<dynamic, dynamic> _owned(
  final Map<dynamic, dynamic> map,
  final Map<Object, Object>? copyMemo,
  final Set<Object>? copiedContainers,
) {
  if (copyMemo != null ||
      copiedContainers == null ||
      copiedContainers.contains(map)) {
    return map;
  }
  final Map<dynamic, dynamic> copy = _copyMap(map);
  copiedContainers.add(copy);
  return copy;
}

bool _isMergeContainer(final dynamic value) =>
    value is Map || value is Iterable;

dynamic _limitedPair(
  final dynamic first,
  final dynamic second,
  final DecodeOptions? options,
) {
  final List<dynamic> pair = <dynamic>[first, second];
  if (options != null && pair.length > options.listLimit) {
    if (options.throwOnLimitExceeded) {
      _throwListLimitExceeded(options.listLimit);
    }
    return _markOverflow(_createIndexMap(pair), 1);
  }
  return pair;
}

dynamic _enforceListLimit(
  final List<dynamic> result,
  final DecodeOptions? options,
) {
  // Parsed lists keep `Undefined` holes until `compact`, and `a[n]` alone
  // leaves `n` of them: only the elements that exist count toward the limit.
  if (options == null ||
      result.length <= options.listLimit ||
      _countDefinedElements(result) <= options.listLimit) {
    return result;
  }
  if (options.throwOnLimitExceeded) {
    _throwListLimitExceeded(options.listLimit);
  }
  return _markOverflow(_createDefinedIndexMap(result), result.length - 1);
}

(Set<BigInt>?, Set<String>?) _extractLiveGeneratedFromTarget(
  final Map<dynamic, dynamic> currentTarget,
  final bool destIsPureIdentity,
) {
  final Set<BigInt>? targetGen = _overflowGeneratedIndices[currentTarget];
  if (targetGen == null || targetGen.isEmpty) return (null, null);

  final int maxDigits = _getOverflowIndex(currentTarget).toString().length;
  final bool targetWasPure = _isPureIdentityMap(currentTarget);
  final Set<String>? targetRefs =
      targetWasPure ? _overflowGeneratedKeyRefs[currentTarget] : null;
  final Set<BigInt> liveGen = <BigInt>{};
  final Set<String>? liveRefs =
      destIsPureIdentity ? Set<String>.identity() : null;

  for (final dynamic k in currentTarget.keys) {
    if (k is! String) continue;
    if (targetWasPure && (targetRefs == null || !targetRefs.contains(k))) {
      continue;
    }
    final BigInt? idx = _parseBoundedGeneratedIndex(k, maxDigits);
    if (idx != null && targetGen.contains(idx)) {
      liveGen.add(idx);
      liveRefs?.add(k);
    }
  }

  return (
    liveGen.isNotEmpty ? liveGen : null,
    (liveRefs != null && liveRefs.isNotEmpty) ? liveRefs : null,
  );
}

void _applyPostKeyMetadata(
  final Map<dynamic, dynamic> activeTarget,
  final Map<dynamic, dynamic>? liveSourceMap,
  final dynamic rawKey,
  final dynamic targetKey, {
  required final bool appendCollisions,
}) {
  if (liveSourceMap != null && _isOverflow(liveSourceMap)) {
    // Merging as arrays, the target's maximum grows key by key: taking the
    // source's whole maximum at once would reserve slots not yet visited,
    // and a later collision would be appended past them (Node qs 6.17.2).
    final BigInt sMax = appendCollisions && _isOverflow(activeTarget)
        ? _getOverflowIndex(activeTarget)
        : _getOverflowIndex(liveSourceMap);
    if (!_isOverflow(activeTarget)) {
      _markOverflowBigInt(
        activeTarget,
        _maxCanonicalNumericIndex(activeTarget, sMax),
      );
    } else if (sMax > _getOverflowIndex(activeTarget)) {
      _setOverflowIndex(activeTarget, sMax);
    }
    final BigInt? genIdx = _parseLiveGeneratedIndex(liveSourceMap, rawKey);
    if (genIdx != null && targetKey is String) {
      _recordOverflowGenerated(activeTarget, genIdx, targetKey);
      if (genIdx > _getOverflowIndex(activeTarget)) {
        _setOverflowIndex(activeTarget, genIdx);
      }
    }
  }
  if (targetKey is String) {
    if (_isOverflow(activeTarget)) {
      final BigInt curMax = _getOverflowIndex(activeTarget);
      final BigInt nextMax = _updateCanonicalMax(curMax, targetKey);
      if (nextMax > curMax) {
        _setOverflowIndex(activeTarget, nextMax);
      }
    }
    if (_isConflict(activeTarget)) {
      final BigInt curConflict = _getConflictIndex(activeTarget);
      final BigInt nextConflict = _updateCanonicalMax(curConflict, targetKey);
      if (nextConflict > curConflict) {
        _markConflict(activeTarget, nextConflict);
      }
    }
  }
}

String? _legacyScalarMergeKey(final dynamic source) {
  if (source == null || source == '') return null;
  return switch (source) {
    String value => value,
    double value => Utils.toJsString(value),
    num value => value.toString(),
    BigInt value => value.toString(),
    bool value => value.toString(),
    Enum value => value.name,
    _ => null,
  };
}

bool _isProtectedObjectKey(final String key) => const <String>{
      '__defineGetter__',
      '__defineSetter__',
      '__lookupGetter__',
      '__lookupSetter__',
      '__proto__',
      'constructor',
      'hasOwnProperty',
      'isPrototypeOf',
      'propertyIsEnumerable',
      'toLocaleString',
      'toString',
      'valueOf',
    }.contains(key);

/// Deeply merges `source` into `target` while preserving insertion order
/// and list semantics used by `qs`.
///
/// Rules of thumb:
/// - If `source` is [Undefined] (no value), returns `target` unchanged.
///   `null` is a value and is merged like any other (`merge('x', null)` is
///   `['x', null]`), as in Node `qs` 6.17.2.
/// - When **both** sides are maps, keys are stringified and values are merged
///   recursively.
/// - When `target` is an **Iterable** and `source` is **not** a map:
///   - If either side is a list/set of maps, items are merged **by index**.
///   - Otherwise values are **appended** (keeping iteration order).
///   - Presence of [Undefined] acts like a hole; if `options.parseLists == false`
///     and any `Undefined` remain after merging, the result is normalized to
///     a map with string indices (`"0"`, `"1"`, …) to force object-shape.
/// - When `target` is a **map** and `source` is an **Iterable**, the iterable
///   is promoted to an object using string indices and merged in.
/// - If neither side is a map/iterable, the two values are wrapped into a
///   two-element list `[target, source]`.
///
/// Ordering guarantees:
/// - Uses `SplayTreeMap` for temporary index maps to keep keys predictable.
///
/// This mirrors the behavior of the original Node.js `qs` merge routine,
/// including treatment of `Undefined` sentinels.
dynamic _merge(
  final dynamic target,
  final dynamic source, [
  final DecodeOptions? options = const DecodeOptions(),
  final Map<Object, Object>? copyMemo,
  final bool trackCycles = false,
  final Set<Object>? copiedContainers,
  final Map<Object, Object>? widenedReplacements,
]) =>
    _MergeSession(
      target: target,
      source: source,
      options: options,
      copyMemo: copyMemo,
      trackCycles: trackCycles,
      copiedContainers: copiedContainers,
      widenedReplacements: widenedReplacements,
    ).run();

/// Encapsulates per-merge execution state for a single iterative [_merge] call.
///
/// One instance is created per [_merge] invocation so no mutable state is ever
/// shared across independent merges. Cycle-tracking tables and per-map numeric
/// key caches are allocated lazily only when actually needed.
final class _MergeSession {
  _MergeSession({
    required final dynamic target,
    required final dynamic source,
    required this.options,
    required this.copyMemo,
    required this.trackCycles,
    required this.copiedContainers,
    required this.widenedReplacements,
  }) : stack = <MergeFrame>[] {
    stack.add(
      MergeFrame(
        target: target,
        source: source,
        options: options,
        onResult: (final dynamic value) => result = value,
      ),
    );
  }

  final DecodeOptions? options;
  final Map<Object, Object>? copyMemo;
  final bool trackCycles;
  final Set<Object>? copiedContainers;
  final Map<Object, Object>? widenedReplacements;

  final List<MergeFrame> stack;
  late dynamic result;

  // Named post-v6.17.1 safety exception (upstream 6b64e77 / Decision D6):
  // lazily track active (target, source) container pairs on structured-input
  // merges so meeting cyclic containers terminate cleanly in the iterative
  // stack.
  Map<Object, Set<Object>>? _activePairs;

  // Lazily allocated O(1) reverse index from active container object -> active
  // frames referencing it, avoiding O(depth) stack scans during map widening
  // on deep graphs.
  Map<Object, List<MergeFrame>>? _framesByActiveObj;

  // Lazily allocated per-map index of unique numeric-starting String keys for
  // pure-identity maps and SplayTreeMaps. Each frame captures only the subset
  // matching its own sourceKeys, bounding time and memory by O(|input|).
  Map<Map<dynamic, dynamic>, Map<String, String?>>? _liveUniqueNumericKeys;

  bool isNumericStartingString(final dynamic key) {
    if (key is! String || key.isEmpty) return false;
    final int cu = key.codeUnitAt(0);
    return cu >= 0x30 && cu <= 0x39;
  }

  Map<String, String?> getLiveUniqueNumericKeys(
    final Map<dynamic, dynamic> map,
  ) {
    final Map<Map<dynamic, dynamic>, Map<String, String?>> cache =
        _liveUniqueNumericKeys ??=
            Map<Map<dynamic, dynamic>, Map<String, String?>>.identity();
    final Map<String, String?>? existing = cache[map];
    if (existing != null) return existing;
    final Map<String, String?> unique = <String, String?>{};
    for (final dynamic key in map.keys) {
      if (isNumericStartingString(key)) {
        final String strKey = key as String;
        if (unique.containsKey(strKey)) {
          unique[strKey] = null;
        } else {
          unique[strKey] = strKey;
        }
      }
    }
    cache[map] = unique;
    return unique;
  }

  void recordLiveNumericKey(
    final Map<dynamic, dynamic> map,
    final dynamic key,
  ) {
    final Map<Map<dynamic, dynamic>, Map<String, String?>>? cache =
        _liveUniqueNumericKeys;
    if (cache == null || !isNumericStartingString(key)) return;
    final Map<String, String?>? unique = cache[map];
    if (unique == null) return;
    final String strKey = key as String;
    if (!unique.containsKey(strKey)) {
      unique[strKey] = strKey;
    } else if (!identical(unique[strKey], strKey)) {
      unique[strKey] = null;
    }
  }

  Map<String, String>? capturePreExistingUniqueNumericKeys(
    final Map<dynamic, dynamic> map,
    final List<dynamic> sourceKeys, [
    final int fromIndex = 0,
  ]) {
    bool hasNumeric = false;
    for (int i = fromIndex; i < sourceKeys.length; i++) {
      if (isNumericStartingString(sourceKeys[i])) {
        hasNumeric = true;
        break;
      }
    }
    if (!hasNumeric) return null;
    final Map<String, String?> live = getLiveUniqueNumericKeys(map);
    Map<String, String>? scoped;
    for (int i = fromIndex; i < sourceKeys.length; i++) {
      final dynamic k = sourceKeys[i];
      if (isNumericStartingString(k)) {
        final String strKey = k as String;
        final String? existing = live[strKey];
        if (existing != null) {
          (scoped ??= <String, String>{})[strKey] = existing;
        }
      }
    }
    return scoped;
  }

  void indexActiveFrame(final Object obj, final MergeFrame frame) {
    final Map<Object, List<MergeFrame>> frames =
        _framesByActiveObj ??= Map<Object, List<MergeFrame>>.identity();
    final List<MergeFrame> bucket =
        frames.putIfAbsent(obj, () => <MergeFrame>[]);
    bucket.add(frame);
  }

  void unindexActiveFrame(final Object obj, final MergeFrame frame) {
    final Map<Object, List<MergeFrame>>? frames = _framesByActiveObj;
    if (frames == null) return;
    final List<MergeFrame>? bucket = frames[obj];
    if (bucket == null) return;
    for (int i = bucket.length - 1; i >= 0; i--) {
      if (identical(bucket[i], frame)) {
        final MergeFrame last = bucket.removeLast();
        if (i < bucket.length) {
          bucket[i] = last;
        }
        break;
      }
    }
    if (bucket.isEmpty) {
      frames.remove(obj);
    }
  }

  bool enterActivePair(
    final MergeFrame frame,
    final dynamic targetContainer,
    final dynamic sourceContainer,
  ) {
    if (!trackCycles || frame.activePairTarget != null) {
      return true;
    }
    if (!_isMergeContainer(targetContainer) ||
        !_isMergeContainer(sourceContainer)) {
      return true;
    }
    final Object tObj = targetContainer as Object;
    final Object sObj = sourceContainer as Object;
    final Map<Object, Set<Object>> pairs =
        _activePairs ??= Map<Object, Set<Object>>.identity();
    final Set<Object> seenSources =
        pairs.putIfAbsent(tObj, Set<Object>.identity);
    if (!seenSources.add(sObj)) {
      return false;
    }
    frame.activePairTarget = tObj;
    frame.activePairSource = sObj;
    indexActiveFrame(tObj, frame);
    if (!identical(tObj, sObj)) {
      indexActiveFrame(sObj, frame);
    }
    return true;
  }

  void releaseActivePair(final MergeFrame frame) {
    final Object? tObj = frame.activePairTarget;
    final Object? sObj = frame.activePairSource;
    final Map<Object, Set<Object>>? pairs = _activePairs;
    if (tObj == null || sObj == null || pairs == null) return;
    final Set<Object>? seenSources = pairs[tObj];
    seenSources?.remove(sObj);
    if (seenSources != null && seenSources.isEmpty) {
      pairs.remove(tObj);
    }
    unindexActiveFrame(tObj, frame);
    if (!identical(tObj, sObj)) {
      unindexActiveFrame(sObj, frame);
    }
    frame.activePairTarget = null;
    frame.activePairSource = null;
  }

  void onTargetWidened(
    final Map<dynamic, dynamic> oldMap,
    final Map<dynamic, dynamic> newMap,
  ) {
    if (identical(oldMap, newMap)) return;
    final Map<Map<dynamic, dynamic>, Map<String, String?>>? cache =
        _liveUniqueNumericKeys;
    if (cache != null) {
      cache.remove(oldMap);
      cache.remove(newMap);
    }
    final Map<Object, List<MergeFrame>>? frames = _framesByActiveObj;
    if (frames == null) return;
    final List<MergeFrame>? affected = frames.remove(oldMap);
    if (affected == null || affected.isEmpty) return;

    final bool oldWasPure = _isPureIdentityMap(oldMap);
    final bool oldWasHybrid = !oldWasPure && _isHybridIdentityMap(oldMap);
    final bool newIsPure = _isPureIdentityMap(newMap);
    final bool newIsHybrid = !newIsPure && _isHybridIdentityMap(newMap);
    final bool becamePureIdentity = newIsPure && !oldWasPure;
    final bool becameIdentityForObjects =
        !oldWasPure && !oldWasHybrid && (newIsPure || newIsHybrid);
    Map<String, String?>? preWideningStringKeys;
    Map<dynamic, dynamic>? preWideningObjectKeys;

    for (final MergeFrame f in affected) {
      if (identical(f.mergeTarget, oldMap)) {
        if (becamePureIdentity &&
            !f.sourceIsPureIdentity &&
            f.preExistingUniqueStringKeys == null) {
          final List<dynamic>? remainingKeys = f.sourceKeys;
          if (remainingKeys != null) {
            bool hasNumericRemaining = false;
            for (int i = f.sourceKeyIndex; i < remainingKeys.length; i++) {
              if (isNumericStartingString(remainingKeys[i])) {
                hasNumericRemaining = true;
                break;
              }
            }
            if (hasNumericRemaining) {
              preWideningStringKeys ??=
                  _buildPreExistingUniqueStringKeys(oldMap);
              Map<String, String>? scoped;
              for (int i = f.sourceKeyIndex; i < remainingKeys.length; i++) {
                final dynamic rk = remainingKeys[i];
                if (isNumericStartingString(rk)) {
                  final String rs = rk as String;
                  final String? stored = preWideningStringKeys[rs];
                  if (stored != null) {
                    (scoped ??= <String, String>{})[rs] = stored;
                  }
                }
              }
              f.preExistingUniqueStringKeys = scoped;
            }
          }
        }
        if (f.hasPendingWriteKey) {
          final dynamic pendingKey = f.pendingWriteKey;
          if (pendingKey is String) {
            if (becamePureIdentity) {
              preWideningStringKeys ??=
                  _buildPreExistingUniqueStringKeys(oldMap);
              final String? stored = preWideningStringKeys[pendingKey];
              if (stored != null) {
                f.pendingWriteKey = stored;
              }
            }
          } else if (becameIdentityForObjects) {
            if (preWideningObjectKeys == null) {
              preWideningObjectKeys = HashMap<dynamic, dynamic>();
              for (final dynamic k in oldMap.keys) {
                if (k is! String) {
                  preWideningObjectKeys.putIfAbsent(k, () => k);
                }
              }
            }
            if (preWideningObjectKeys.containsKey(pendingKey)) {
              f.pendingWriteKey = preWideningObjectKeys[pendingKey];
            }
          }
        }
        f.mergeTarget = newMap;
      }

      final Object? t = f.activePairTarget;
      final Object? s = f.activePairSource;
      if (t == null || s == null) continue;
      final Map<Object, Set<Object>> pairs = _activePairs!;
      final Set<Object>? seenSources = pairs[t];
      seenSources?.remove(s);
      if (seenSources != null && seenSources.isEmpty) {
        pairs.remove(t);
      }
      final Object nextT = identical(t, oldMap) ? newMap : t;
      final Object nextS = identical(s, oldMap) ? newMap : s;
      pairs.putIfAbsent(nextT, Set<Object>.identity).add(nextS);
      f.activePairTarget = nextT;
      f.activePairSource = nextS;
      indexActiveFrame(newMap, f);
    }
  }

  void rewireSparseList(
    final List<dynamic> oldList,
    final SparseList newList,
  ) {
    widenedReplacements?[oldList] = newList;
    final Map<Object, List<MergeFrame>>? frames = _framesByActiveObj;
    if (frames == null) return;
    final List<MergeFrame>? affected = frames.remove(oldList);
    if (affected == null) return;
    for (final MergeFrame f in affected) {
      if (identical(f.targetList, oldList)) {
        f.targetList = newList;
      }
      final Object? t = f.activePairTarget;
      final Object? s = f.activePairSource;
      if (t == null || s == null) continue;
      final Map<Object, Set<Object>> pairs = _activePairs!;
      final Set<Object>? seenSources = pairs[t];
      seenSources?.remove(s);
      if (seenSources != null && seenSources.isEmpty) {
        pairs.remove(t);
      }
      final Object nextT = identical(t, oldList) ? newList : t;
      final Object nextS = identical(s, oldList) ? newList : s;
      pairs.putIfAbsent(nextT, Set<Object>.identity).add(nextS);
      f.activePairTarget = nextT;
      f.activePairSource = nextS;
      indexActiveFrame(newList, f);
    }
  }

  dynamic run() {
    final Map<Object, Object>? copyMemo = this.copyMemo;
    final Set<Object>? copiedContainers = this.copiedContainers;
    final Map<Object, Object>? widenedReplacements = this.widenedReplacements;

    while (stack.isNotEmpty) {
      final MergeFrame frame = stack.last;

      if (frame.phase == MergePhase.start) {
        final dynamic currentTarget =
            _resolveReplacement(frame.target, widenedReplacements);
        final dynamic currentSource =
            _resolveReplacement(frame.source, widenedReplacements);

        // Only the absence of a value merges to nothing: `null`, `''`, `0` and
        // `false` are values to merge, like any other (Node qs 6.17.2).
        if (currentSource is Undefined) {
          stack.removeLast();
          frame.onResult(currentTarget);
          continue;
        }

        if (currentSource is! Map) {
          if (currentTarget is Iterable) {
            if (currentSource is Iterable) {
              if (!enterActivePair(frame, currentTarget, currentSource)) {
                stack.removeLast();
                frame.onResult(currentTarget);
                continue;
              }
              final bool copyTargetElements =
                  copyMemo != null && currentTarget is! List;
              final bool canReuseList = copiedContainers != null &&
                  currentTarget is List &&
                  copiedContainers.contains(currentTarget);
              final List<dynamic> targetList = copyTargetElements
                  ? <dynamic>[
                      for (final dynamic el in currentTarget)
                        _resolveReplacement(
                          copiedContainers != null &&
                                  el is Object &&
                                  copiedContainers.contains(el)
                              ? el
                              : _copyInputValue(el, copyMemo, copiedContainers),
                          widenedReplacements,
                        ),
                    ]
                  : canReuseList
                      ? currentTarget
                      : List<dynamic>.of(currentTarget);
              final List<dynamic> sourceList = currentSource is List
                  ? (identical(targetList, currentSource)
                      ? (currentSource is SparseList
                          ? currentSource.cloneDetached()
                          : List<dynamic>.of(currentSource))
                      : currentSource)
                  : currentSource.toList(growable: false);
              if (!canReuseList) assert(_countWork(targetList.length));
              if (!canReuseList &&
                  currentTarget is! Set &&
                  copiedContainers != null) {
                // A copy made here is ours, so later merges can extend it in place.
                copiedContainers.add(targetList);
              }

              frame.targetList = targetList;
              frame.sourceList = sourceList;
              frame.sourceListLength = sourceList.length;
              frame.targetIsSet = currentTarget is Set;
              frame.copySourceElements =
                  copyMemo != null && currentSource is! List;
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
              frame.listIndex = 0;
              frame.phase = MergePhase.listIter;
              continue;
            }

            if (currentTarget is List) {
              final int nextIndex = currentTarget.length;
              if (frame.options != null &&
                  nextIndex >= frame.options!.listLimit &&
                  _countDefinedElements(currentTarget) >=
                      frame.options!.listLimit) {
                if (frame.options!.throwOnLimitExceeded) {
                  _throwListLimitExceeded(frame.options!.listLimit);
                }
                final Map<String, dynamic> overflow =
                    _createDefinedIndexMap(currentTarget);
                overflow[nextIndex.toString()] = currentSource;
                stack.removeLast();
                frame.onResult(_markOverflow(overflow, nextIndex));
                continue;
              }
              final bool willPromoteSparse =
                  frame.options?.parseLists == false &&
                      _hasUndefinedHoles(currentTarget);
              if (willPromoteSparse) {
                final List<dynamic> merged = List<dynamic>.of(currentTarget)
                  ..add(currentSource);
                stack.removeLast();
                frame.onResult(_createDefinedIndexMap(merged));
                continue;
              }
              final bool canReuseList = copiedContainers != null &&
                  copiedContainers.contains(currentTarget);
              final List<dynamic> merged = canReuseList
                  ? (currentTarget..add(currentSource))
                  : (List<dynamic>.of(currentTarget)..add(currentSource));
              if (!canReuseList) {
                assert(_countWork(merged.length));
                copiedContainers?.add(merged);
              }
              if (!canReuseList && _isConflict(currentTarget)) {
                _markConflict(merged, _getConflictIndex(currentTarget));
              }
              stack.removeLast();
              frame.onResult(merged);
              continue;
            }
            if (currentTarget is Set) {
              final Set<dynamic> merged = <dynamic>{
                for (final dynamic el in currentTarget)
                  _resolveReplacement(
                    copiedContainers != null &&
                            el is Object &&
                            copiedContainers.contains(el)
                        ? el
                        : copyMemo != null
                            ? _copyInputValue(el, copyMemo, copiedContainers)
                            : el,
                    widenedReplacements,
                  ),
                currentSource,
              };
              copiedContainers?.add(merged);
              stack.removeLast();
              frame.onResult(merged);
              continue;
            }
            stack.removeLast();
            frame.onResult(
              _limitedPair(currentTarget, currentSource, frame.options),
            );
            continue;
          } else if (currentTarget is Map) {
            if (currentSource is Iterable) {
              if (!enterActivePair(frame, currentTarget, currentSource)) {
                stack.removeLast();
                frame.onResult(currentTarget);
                continue;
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
                final bool destIsPureIdentity =
                    targetMode == _MapKeyMode.pureIdentity;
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
                frame.appendCollisions = _isOverflow(currentTarget) &&
                    !_isNamedOverflow(currentTarget);
                frame.mergeTarget = mergeTarget;
                frame.sourceMap = null;
                frame.lastCheckedSourceMap = null;
                frame.sourceList = currentSource;
                frame.sourceListIndices = definedIndices;
                frame.sourceKeys = definedKeys;
                frame.sourceKeyIndex = 0;
                frame.phase = MergePhase.mapIter;
                continue;
              }
              final bool copySourceElements = copyMemo != null;
              final Map<String, dynamic> sourceMap = <String, dynamic>{
                for (final (int i, dynamic item) in currentSource.indexed)
                  if (item is! Undefined)
                    i.toString(): copySourceElements
                        ? _copyInputValue(item, copyMemo, copiedContainers)
                        : item,
              };
              frame.source = sourceMap;
              frame.phase = MergePhase.start;
              continue;
            }
            if (_isOverflow(currentTarget)) {
              final Map<dynamic, dynamic> appendTarget =
                  _owned(currentTarget, copyMemo, copiedContainers);
              final (BigInt newIndex, String newKeyStr) = _nextFreeIndex(
                appendTarget,
                _getOverflowIndex(appendTarget),
                liveNumericKeys: _isPureIdentityMap(appendTarget) ||
                        appendTarget is SplayTreeMap
                    ? getLiveUniqueNumericKeys(appendTarget)
                    : null,
              );
              appendTarget[newKeyStr] = currentSource;
              recordLiveNumericKey(appendTarget, newKeyStr);
              _setOverflowIndex(appendTarget, newIndex);
              _recordOverflowGenerated(appendTarget, newIndex, newKeyStr);
              stack.removeLast();
              frame.onResult(appendTarget);
              continue;
            }
            if ((frame.options?.strictMerge ?? true) &&
                _isConflict(currentTarget)) {
              final Map<dynamic, dynamic> appendTarget =
                  _owned(currentTarget, copyMemo, copiedContainers);
              final (BigInt nextConflict, String nextKeyStr) = _nextFreeIndex(
                appendTarget,
                _getConflictIndex(appendTarget),
                liveNumericKeys: _isPureIdentityMap(appendTarget) ||
                        appendTarget is SplayTreeMap
                    ? getLiveUniqueNumericKeys(appendTarget)
                    : null,
              );
              if (frame.options != null &&
                  frame.options!.throwOnLimitExceeded &&
                  nextConflict >= BigInt.from(frame.options!.listLimit)) {
                _throwListLimitExceeded(frame.options!.listLimit);
              }
              appendTarget[nextKeyStr] = currentSource;
              recordLiveNumericKey(appendTarget, nextKeyStr);
              _markConflict(appendTarget, nextConflict);
              stack.removeLast();
              frame.onResult(appendTarget);
              continue;
            }
            if (frame.options?.strictMerge ?? true) {
              final dynamic conflict = _limitedPair(
                currentTarget,
                currentSource,
                frame.options,
              );
              stack.removeLast();
              frame.onResult(
                conflict is List
                    ? _markConflict(conflict, BigInt.one)
                    : conflict,
              );
              continue;
            }
            final String? key = _legacyScalarMergeKey(currentSource);
            if (key == null && currentSource != null && currentSource != '') {
              // A Date, a Uri or another opaque object is a value, not a key:
              // it pairs with the target instead of being dropped.
              stack.removeLast();
              frame.onResult(
                _limitedPair(currentTarget, currentSource, frame.options),
              );
              continue;
            }
            if (key == null || _isProtectedObjectKey(key)) {
              stack.removeLast();
              frame.onResult(currentTarget);
              continue;
            }
            if (copiedContainers != null &&
                copiedContainers.contains(currentTarget)) {
              currentTarget[key] = true;
              recordLiveNumericKey(currentTarget, key);
              stack.removeLast();
              frame.onResult(currentTarget);
              continue;
            }
            final Map<dynamic, dynamic> mergeTarget = _createDestinationMap(
              _mapKeyMode(currentTarget),
              stringKeyed: currentTarget is Map<String, dynamic>,
            );
            assert(_countWork(currentTarget.length));
            for (final MapEntry<dynamic, dynamic> entry
                in currentTarget.entries) {
              mergeTarget[entry.key] = entry.value;
            }
            mergeTarget[key] = true;
            copiedContainers?.add(mergeTarget);
            stack.removeLast();
            frame.onResult(mergeTarget);
            continue;
          } else {
            if (currentSource is Iterable) {
              final bool copySourceElements =
                  copyMemo != null && currentSource is! List;
              if (currentSource is SparseList) {
                // The target goes first; the sparse elements move up by one.
                final SparseList shifted = SparseList(currentSource.length + 1)
                  ..[0] = currentTarget;
                for (final int i in currentSource.definedIndices) {
                  shifted[i + 1] = currentSource[i];
                }
                copiedContainers?.add(shifted);
                stack.removeLast();
                frame.onResult(_enforceListLimit(shifted, frame.options));
                continue;
              }
              final List<dynamic> merged = currentSource is List
                  ? <dynamic>[currentTarget, ...currentSource]
                  : <dynamic>[
                      currentTarget,
                      for (final dynamic item in currentSource)
                        if (item is! Undefined)
                          copySourceElements
                              ? _copyInputValue(
                                  item, copyMemo, copiedContainers)
                              : item,
                    ];
              stack.removeLast();
              frame.onResult(_enforceListLimit(merged, frame.options));
              continue;
            }
            stack.removeLast();
            frame.onResult(
              _limitedPair(currentTarget, currentSource, frame.options),
            );
            continue;
          }
        }

        if (currentTarget == null || currentTarget is! Map) {
          if (currentTarget is Iterable) {
            if (!enterActivePair(frame, currentTarget, currentSource)) {
              stack.removeLast();
              frame.onResult(currentTarget);
              continue;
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
                    : currentTarget.indexed;
            for (final (int i, dynamic item) in targetElements) {
              if (item is! Undefined) {
                mergeTarget[i.toString()] = copyTargetElements
                    ? _copyInputValue(item, copyMemo, copiedContainers)
                    : item;
              }
            }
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
            frame.sourceIsPureIdentity = sourceMode == _MapKeyMode.pureIdentity;
            frame.mergeTarget = mergeTarget;
            frame.sourceMap = currentSource;
            frame.lastCheckedSourceMap = currentSource;
            frame.sourceKeys = snapshotKeys;
            frame.sourceKeyIndex = 0;
            frame.phase = MergePhase.mapIter;
            continue;
          }

          if (_isOverflow(currentSource)) {
            final _MapKeyMode mode = _mapKeyMode(currentSource);
            final Map<dynamic, dynamic> resultMap = _createDestinationMap(
              mode,
              stringKeyed: currentSource is Map<String, dynamic>,
            );
            copiedContainers?.add(resultMap);
            if (currentTarget is Undefined) {
              for (final MapEntry<dynamic, dynamic> entry
                  in currentSource.entries) {
                resultMap[entry.key] = entry.value;
              }
              _copyMapMetadata(currentSource, resultMap);
              stack.removeLast();
              frame.onResult(resultMap);
              continue;
            }
            // The target goes at 0. A source that already holds 0 is an
            // appended list and shifts by 1, but one without 0 (like `a[20]`
            // past `listLimit`) keeps the indices it was given.
            if (!currentSource.keys.any((final dynamic k) => k == '0')) {
              resultMap['0'] = currentTarget;
              for (final MapEntry<dynamic, dynamic> entry
                  in currentSource.entries) {
                resultMap[entry.key] = entry.value;
              }
              _copyMapMetadata(currentSource, resultMap);
              stack.removeLast();
              frame.onResult(resultMap);
              continue;
            }
            final BigInt sourceMax = _getOverflowIndex(currentSource);
            final BigInt shift = BigInt.one;
            final bool isPureIdentity = mode == _MapKeyMode.pureIdentity;
            final bool sourceWasPureIdentity =
                _isPureIdentityMap(currentSource);

            final Set<BigInt>? sourceGenIndices =
                _overflowGeneratedIndices[currentSource];
            final bool hasSourceGen =
                sourceGenIndices != null && sourceGenIndices.isNotEmpty;
            final int sourceMaxDigits =
                hasSourceGen ? sourceMax.toString().length : 0;
            final Set<String>? sourceGenRefs =
                (hasSourceGen && sourceWasPureIdentity)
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
                  final bool refMatches = !sourceWasPureIdentity ||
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
                  (resultGeneratedKeyRefs ??= Set<String>.identity())
                      .add(destStr);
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
            continue;
          }

          stack.removeLast();
          final List<dynamic> combined = <dynamic>[
            if (currentTarget is! Undefined) currentTarget,
            currentSource,
          ];
          final dynamic limited = _enforceListLimit(combined, frame.options);
          // A scalar meeting an object under `strictMerge` starts a conflict
          // list, so that later conflicts on the path append to it.
          frame.onResult(
            identical(limited, combined) &&
                    currentTarget is! Undefined &&
                    (frame.options?.strictMerge ?? true)
                ? _markConflict(combined, BigInt.from(combined.length - 1))
                : limited,
          );
          continue;
        }

        if (!enterActivePair(frame, currentTarget, currentSource)) {
          stack.removeLast();
          frame.onResult(currentTarget);
          continue;
        }

        final bool targetOverflow = _isOverflow(currentTarget);
        final _MapKeyMode targetMode = _mapKeyMode(currentTarget);
        final _MapKeyMode sourceMode = _mapKeyMode(currentSource);
        final _MapKeyMode combinedMode =
            _combineKeyModes(targetMode, sourceMode);
        final bool stringKeyed = currentTarget is Map<String, dynamic> &&
            currentSource is Map<String, dynamic>;
        final bool targetIsCopied = copiedContainers != null &&
            copiedContainers.contains(currentTarget);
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
        final bool destIsPureIdentity =
            combinedMode == _MapKeyMode.pureIdentity;
        if (!canReuseMap) {
          assert(_countWork(currentTarget.length));
          for (final MapEntry<dynamic, dynamic> entry
              in currentTarget.entries) {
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
        continue;
      }

      if (frame.phase == MergePhase.mapIter) {
        Map<dynamic, dynamic> mergeTarget =
            _resolveReplacement(frame.mergeTarget!, widenedReplacements)
                as Map<dynamic, dynamic>;
        frame.mergeTarget = mergeTarget;
        final Map<dynamic, dynamic>? liveSourceMap = frame.sourceMap != null
            ? _resolveReplacement(frame.sourceMap!, widenedReplacements)
                as Map<dynamic, dynamic>
            : null;
        final bool liveSourceIsPure =
            liveSourceMap != null && _isPureIdentityMap(liveSourceMap);
        if (liveSourceIsPure) {
          frame.sourceIsPureIdentity = true;
        }
        if (liveSourceMap != null &&
            !identical(liveSourceMap, frame.lastCheckedSourceMap)) {
          frame.lastCheckedSourceMap = liveSourceMap;
          final _MapKeyMode liveTargetMode = _mapKeyMode(mergeTarget);
          final _MapKeyMode liveSourceMode = _mapKeyMode(liveSourceMap);
          final _MapKeyMode combinedLiveMode =
              _combineKeyModes(liveTargetMode, liveSourceMode);
          if (combinedLiveMode != liveTargetMode) {
            final Map<dynamic, dynamic> widened = _createDestinationMap(
              combinedLiveMode,
              stringKeyed: mergeTarget is Map<String, dynamic> &&
                  liveSourceMap is Map<String, dynamic>,
            );
            assert(_countWork(mergeTarget.length));
            for (final MapEntry<dynamic, dynamic> entry
                in mergeTarget.entries) {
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
                final Set<BigInt>? liveGen =
                    _overflowGeneratedIndices[mergeTarget];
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
              final (BigInt nextIndex, String nextKey) = _nextFreeIndex(
                mergeTarget,
                _getOverflowIndex(mergeTarget),
                liveNumericKeys: _isPureIdentityMap(mergeTarget) ||
                        mergeTarget is SplayTreeMap
                    ? getLiveUniqueNumericKeys(mergeTarget)
                    : null,
              );
              mergeTarget[nextKey] = entryValue;
              recordLiveNumericKey(mergeTarget, nextKey);
              _setOverflowIndex(mergeTarget, nextIndex);
              _recordOverflowGenerated(mergeTarget, nextIndex, nextKey);
              continue;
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
                  final Map<dynamic, dynamic> activeTarget =
                      _resolveReplacement(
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
            continue;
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
                      _parseLiveGeneratedIndex(mergeTarget, targetKey) ==
                          null))) {
            _markNamedOverflow(mergeTarget);
          }
          continue;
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
        continue;
      }

      if (frame.phase != MergePhase.listIter) {
        throw StateError('Invalid merge phase: ${frame.phase}');
      }

      List<dynamic> targetList = frame.targetList!;
      if (frame.listIndex >= frame.sourceListLength) {
        releaseActivePair(frame);
        if (frame.targetIsSet) {
          stack.removeLast();
          final Set<dynamic> out = <dynamic>{};
          for (final int i in _definedIndices(targetList)) {
            final dynamic el = targetList[i];
            if (el is! Undefined) {
              out.add(
                copiedContainers != null
                    ? el
                    : _compactForSet(el, copiedContainers),
              );
            }
          }
          copiedContainers?.add(out);
          frame.onResult(out);
          continue;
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
          continue;
        }
        if (frame.options?.parseLists == false &&
            _hasUndefinedHoles(targetList)) {
          stack.removeLast();
          frame.onResult(_createDefinedIndexMap(targetList));
          continue;
        }
        if (frame.targetConflictIndex != null) {
          _markConflict(targetList, frame.targetConflictIndex!);
        }
        stack.removeLast();
        frame.onResult(targetList);
        continue;
      }

      assert(_countWork(1));
      final int position = frame.listIndex++;
      final int idx = frame.sourceList is SparseList
          ? frame.sourceListIndices![position]
          : position;
      final dynamic rawItem =
          _resolveReplacement(frame.sourceList![idx], widenedReplacements);
      if (rawItem is Undefined) {
        continue;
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
          continue;
        }
        targetList.add(item);
        continue;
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
              (idx > targetList.length &&
                  targetList.length >= _maxPaddedGap))) {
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
        continue;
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

    return result;
  }
}
