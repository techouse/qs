// Iterative deep-merge orchestration and merge-only support helpers.
//
// Responsibilities:
// - Implements the stack-safe iterative `_merge` entry point and `_MergeSession`
//   state machine driver (`MergePhase` / `MergeFrame`); phase handlers live in
//   `merge_start.dart` (`_MergeStart`) and `merge_iter.dart` (`_MergeIter`).
// - Owns merge-only helpers (`_maxPaddedGap`, `_owned`, `_isMergeContainer`,
//   `_limitedPair`, `_enforceListLimit`, `_extractLiveGeneratedFromTarget`,
//   `_applyPostKeyMetadata`, `_legacyScalarMergeKey`, `_isProtectedObjectKey`).
//
// Dependencies: `metadata.dart`, `list_limits.dart`, `map_keys.dart`,
// `copy.dart`, `compact.dart`, `combine.dart`, `SparseList`, and
// `codec.toJsString`.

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
  final MergeBudget? budget, {
  final int counted = 0,
}) {
  // Parsed lists keep `Undefined` holes until `compact`, and `a[n]` alone
  // leaves `n` of them: only the elements that exist count toward the limit.
  if (options == null || result.length <= options.listLimit) return result;
  // One count for the scan and the conversion, less what the step has counted
  // of what `result` was built from.
  final bool fits = _countDefinedElements(result) <= options.listLimit;
  final int read = fits ? _scannedCount(result) : _definedCount(result);
  if (read > counted) budget?.spend(read - counted);
  if (fits) return result;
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
  final bool targetUsesKeyRefs = _usesGeneratedKeyRefs(currentTarget);
  final Set<String>? targetRefs =
      targetUsesKeyRefs ? _overflowGeneratedKeyRefs[currentTarget] : null;
  final Set<BigInt> liveGen = <BigInt>{};
  final Set<String>? liveRefs =
      destIsPureIdentity ? Set<String>.identity() : null;

  for (final dynamic k in currentTarget.keys) {
    if (k is! String) continue;
    if (targetUsesKeyRefs && (targetRefs == null || !targetRefs.contains(k))) {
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
  required final MergeBudget? budget,
}) {
  if (liveSourceMap != null && _isOverflow(liveSourceMap)) {
    // Merging as arrays, the target's maximum grows key by key: taking the
    // source's whole maximum at once would reserve slots not yet visited,
    // and a later collision would be appended past them (Node qs 6.17.2).
    final BigInt sMax = appendCollisions && _isOverflow(activeTarget)
        ? _getOverflowIndex(activeTarget)
        : _getOverflowIndex(liveSourceMap);
    if (!_isOverflow(activeTarget)) {
      budget?.spend(activeTarget.length);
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
        _setConflictIndex(activeTarget, nextConflict, candidateKey: targetKey);
      }
    }
  }
}

String? _legacyScalarMergeKey(final dynamic source) {
  if (source == null || source == '') return null;
  return switch (source) {
    String value => value,
    double value => codec.toJsString(value),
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

/// Implementation of [Utils.merge].
dynamic _merge(
  final dynamic target,
  final dynamic source, [
  final DecodeOptions? options = const DecodeOptions(),
  final Map<Object, Object>? copyMemo,
  final bool trackCycles = false,
  final Set<Object>? copiedContainers,
  final Map<Object, Object>? widenedReplacements,
  final MergeBudget? budget,
]) =>
    _MergeSession(
      target: target,
      source: source,
      options: options,
      copyMemo: copyMemo,
      trackCycles: trackCycles,
      copiedContainers: copiedContainers,
      widenedReplacements: widenedReplacements,
      budget: budget,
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
    required this.budget,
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

  /// Counts the entries each step reads, copies or scans.
  final MergeBudget? budget;

  /// Counts a pass over [entries] entries by the step of [frame], less what the
  /// step has already counted: it counts what goes into it once.
  void _pass(final MergeFrame frame, final int entries) {
    if (entries > frame.counted) {
      budget?.spend(entries - frame.counted);
      frame.counted = entries;
    }
  }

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

  // Lazily recorded finalized `Set` containers awaiting post-merge copy-on-write
  // compaction when merging without decode-level `copiedContainers`. Deferring
  // compaction to the end of `run()` defers descendant copy-on-write
  // materialization until all frames finish and shares one identity cache
  // across sibling and nested `Set` merges.
  List<Set<dynamic>>? _setsToCompact;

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
    budget?.spend(map.length);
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
              if (preWideningStringKeys == null) budget?.spend(oldMap.length);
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
              if (preWideningStringKeys == null) budget?.spend(oldMap.length);
              preWideningStringKeys ??=
                  _buildPreExistingUniqueStringKeys(oldMap);
              final String? stored = preWideningStringKeys[pendingKey];
              if (stored != null) {
                f.pendingWriteKey = stored;
              }
            }
          } else if (becameIdentityForObjects) {
            if (preWideningObjectKeys == null) {
              budget?.spend(oldMap.length);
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
    while (stack.isNotEmpty) {
      final MergeFrame frame = stack.last;
      switch (frame.phase) {
        case MergePhase.start:
          _stepStart(frame);
        case MergePhase.mapIter:
          _stepMapIter(frame);
        case MergePhase.listIter:
          _stepListIter(frame);
      }
    }
    final List<Set<dynamic>>? sets = _setsToCompact;
    if (sets != null) {
      final Map<Object, Object> copies = Map<Object, Object>.identity();
      final Set<Object> clean = Set<Object>.identity();
      for (int i = 0; i < sets.length; i++) {
        _compactSetInPlace(sets[i], copies: copies, clean: clean);
      }
    }
    return result;
  }
}
