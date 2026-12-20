import 'dart:collection' show HashMap, HashSet, LinkedHashMap, SplayTreeMap;
import 'dart:convert' show Encoding, utf8;

import 'package:meta/meta.dart' show internal, visibleForTesting;
import 'package:qs_dart/src/enums/format.dart';
import 'package:qs_dart/src/enums/merge_phase.dart';
import 'package:qs_dart/src/models/decode_options.dart';
import 'package:qs_dart/src/models/merge_frame.dart';
import 'package:qs_dart/src/models/sparse_list.dart';
import 'package:qs_dart/src/models/undefined.dart';
import 'package:qs_dart/src/utils/codec.dart' as codec;

part 'utils/combine.dart';
part 'utils/compact.dart';
part 'utils/copy.dart';
part 'utils/list_limits.dart';
part 'utils/map_keys.dart';
part 'utils/metadata.dart';

/// Internal utilities and helpers used by the library.
///
/// This class gathers low-level building blocks used by the public
/// encoder/decoder. A few important notes about behavior:
///
/// - Unless explicitly stated, functions here are **pure** (no side effects).
///   The notable exception is [compact], which **mutates** the provided
///   map/list graph in place to remove `Undefined` markers.
/// - [encode] and [decode] here operate on **scalar tokens** only; traversal
///   and joining of keys/values is handled at a higher level.
/// - Several functions accept/return `dynamic` for performance and to match
///   the permissive behavior of the original Node.js `qs` implementation.
@internal
final class Utils {
  /// Maximum safe canonical array index (`2^53 - 1`, Decision D9).
  ///
  /// ### Canonical Numeric Index Domain (Decision D9)
  /// - Canonical bracket, overflow, and conflict indices are strictly
  ///   non-negative ASCII decimal strings without leading zeros in
  ///   `0..=maxSafeArrayIndex` (`9007199254740991`).
  /// - Matches the exact lossless IEEE-754 integer domain across Dart VM,
  ///   `dart2js`, Rust, Kotlin, and Python; numeric-looking keys `>= 2^53` stay
  ///   ordinary string map keys instead of reproducing JS precision-loss
  ///   overwrites (`2^53 + 1 === 2^53`).
  /// - [parseCanonicalIndex] bounds length to `<= 16` ASCII digits before
  ///   parsing `BigInt`, and [_parseBoundedGeneratedIndex] bounds digit width
  ///   to the active overflow index width.
  /// - Overflow appends and scalar-first shifts use exact `BigInt` arithmetic,
  ///   skip occupied explicit string keys without overwriting user data, and
  ///   lazily record generated indices `> maxSafeArrayIndex` (plus exact
  ///   `String` key references via `Set<String>.identity()` on pure identity
  ///   maps) so subsequent shifts move generated slots monotonically while
  ///   leaving explicit keys untouched.
  @internal
  static final BigInt maxSafeArrayIndex = BigInt.parse('9007199254740991');

  /// Elements visited or copied while merging and compacting. It counts only
  /// when assertions are on, so that a test can check how decoding scales
  /// without timing it.
  @visibleForTesting
  static int debugDecodeWork = 0;

  /// Parses [key] as a canonical ASCII non-negative decimal integer in
  /// `0..=maxSafeArrayIndex` without leading zeros.
  @internal
  static BigInt? parseCanonicalIndex(final String key) =>
      _parseCanonicalIndex(key);

  /// Marks a map as an overflow container with the given `int` max index.
  @internal
  static T markOverflow<T extends Map<dynamic, dynamic>>(
    final T obj,
    final int maxIndex,
  ) =>
      _markOverflow<T>(obj, maxIndex);

  /// Marks a map as an overflow container with a [BigInt] max index and
  /// optional generated-index provenance.
  @internal
  static T markOverflowBigInt<T extends Map<dynamic, dynamic>>(
    final T obj,
    final BigInt maxIndex, {
    final Set<BigInt>? generatedIndices,
    final Set<String>? generatedKeyRefs,
  }) =>
      _markOverflowBigInt<T>(obj, maxIndex,
          generatedIndices: generatedIndices,
          generatedKeyRefs: generatedKeyRefs);

  /// Returns `true` if the given object is marked as an overflow container.
  @internal
  static bool isOverflow(final dynamic obj) => _isOverflow(obj);

  /// Returns the tracked max numeric index for an overflow map, or `null`.
  @internal
  static BigInt? getOverflowIndex(final Map<dynamic, dynamic> obj) =>
      _getOverflowIndexOrNull(obj);

  /// Returns the tracked generated overflow indices (`> maxSafeArrayIndex`), or `null`.
  @internal
  static Set<BigInt>? getOverflowGeneratedIndices(
    final Map<dynamic, dynamic> obj,
  ) =>
      _getOverflowGeneratedIndices(obj);

  /// Returns the tracked generated key references on pure identity maps, or `null`.
  @internal
  static Set<String>? getOverflowGeneratedKeyRefs(
    final Map<dynamic, dynamic> obj,
  ) =>
      _getOverflowGeneratedKeyRefs(obj);

  /// Marks a container (`List` or `Map`) as produced by a `strictMerge` conflict.
  @internal
  static T markConflict<T extends Object>(
    final T obj,
    final BigInt maxIndex,
  ) =>
      _markConflict<T>(obj, maxIndex);

  /// Returns `true` if [obj] is marked as a `strictMerge` conflict container.
  @internal
  static bool isConflict(final dynamic obj) => _isConflict(obj);

  /// Copies the entries of the top-level structured input map in iteration order
  /// without aliasing [input] into [memo] or [copiedContainers] and without
  /// collapsing distinct keys from identity or custom-equality top-level maps.
  @internal
  static List<MapEntry<String, dynamic>> copyTopLevelInputEntries(
    final Map<String, dynamic> input,
    final Map<Object, Object> memo,
    final Set<Object> copiedContainers,
  ) =>
      _copyTopLevelInputEntries(input, memo, copiedContainers);

  /// Resolves [value] to its latest promoted/widened container representative.
  @internal
  static dynamic resolveReplacement(
    final dynamic value,
    final Map<Object, Object>? replacements,
  ) =>
      _resolveReplacement(value, replacements);

  /// Iteratively copies structured input containers (`Map` and `List`),
  /// preserving shared references, cycles, overflow/conflict metadata, and
  /// key-equality semantics while leaving `Set`, generic non-`List` `Iterable`,
  /// and opaque objects intact by reference.
  @internal
  static dynamic copyInputValue(
    final dynamic value,
    final Map<Object, Object> memo, [
    final Set<Object>? copiedContainers,
  ]) =>
      _copyInputValue(value, memo, copiedContainers);

  /// A shallow copy of [map] with its key equality and overflow metadata.
  @internal
  static Map<dynamic, dynamic> copyMap(final Map<dynamic, dynamic> map) =>
      _copyMap(map);

  @internal
  static Map<String, dynamic> createDefinedIndexMap(final List<dynamic> list) =>
      _createDefinedIndexMap(list);

  @internal
  static Never throwListLimitExceeded(final int listLimit) =>
      _throwListLimitExceeded(listLimit);

  /// The largest gap a list is padded across before it is kept sparse.
  static const int _maxPaddedGap = 8;

  /// [map] itself, or a copy when the decoder does not own it: a custom decoder
  /// can return a map from an earlier result, which must not change. Structured
  /// input has been copied up front.
  static Map<dynamic, dynamic> _owned(
    final Map<dynamic, dynamic> map,
    final Map<Object, Object>? copyMemo,
    final Set<Object>? copiedContainers,
  ) {
    if (copyMemo != null ||
        copiedContainers == null ||
        copiedContainers.contains(map)) {
      return map;
    }
    final Map<dynamic, dynamic> copy = copyMap(map);
    copiedContainers.add(copy);
    return copy;
  }

  static bool _isMergeContainer(final dynamic value) =>
      value is Map || value is Iterable;

  static dynamic _limitedPair(
    final dynamic first,
    final dynamic second,
    final DecodeOptions? options,
  ) {
    final List<dynamic> pair = <dynamic>[first, second];
    if (options != null && pair.length > options.listLimit) {
      if (options.throwOnLimitExceeded) {
        throwListLimitExceeded(options.listLimit);
      }
      return markOverflow(createIndexMap(pair), 1);
    }
    return pair;
  }

  static dynamic _enforceListLimit(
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
      throwListLimitExceeded(options.listLimit);
    }
    return markOverflow(_createDefinedIndexMap(result), result.length - 1);
  }

  static (Set<BigInt>?, Set<String>?) _extractLiveGeneratedFromTarget(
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

  static void _applyPostKeyMetadata(
    final Map<dynamic, dynamic> activeTarget,
    final Map<dynamic, dynamic>? liveSourceMap,
    final dynamic rawKey,
    final dynamic targetKey, {
    required final bool appendCollisions,
  }) {
    if (liveSourceMap != null && isOverflow(liveSourceMap)) {
      // Merging as arrays, the target's maximum grows key by key: taking the
      // source's whole maximum at once would reserve slots not yet visited,
      // and a later collision would be appended past them (Node qs 6.17.2).
      final BigInt sMax = appendCollisions && isOverflow(activeTarget)
          ? _getOverflowIndex(activeTarget)
          : _getOverflowIndex(liveSourceMap);
      if (!isOverflow(activeTarget)) {
        markOverflowBigInt(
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
      if (isOverflow(activeTarget)) {
        final BigInt curMax = _getOverflowIndex(activeTarget);
        final BigInt nextMax = _updateCanonicalMax(curMax, targetKey);
        if (nextMax > curMax) {
          _setOverflowIndex(activeTarget, nextMax);
        }
      }
      if (isConflict(activeTarget)) {
        final BigInt curConflict = _getConflictIndex(activeTarget);
        final BigInt nextConflict = _updateCanonicalMax(curConflict, targetKey);
        if (nextConflict > curConflict) {
          markConflict(activeTarget, nextConflict);
        }
      }
    }
  }

  static String? _legacyScalarMergeKey(final dynamic source) {
    if (source == null || source == '') return null;
    return switch (source) {
      String value => value,
      double value => toJsString(value),
      num value => value.toString(),
      BigInt value => value.toString(),
      bool value => value.toString(),
      Enum value => value.name,
      _ => null,
    };
  }

  static bool _isProtectedObjectKey(final String key) => const <String>{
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
  static dynamic merge(
    final dynamic target,
    final dynamic source, [
    final DecodeOptions? options = const DecodeOptions(),
    final Map<Object, Object>? copyMemo,
    final bool trackCycles = false,
    final Set<Object>? copiedContainers,
    final Map<Object, Object>? widenedReplacements,
  ]) {
    late dynamic result;
    // Named post-v6.17.1 safety exception (upstream 6b64e77 / Decision D6):
    // track active (target, source) container pairs on structured-input merges
    // so meeting cyclic containers terminate cleanly in the iterative stack.
    final Map<Object, Set<Object>>? activePairs =
        trackCycles ? Map<Object, Set<Object>>.identity() : null;
    // O(1) reverse index from active container object -> active frames referencing it,
    // avoiding O(depth) stack scans during map widening on deep graphs.
    final Map<Object, List<MergeFrame>>? framesByActiveObj =
        trackCycles ? Map<Object, List<MergeFrame>>.identity() : null;
    // Incrementally maintained per-map index of unique numeric-starting String
    // keys for pure-identity maps. Each frame captures only the subset matching
    // its own sourceKeys, bounding time and memory by O(|input|) even under
    // repeated per-level rewrites or new numeric insertions across deep chains.
    final Map<Map<dynamic, dynamic>, Map<String, String?>>
        liveUniqueNumericKeys =
        Map<Map<dynamic, dynamic>, Map<String, String?>>.identity();

    bool isNumericStartingString(final dynamic key) {
      if (key is! String || key.isEmpty) return false;
      final int cu = key.codeUnitAt(0);
      return cu >= 0x30 && cu <= 0x39;
    }

    Map<String, String?> getLiveUniqueNumericKeys(
      final Map<dynamic, dynamic> map,
    ) {
      final Map<String, String?>? existing = liveUniqueNumericKeys[map];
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
      liveUniqueNumericKeys[map] = unique;
      return unique;
    }

    void recordLiveNumericKey(
      final Map<dynamic, dynamic> map,
      final dynamic key,
    ) {
      if (!isNumericStartingString(key)) return;
      final Map<String, String?>? unique = liveUniqueNumericKeys[map];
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
      final List<MergeFrame> bucket =
          framesByActiveObj!.putIfAbsent(obj, () => <MergeFrame>[]);
      bucket.add(frame);
    }

    void unindexActiveFrame(final Object obj, final MergeFrame frame) {
      final List<MergeFrame>? bucket = framesByActiveObj![obj];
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
        framesByActiveObj.remove(obj);
      }
    }

    bool enterActivePair(
      final MergeFrame frame,
      final dynamic targetContainer,
      final dynamic sourceContainer,
    ) {
      if (activePairs == null || frame.activePairTarget != null) {
        return true;
      }
      if (!_isMergeContainer(targetContainer) ||
          !_isMergeContainer(sourceContainer)) {
        return true;
      }
      final Object tObj = targetContainer as Object;
      final Object sObj = sourceContainer as Object;
      final Set<Object> seenSources =
          activePairs.putIfAbsent(tObj, Set<Object>.identity);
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
      if (tObj == null || sObj == null || activePairs == null) return;
      final Set<Object>? seenSources = activePairs[tObj];
      seenSources?.remove(sObj);
      if (seenSources != null && seenSources.isEmpty) {
        activePairs.remove(tObj);
      }
      unindexActiveFrame(tObj, frame);
      if (!identical(tObj, sObj)) {
        unindexActiveFrame(sObj, frame);
      }
      frame.activePairTarget = null;
      frame.activePairSource = null;
    }

    final List<MergeFrame> stack = [
      MergeFrame(
        target: target,
        source: source,
        options: options,
        onResult: (final dynamic value) => result = value,
      ),
    ];

    void onTargetWidened(
      final Map<dynamic, dynamic> oldMap,
      final Map<dynamic, dynamic> newMap,
    ) {
      if (identical(oldMap, newMap)) return;
      liveUniqueNumericKeys.remove(oldMap);
      liveUniqueNumericKeys.remove(newMap);
      if (framesByActiveObj == null) return;
      final List<MergeFrame>? affected = framesByActiveObj.remove(oldMap);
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
        final Set<Object>? seenSources = activePairs![t];
        seenSources?.remove(s);
        if (seenSources != null && seenSources.isEmpty) {
          activePairs.remove(t);
        }
        final Object nextT = identical(t, oldMap) ? newMap : t;
        final Object nextS = identical(s, oldMap) ? newMap : s;
        activePairs.putIfAbsent(nextT, Set<Object>.identity).add(nextS);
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
      if (framesByActiveObj == null) return;
      final List<MergeFrame>? affected = framesByActiveObj.remove(oldList);
      if (affected == null) return;
      for (final MergeFrame f in affected) {
        if (identical(f.targetList, oldList)) {
          f.targetList = newList;
        }
        final Object? t = f.activePairTarget;
        final Object? s = f.activePairSource;
        if (t == null || s == null) continue;
        final Set<Object>? seenSources = activePairs![t];
        seenSources?.remove(s);
        if (seenSources != null && seenSources.isEmpty) {
          activePairs.remove(t);
        }
        final Object nextT = identical(t, oldList) ? newList : t;
        final Object nextS = identical(s, oldList) ? newList : s;
        activePairs.putIfAbsent(nextT, Set<Object>.identity).add(nextS);
        f.activePairTarget = nextT;
        f.activePairSource = nextS;
        indexActiveFrame(newList, f);
      }
    }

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
                              : copyInputValue(el, copyMemo, copiedContainers),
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
                  (currentTarget is List && isConflict(currentTarget))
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
                  throwListLimitExceeded(frame.options!.listLimit);
                }
                final Map<String, dynamic> overflow =
                    _createDefinedIndexMap(currentTarget);
                overflow[nextIndex.toString()] = currentSource;
                stack.removeLast();
                frame.onResult(markOverflow(overflow, nextIndex));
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
              if (!canReuseList && isConflict(currentTarget)) {
                markConflict(merged, _getConflictIndex(currentTarget));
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
                            ? copyInputValue(el, copyMemo, copiedContainers)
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
                frame.appendCollisions = isOverflow(currentTarget) &&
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
                        ? copyInputValue(item, copyMemo, copiedContainers)
                        : item,
              };
              frame.source = sourceMap;
              frame.phase = MergePhase.start;
              continue;
            }
            if (isOverflow(currentTarget)) {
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
                isConflict(currentTarget)) {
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
                throwListLimitExceeded(frame.options!.listLimit);
              }
              appendTarget[nextKeyStr] = currentSource;
              recordLiveNumericKey(appendTarget, nextKeyStr);
              markConflict(appendTarget, nextConflict);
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
                    ? markConflict(conflict, BigInt.one)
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
                              ? copyInputValue(item, copyMemo, copiedContainers)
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
                    ? copyInputValue(item, copyMemo, copiedContainers)
                    : item;
              }
            }
            if (currentTarget is List && isConflict(currentTarget)) {
              markConflict(mergeTarget, BigInt.from(currentTarget.length - 1));
            } else if (currentTarget is List && isOverflow(currentSource)) {
              // An overflow map is an array past `listLimit`: an array that
              // meets it becomes one too, and the two merge as arrays.
              markOverflowBigInt(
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

          if (isOverflow(currentSource)) {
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
                final BigInt? canonical = parseCanonicalIndex(k);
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
              if (dest > maxSafeArrayIndex) {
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
              markOverflowBigInt(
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
                ? markConflict(combined, BigInt.from(combined.length - 1))
                : limited,
          );
          continue;
        }

        if (!enterActivePair(frame, currentTarget, currentSource)) {
          stack.removeLast();
          frame.onResult(currentTarget);
          continue;
        }

        final bool targetOverflow = isOverflow(currentTarget);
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
            markOverflowBigInt(
              mergeTarget,
              _getOverflowIndex(currentTarget),
              generatedIndices: liveGen,
              generatedKeyRefs: liveRefs,
            );
            if (_isNamedOverflow(currentTarget)) {
              _markNamedOverflow(mergeTarget);
            }
          }
          if (isConflict(currentTarget)) {
            markConflict(mergeTarget, _getConflictIndex(currentTarget));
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
            isOverflow(currentSource) &&
            !_isNamedOverflow(currentTarget) &&
            !isConflict(currentTarget);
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
              liveSourceMap != null && isOverflow(liveSourceMap);
          if (rawKey is String &&
              !liveSourceIsPure &&
              !mergeTarget.containsKey(rawKey) &&
              frame.preExistingUniqueStringKeys != null &&
              (frame.sourceMap == null ||
                  isOverflow(mergeTarget) ||
                  sourceCurrentlyOverflow ||
                  isConflict(mergeTarget))) {
            bool isSynthesizedSlot = parseCanonicalIndex(rawKey) != null;
            if (!isSynthesizedSlot && isOverflow(mergeTarget)) {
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
                  (parseCanonicalIndex(rawKey) == null &&
                      _parseLiveGeneratedIndex(mergeTarget, targetKey) ==
                          null))) {
            _markNamedOverflow(mergeTarget);
          }
          continue;
        }

        if (!frame.appendCollisions &&
            liveSourceMap != null &&
            isOverflow(liveSourceMap)) {
          final BigInt sMax = _getOverflowIndex(liveSourceMap);
          if (!isOverflow(mergeTarget)) {
            markOverflowBigInt(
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
            isOverflow(mergeTarget)) {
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
            throwListLimitExceeded(frame.options!.listLimit);
          }
          final Map<String, dynamic> overflow = markOverflow(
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
          markConflict(targetList, frame.targetConflictIndex!);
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
          ? copyInputValue(rawItem, copyMemo!, copiedContainers)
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
        if (isConflict(oldList)) {
          markConflict(sparse, _getConflictIndex(oldList));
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

  /// Dart representation of JavaScript’s deprecated `escape` function.
  ///
  /// See MDN: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/escape
  ///
  /// - Kept only for RFC1738/latin1 compatibility paths.
  /// - Prefer `Uri.encodeComponent`; this helper is used internally when
  ///   `charset == latin1` to mirror legacy behavior.
  @internal
  @visibleForTesting
  @Deprecated('Use Uri.encodeComponent instead')
  static String escape(
    final String str, {
    final Format? format = Format.rfc3986,
  }) =>
      // ignore: deprecated_member_use_from_same_package
      codec.escape(str, format: format);

  /// Dart representation of JavaScript’s deprecated `unescape` function.
  ///
  /// See MDN: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/unescape
  ///
  /// Used only for latin1 compatibility in [decode]. Prefer
  /// `Uri.decodeComponent` for UTF‑8.
  @internal
  @visibleForTesting
  @Deprecated('Use Uri.decodeComponent instead')
  static String unescape(final String str) =>
      // ignore: deprecated_member_use_from_same_package
      codec.unescape(str);

  /// Formats a [double] like JavaScript `String(x)`.
  ///
  /// `double.toString` already writes the shortest round-trip digits with
  /// JavaScript's notation rules (plain when `1e-6 <= |x| < 1e21`, otherwise
  /// `1e+21` / `1e-7`), but on the VM it adds `.0` to whole numbers and keeps
  /// the sign of `-0.0`. JavaScript writes `2` and `0`.
  static String formatDouble(final double value) => codec.formatDouble(value);

  /// Stringifies a scalar or key like JavaScript `String(x)`: doubles via
  /// [formatDouble], anything else via `toString()`.
  static String toJsString(final Object? value) => codec.toJsString(value);

  /// Percent-encodes a **scalar** value into a query-safe token.
  ///
  /// - Returns `''` for container/sentinel types (Map/Iterable/Symbol/Record/Future/Undefined).
  /// - Accepts `ByteBuffer` (decoded using `charset`) and any other scalar via
  ///   `toString()`; doubles are written like JavaScript (see [formatDouble]).
  /// - Chunks long strings in `_segmentLimit` pieces for throughput.
  /// - When `format == Format.rfc1738` and `charset == utf8`, allows `(` and `)` as unreserved.
  /// - When `charset == latin1`, encodes per ISO-8859-1 rules (`A-Za-z0-9@*_-./` unreserved,
  ///   `(` and `)` percent-encoded in every format, and code points beyond Latin-1 as
  ///   percent-encoded numeric entities `%26%23NNNN%3B`) to match Node’s `qs`.
  ///
  /// Note: Higher-level encoders are responsible for key assembly and joining.
  static String encode(
    final dynamic value, {
    final Encoding charset = utf8,
    final Format? format = Format.rfc3986,
  }) =>
      codec.encode(value, charset: charset, format: format);

  /// Decodes a percent-encoded token back to a scalar string.
  ///
  /// - Treats `'+'` as space before decoding (URL form semantics).
  /// - UTF‑8 path uses `Uri.decodeComponent`; on parse errors the original
  ///   string (with `'+'` → space) is returned.
  /// - latin1 path replaces `%XX` sequences via [unescape]; failures fall back
  ///   to returning the input unchanged (after `'+'` handling).
  ///
  /// Returns `null` if `str` is `null`.
  static String? decode(final String? str, {final Encoding? charset = utf8}) =>
      codec.decode(str, charset: charset);

  /// Returns `true` if `val` is a scalar we should encode as-is.
  ///
  /// Scalars include: `num`, `BigInt`, `bool`, `Enum`, `DateTime`, `Duration`,
  /// `String` (optionally empty handling via `skipNulls`), and `Uri`.
  /// Containers (`Iterable`, `Map`) and special cases (`Symbol`, `Record`,
  /// `Future`, [Undefined]) return `false`.
  ///
  /// When `skipNulls == true`, empty strings and empty `Uri.toString()` return `false`.
  static bool isNonNullishPrimitive(
    final dynamic val, [
    final bool skipNulls = false,
  ]) =>
      codec.isNonNullishPrimitive(val, skipNulls);

  /// Generic emptiness predicate for values handled by the encoder.
  ///
  /// Treats `null`, [Undefined], empty strings, empty iterables and empty maps
  /// as “empty”.
  static bool isEmpty(final dynamic val) => codec.isEmpty(val);

  /// Decodes decimal numeric HTML entities like `&#169;` into Unicode characters.
  ///
  /// - Only decimal entities are recognized (`&#NNN;`); malformed or partial
  ///   sequences stay untouched.
  /// - Code points above `U+FFFF` become surrogate pairs.
  /// - A value above `U+10FFFF` is not a code point and decodes to `U+FFFD`,
  ///   however many digits it has: digit parsing saturates, so a run of
  ///   thousands of digits costs one linear scan and no big integers.
  /// - A surrogate-half entity decodes to `U+FFFD` unless it is a high half
  ///   (`&#55357;`) immediately followed by a low half (`&#56832;`): older
  ///   ISO-8859-1 `stringify` output wrote an astral character as two such
  ///   entities, and they still combine into that one character.
  static String interpretNumericEntities(final String s) =>
      codec.interpretNumericEntities(s);

  /// Removes [Undefined] markers from maps/lists **in place** for owned
  /// containers, and copies-on-write any borrowed (unowned) container whose
  /// reachable graph needs compaction.
  ///
  /// - Traverses iteratively with an **identity-based** visited set to tolerate
  ///   cycles without recursion.
  /// - Preserves insertion order of `Map`/`List`.
  /// - Leaves borrowed containers that need no compaction untouched by identity.
  /// - Safe for decode results (decode tracks owned containers in
  ///   [copiedContainers]); when [copiedContainers] is `null`, all visited
  ///   containers are treated as owned and mutated in place.
  ///
  /// Returns the same `root` instance for chaining.
  static Map<String, dynamic> compact(
    final Map<String, dynamic> root, [
    final Map<Object, Object>? widenedReplacements,
    final Set<Object>? copiedContainers,
  ]) =>
      _compact(root, widenedReplacements, copiedContainers);

  /// Concatenates two values, spreading iterables.
  ///
  /// When [listLimit] is provided and exceeded, returns a map with string keys.
  /// When [throwOnLimitExceeded] is true, throws instead of returning an
  /// overflow map.
  ///
  /// **Note:** If [a] is already an overflow object, this method mutates [a]
  /// in place by appending entries from [b], unless strict limit enforcement
  /// throws first.
  ///
  /// Examples:
  /// ```dart
  /// combine([1,2], 3); // [1,2,3]
  /// combine('a', ['b','c']); // ['a','b','c']
  /// ```
  static dynamic combine(
    final dynamic a,
    final dynamic b, {
    final int? listLimit,
    final bool throwOnLimitExceeded = false,
  }) =>
      _combine(a, b,
          listLimit: listLimit, throwOnLimitExceeded: throwOnLimitExceeded);

  /// Applies `fn` to a scalar or maps it over an iterable, returning the result.
  ///
  /// Handy when a caller may pass a single value or a collection.
  static dynamic apply<T>(dynamic val, final T Function(T) fn) =>
      _apply<T>(val, fn);

  /// Create an index-keyed map from an iterable.
  static Map<String, dynamic> createIndexMap(final Iterable it) =>
      _createIndexMap(it);
}

bool _countWork(final int elements) {
  Utils.debugDecodeWork += elements;
  return true;
}
