// ignore_for_file: deprecated_member_use_from_same_package

import 'dart:collection' show HashMap, HashSet, LinkedHashMap, SplayTreeMap;
import 'dart:convert' show latin1, utf8, Encoding;
import 'dart:typed_data' show ByteBuffer;

import 'package:meta/meta.dart' show internal, visibleForTesting;
import 'package:qs_dart/src/enums/format.dart';
import 'package:qs_dart/src/enums/merge_phase.dart';
import 'package:qs_dart/src/models/decode_options.dart';
import 'package:qs_dart/src/models/merge_frame.dart';
import 'package:qs_dart/src/models/sparse_list.dart';
import 'package:qs_dart/src/models/undefined.dart';

part 'constants/hex_table.dart';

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
  static const int _segmentLimit = 1024;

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

  static final Type _plainStringMapType = <String, dynamic>{}.runtimeType;
  static final Type _plainDynamicMapType = <dynamic, dynamic>{}.runtimeType;

  /// Verified `String`-keyed identity map runtime types (VM & `dart2js`).
  static final Set<Type> _stringIdentityMapTypes = _identityMapTypes<String>();

  /// Verified broad-key identity map runtime types (VM & `dart2js`).
  static final Set<Type> _broadIdentityMapTypes = <Type>{
    ..._identityMapTypes<dynamic>(),
    ..._identityMapTypes<Object>(),
    ..._identityMapTypes<Object?>(),
  };

  static Set<Type> _identityMapTypes<K>() => <Type>{
        Map<K, dynamic>.identity().runtimeType,
        Map<K, Object?>.identity().runtimeType,
        Map<K, Object>.identity().runtimeType,
        Map<K, String>.identity().runtimeType,
        Map<K, int>.identity().runtimeType,
        Map<K, bool>.identity().runtimeType,
        Map<K, bool?>.identity().runtimeType,
        HashMap<K, dynamic>.identity().runtimeType,
        HashMap<K, Object?>.identity().runtimeType,
        HashMap<K, Object>.identity().runtimeType,
        HashMap<K, String>.identity().runtimeType,
        HashMap<K, int>.identity().runtimeType,
        HashMap<K, bool>.identity().runtimeType,
        HashMap<K, bool?>.identity().runtimeType,
      };

  /// Tracks array-overflow objects (from listLimit) without mutating user data.
  static final Expando<BigInt> _overflowIndex =
      Expando<BigInt>('qsOverflowIndex');

  /// Tracks generated overflow indices above [maxSafeArrayIndex].
  static final Expando<Set<BigInt>> _overflowGeneratedIndices =
      Expando<Set<BigInt>>('qsOverflowGeneratedIndices');

  /// Tracks exact generated `String` key references on pure identity maps.
  static final Expando<Set<String>> _overflowGeneratedKeyRefs =
      Expando<Set<String>>('qsOverflowGeneratedKeyRefs');

  /// Tracks overflow maps that hold a named (non-index) key or were merged
  /// into as an object: those are objects past `listLimit`, not stand-ins for
  /// an array, so a later array does not merge into them as an array.
  static final Expando<bool> _namedOverflow = Expando<bool>('qsNamedOverflow');

  /// Tracks containers created by `strictMerge` object/primitive conflicts.
  static final Expando<BigInt> _conflictIndex =
      Expando<BigInt>('qsConflictIndex');

  /// Tracks maps allocated with pure reference-identity key equality.
  static final Expando<bool> _pureIdentityMaps =
      Expando<bool>('qsPureIdentityMaps');

  /// Tracks maps allocated with hybrid equality (`String` by value, non-`String` by identity).
  static final Expando<bool> _hybridIdentityMaps =
      Expando<bool>('qsHybridIdentityMaps');

  /// Tracks lists created by [copyInputValue] that may be aliased or cyclic in structured input.
  static final Expando<bool> _copiedInputList =
      Expando<bool>('qsCopiedInputList');

  /// Parses [key] as a canonical ASCII non-negative decimal integer in
  /// `0..=maxSafeArrayIndex` without leading zeros.
  @internal
  static BigInt? parseCanonicalIndex(final String key) {
    final int len = key.length;
    if (len == 0 || len > 16) return null;
    if (len == 1) {
      final int cu = key.codeUnitAt(0);
      return (cu >= 0x30 && cu <= 0x39) ? BigInt.from(cu - 0x30) : null;
    }
    if (key.codeUnitAt(0) == 0x30 /* '0' */) return null;
    for (int i = 0; i < len; i++) {
      final int cu = key.codeUnitAt(i);
      if (cu < 0x30 || cu > 0x39) return null;
    }
    final BigInt? parsed = BigInt.tryParse(key);
    if (parsed == null || parsed > maxSafeArrayIndex) return null;
    return parsed;
  }

  /// Bounded canonical decimal parser used only for checking keys against
  /// generated overflow indices (`> maxSafeArrayIndex`).
  static BigInt? _parseBoundedGeneratedIndex(
    final String key,
    final int maxDigits,
  ) {
    final int len = key.length;
    if (len < 16 || len > maxDigits) return null;
    if (key.codeUnitAt(0) == 0x30 /* '0' */) return null;
    for (int i = 0; i < len; i++) {
      final int cu = key.codeUnitAt(i);
      if (cu < 0x30 || cu > 0x39) return null;
    }
    return BigInt.tryParse(key);
  }

  /// Marks a map as an overflow container with the given `int` max index.
  @internal
  static T markOverflow<T extends Map<dynamic, dynamic>>(
    final T obj,
    final int maxIndex,
  ) =>
      markOverflowBigInt(obj, BigInt.from(maxIndex));

  /// Marks a map as an overflow container with a [BigInt] max index and
  /// optional generated-index provenance.
  @internal
  static T markOverflowBigInt<T extends Map<dynamic, dynamic>>(
    final T obj,
    final BigInt maxIndex, {
    final Set<BigInt>? generatedIndices,
    final Set<String>? generatedKeyRefs,
  }) {
    _overflowIndex[obj] = maxIndex;
    _overflowGeneratedIndices[obj] =
        (generatedIndices != null && generatedIndices.isNotEmpty)
            ? generatedIndices
            : null;
    _overflowGeneratedKeyRefs[obj] =
        (generatedKeyRefs != null && generatedKeyRefs.isNotEmpty)
            ? generatedKeyRefs
            : null;
    return obj;
  }

  /// Returns `true` if the given object is marked as an overflow container.
  @internal
  static bool isOverflow(final dynamic obj) =>
      obj is Map && _overflowIndex[obj] != null;

  /// Returns the tracked max numeric index for an overflow map, or `null`.
  @internal
  static BigInt? getOverflowIndex(final Map<dynamic, dynamic> obj) =>
      _overflowIndex[obj];

  /// Returns the tracked generated overflow indices (`> maxSafeArrayIndex`), or `null`.
  @internal
  static Set<BigInt>? getOverflowGeneratedIndices(
    final Map<dynamic, dynamic> obj,
  ) =>
      _overflowGeneratedIndices[obj];

  /// Returns the tracked generated key references on pure identity maps, or `null`.
  @internal
  static Set<String>? getOverflowGeneratedKeyRefs(
    final Map<dynamic, dynamic> obj,
  ) =>
      _overflowGeneratedKeyRefs[obj];

  static bool _isNamedOverflow(final Map<dynamic, dynamic> obj) =>
      _namedOverflow[obj] == true;

  static void _markNamedOverflow(final Map<dynamic, dynamic> obj) =>
      _namedOverflow[obj] = true;

  /// Returns the tracked max numeric index for an overflow map, or `-1`.
  static BigInt _getOverflowIndex(final Map<dynamic, dynamic> obj) =>
      _overflowIndex[obj] ?? -BigInt.one;

  /// Updates the tracked max numeric index for an overflow map.
  static void _setOverflowIndex(
    final Map<dynamic, dynamic> obj,
    final BigInt maxIndex,
  ) =>
      _overflowIndex[obj] = maxIndex;

  /// Marks a container (`List` or `Map`) as produced by a `strictMerge` conflict.
  @internal
  static T markConflict<T extends Object>(
    final T obj,
    final BigInt maxIndex,
  ) {
    _conflictIndex[obj] = maxIndex;
    return obj;
  }

  /// Returns `true` if [obj] is marked as a `strictMerge` conflict container.
  @internal
  static bool isConflict(final dynamic obj) =>
      (obj is Map || obj is List) && _conflictIndex[obj] != null;

  /// Returns the tracked conflict max index, or `-1`.
  static BigInt _getConflictIndex(final Object obj) =>
      _conflictIndex[obj] ?? -BigInt.one;

  /// Returns the larger of [current] and [parseCanonicalIndex(key)] (if valid).
  static BigInt _updateCanonicalMax(final BigInt current, final String key) {
    final BigInt? parsed = parseCanonicalIndex(key);
    if (parsed == null) {
      return current;
    }
    return parsed > current ? parsed : current;
  }

  /// Returns the max of [min] and every canonical numeric `String` key in [map].
  static BigInt _maxCanonicalNumericIndex(
    final Map<dynamic, dynamic> map,
    final BigInt min,
  ) {
    assert(_countWork(map.length));
    BigInt max = min;
    for (final dynamic key in map.keys) {
      if (key is String) {
        max = _updateCanonicalMax(max, key);
      }
    }
    return max;
  }

  static bool _isPureIdentityMap(final Map<dynamic, dynamic> map) =>
      _pureIdentityMaps[map] == true;

  static bool _isHybridIdentityMap(final Map<dynamic, dynamic> map) =>
      _hybridIdentityMaps[map] == true;

  static bool _hasEqualDistinctStringKeys(final Map<dynamic, dynamic> source) {
    if (source.length < 2) return false;
    final Set<String> seen = HashSet<String>();
    for (final dynamic key in source.keys) {
      if (key is String && !seen.add(key)) {
        return true;
      }
    }
    return false;
  }

  static bool _hasEqualDistinctKeys(final Map<dynamic, dynamic> source) {
    if (source.length < 2) return false;
    final Set<dynamic> seen = HashSet<dynamic>();
    for (final dynamic key in source.keys) {
      if (!seen.add(key)) {
        return true;
      }
    }
    return false;
  }

  /// Zero-heuristic verified-type key-mode classification (Decision F03b).
  static _MapKeyMode _mapKeyMode(final Map<dynamic, dynamic> source) {
    final Type type = source.runtimeType;
    if (type == _plainStringMapType || type == _plainDynamicMapType) {
      return _MapKeyMode.standard;
    }
    if (_pureIdentityMaps[source] == true) return _MapKeyMode.pureIdentity;
    if (_hybridIdentityMaps[source] == true) return _MapKeyMode.hybrid;

    if (_stringIdentityMapTypes.contains(type)) {
      return _MapKeyMode.pureIdentity;
    }
    if (_broadIdentityMapTypes.contains(type)) {
      for (final dynamic key in source.keys) {
        if (key is String) {
          return _MapKeyMode.pureIdentity;
        }
      }
      return _MapKeyMode.hybrid;
    }
    if (_hasEqualDistinctStringKeys(source)) {
      return _MapKeyMode.pureIdentity;
    }
    if (_hasEqualDistinctKeys(source)) {
      return _MapKeyMode.hybrid;
    }
    return _MapKeyMode.standard;
  }

  static _MapKeyMode _combineKeyModes(
    final _MapKeyMode a,
    final _MapKeyMode b,
  ) =>
      a.index >= b.index ? a : b;

  static Map<dynamic, dynamic> _createDestinationMap(
    final _MapKeyMode mode, {
    required final bool stringKeyed,
  }) {
    switch (mode) {
      case _MapKeyMode.pureIdentity:
        final Map<dynamic, dynamic> dest = stringKeyed
            ? LinkedHashMap<String, dynamic>.identity()
            : LinkedHashMap<dynamic, dynamic>.identity();
        _pureIdentityMaps[dest] = true;
        return dest;
      case _MapKeyMode.hybrid:
        final Map<dynamic, dynamic> dest = LinkedHashMap<dynamic, dynamic>(
          equals: (final dynamic a, final dynamic b) =>
              (a is String && b is String) ? a == b : identical(a, b),
          hashCode: (final dynamic k) =>
              k is String ? k.hashCode : identityHashCode(k),
        );
        _hybridIdentityMaps[dest] = true;
        return dest;
      case _MapKeyMode.standard:
        return stringKeyed ? <String, dynamic>{} : <dynamic, dynamic>{};
    }
  }

  static Set<String> _collectExactStringKeys(
    final Map<dynamic, dynamic> target,
  ) {
    assert(_countWork(target.length));
    final Set<String> keys = HashSet<String>();
    for (final dynamic key in target.keys) {
      if (key is String) {
        keys.add(key);
      }
    }
    return keys;
  }

  static Map<String, String?> _buildPreExistingUniqueStringKeys(
    final Map<dynamic, dynamic> map,
  ) {
    final Map<String, String?> unique = <String, String?>{};
    for (final dynamic key in map.keys) {
      if (key is String) {
        if (unique.containsKey(key)) {
          unique[key] = null;
        } else {
          unique[key] = key;
        }
      }
    }
    return unique;
  }

  static (BigInt, String) _nextFreeIndex(
    final Map<dynamic, dynamic> target,
    final BigInt currentMax, {
    final Set<String>? cachedExactStringKeys,
    final Map<String, String?>? liveNumericKeys,
  }) {
    BigInt candidate = currentMax + BigInt.one;
    if (liveNumericKeys != null) {
      String candidateStr = candidate.toString();
      while (liveNumericKeys.containsKey(candidateStr)) {
        candidate += BigInt.one;
        candidateStr = candidate.toString();
      }
      return (candidate, candidateStr);
    }
    if (_isPureIdentityMap(target) || target is SplayTreeMap) {
      final Set<String> exactKeys =
          cachedExactStringKeys ?? _collectExactStringKeys(target);
      String candidateStr = candidate.toString();
      while (exactKeys.contains(candidateStr)) {
        candidate += BigInt.one;
        candidateStr = candidate.toString();
      }
      return (candidate, candidateStr);
    }

    String candidateStr = candidate.toString();
    while (target.containsKey(candidateStr)) {
      candidate += BigInt.one;
      candidateStr = candidate.toString();
    }
    return (candidate, candidateStr);
  }

  static void _recordOverflowGenerated(
    final Map<dynamic, dynamic> map,
    final BigInt index,
    final String keyStr,
  ) {
    if (index <= maxSafeArrayIndex) return;
    final Set<BigInt> indices = _overflowGeneratedIndices[map] ??= <BigInt>{};
    indices.add(index);
    if (_isPureIdentityMap(map)) {
      final Set<String> refs =
          _overflowGeneratedKeyRefs[map] ??= Set<String>.identity();
      refs.add(keyStr);
    }
  }

  static void _copyMapMetadata(
    final Map<dynamic, dynamic> src,
    final Map<dynamic, dynamic> dst,
  ) {
    if (isOverflow(src)) {
      final BigInt maxIndex = _getOverflowIndex(src);
      final Set<BigInt>? srcGen = _overflowGeneratedIndices[src];
      Set<BigInt>? dstGen;
      Set<String>? dstRefs;
      if (srcGen != null && srcGen.isNotEmpty) {
        final int maxDigits = maxIndex.toString().length;
        final bool srcWasPure = _isPureIdentityMap(src);
        final bool dstIsPure = _isPureIdentityMap(dst);
        final Set<String>? srcRefs =
            srcWasPure ? _overflowGeneratedKeyRefs[src] : null;
        for (final dynamic k in src.keys) {
          if (k is! String) continue;
          if (srcWasPure && (srcRefs == null || !srcRefs.contains(k))) {
            continue;
          }
          final BigInt? idx = _parseBoundedGeneratedIndex(k, maxDigits);
          if (idx != null && srcGen.contains(idx)) {
            (dstGen ??= <BigInt>{}).add(idx);
            if (dstIsPure) {
              (dstRefs ??= Set<String>.identity()).add(k);
            }
          }
        }
      }
      markOverflowBigInt(
        dst,
        maxIndex,
        generatedIndices: dstGen,
        generatedKeyRefs: dstRefs,
      );
      if (_isNamedOverflow(src)) _markNamedOverflow(dst);
    }
    if (isConflict(src)) {
      markConflict(dst, _getConflictIndex(src));
    }
  }

  /// Copies the entries of the top-level structured input map in iteration order
  /// without aliasing [input] into [memo] or [copiedContainers] and without
  /// collapsing distinct keys from identity or custom-equality top-level maps.
  @internal
  static List<MapEntry<String, dynamic>> copyTopLevelInputEntries(
    final Map<String, dynamic> input,
    final Map<Object, Object> memo,
    final Set<Object> copiedContainers,
  ) =>
      <MapEntry<String, dynamic>>[
        for (final MapEntry<String, dynamic> entry in input.entries)
          MapEntry<String, dynamic>(
            entry.key,
            copyInputValue(entry.value, memo, copiedContainers),
          ),
      ];

  static dynamic _resolveReplacement(
    final dynamic value,
    final Map<Object, Object>? replacements,
  ) {
    if (replacements == null || replacements.isEmpty || value is! Object) {
      return value;
    }
    Object cur = value;
    Object? next = replacements[cur];
    if (next == null) return cur;
    while (next != null) {
      cur = next;
      next = replacements[cur];
    }
    replacements[value] = cur;
    return cur;
  }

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
  ]) {
    if (value is! Map && value is! List) {
      return value;
    }

    final Object obj = value as Object;
    final Object? existing = memo[obj];
    if (existing != null) {
      return existing;
    }

    final Object rootCopy = _allocateShallowCopy(obj);
    if (rootCopy is List) _copiedInputList[rootCopy] = true;
    memo[obj] = rootCopy;
    copiedContainers?.add(rootCopy);

    final List<(Object, Object)> worklist = <(Object, Object)>[(obj, rootCopy)];
    int cursor = 0;

    while (cursor < worklist.length) {
      final (Object src, Object dst) = worklist[cursor++];
      if (src is Map && dst is Map) {
        for (final MapEntry<dynamic, dynamic> entry in src.entries) {
          dst[entry.key] = _enqueueCopy(
            entry.value,
            memo,
            worklist,
            copiedContainers,
          );
        }
        _copyMapMetadata(src, dst);
      } else if (src is List && dst is List) {
        for (int i = 0; i < src.length; i++) {
          dst.add(_enqueueCopy(src[i], memo, worklist, copiedContainers));
        }
        if (isConflict(src)) {
          markConflict(dst, _getConflictIndex(src));
        }
      }
    }

    return rootCopy;
  }

  static dynamic _enqueueCopy(
    final dynamic rawVal,
    final Map<Object, Object> memo,
    final List<(Object, Object)> worklist, [
    final Set<Object>? copiedContainers,
  ]) {
    if (rawVal is! Map && rawVal is! List) {
      return rawVal;
    }
    final Object childObj = rawVal as Object;
    final Object? existing = memo[childObj];
    if (existing != null) {
      return existing;
    }
    final Object childCopy = _allocateShallowCopy(childObj);
    if (childCopy is List) _copiedInputList[childCopy] = true;
    memo[childObj] = childCopy;
    copiedContainers?.add(childCopy);
    worklist.add((childObj, childCopy));
    return childCopy;
  }

  static Object _allocateShallowCopy(final Object obj) {
    if (obj is List) {
      return <dynamic>[];
    }
    final Map<dynamic, dynamic> map = obj as Map<dynamic, dynamic>;
    final _MapKeyMode mode = _mapKeyMode(map);
    return _createDestinationMap(
      mode,
      stringKeyed: map is Map<String, dynamic>,
    );
  }

  static int _countDefinedElements(final List<dynamic> list) {
    if (list is SparseList) return list.definedCount;
    assert(_countWork(list.length));
    int count = 0;
    for (int i = 0; i < list.length; i++) {
      if (list[i] is! Undefined) {
        count++;
      }
    }
    return count;
  }

  @internal
  static Map<String, dynamic> createDefinedIndexMap(final List<dynamic> list) =>
      _createDefinedIndexMap(list);

  static bool _hasUndefinedHoles(final List<dynamic> list) => list is SparseList
      ? list.definedCount < list.length
      : list.any((final el) => el is Undefined);

  static Map<String, dynamic> _createDefinedIndexMap(final List<dynamic> list) {
    final Map<String, dynamic> map = <String, dynamic>{};
    assert(_countWork(_definedCount(list)));
    for (final int i in _definedIndices(list)) {
      final dynamic value = list[i];
      if (value is! Undefined) {
        map[i.toString()] = value;
      }
    }
    return map;
  }

  /// The indices of [list] that may hold a value: all of them, or only the
  /// defined ones of a [SparseList].
  static Iterable<int> _definedIndices(final List<dynamic> list) =>
      list is SparseList
          ? list.definedIndices
          : Iterable<int>.generate(list.length);

  /// How many indices [_definedIndices] yields.
  static int _definedCount(final List<dynamic> list) =>
      list is SparseList ? list.definedCount : list.length;

  /// Elements visited or copied while merging and compacting. It counts only
  /// when assertions are on, so that a test can check how decoding scales
  /// without timing it.
  @visibleForTesting
  static int debugDecodeWork = 0;

  static bool _countWork(final int elements) {
    debugDecodeWork += elements;
    return true;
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

  @internal
  static Never throwListLimitExceeded(final int listLimit) => throw RangeError(
        listLimit < 0
            ? 'List parsing is disabled (listLimit < 0).'
            : 'List limit exceeded. Only $listLimit '
                'element${listLimit == 1 ? '' : 's'} allowed in a list.',
      );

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

  static BigInt? _parseLiveGeneratedIndex(
    final Map<dynamic, dynamic> map,
    final dynamic key,
  ) {
    if (key is! String) return null;
    final Set<BigInt>? gens = _overflowGeneratedIndices[map];
    if (gens == null || gens.isEmpty) return null;
    if (_isPureIdentityMap(map)) {
      final Set<String>? refs = _overflowGeneratedKeyRefs[map];
      if (refs == null || !refs.contains(key)) return null;
    }
    final int maxDigits = _getOverflowIndex(map).toString().length;
    final BigInt? idx = _parseBoundedGeneratedIndex(key, maxDigits);
    return (idx != null && gens.contains(idx)) ? idx : null;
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
      dynamic item = frame.copySourceElements
          ? copyInputValue(rawItem, copyMemo!, copiedContainers)
          : rawItem;
      // Direct `Utils.merge` callers (`copiedContainers == null`) do not run
      // `Utils.compact` afterwards, so compact Set entries eagerly there; during
      // `QS.decode` (`copiedContainers != null`), keep owned members live until
      // the shared final `Utils.compact` pass.
      final bool intoSet = frame.targetIsSet;
      if (intoSet && copiedContainers == null) {
        item = _compactForSet(item, copiedContainers);
      }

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
                liveTarget[idx] = intoSet && copiedContainers == null
                    ? _compactForSet(value, copiedContainers)
                    : value;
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
  }) {
    final StringBuffer buffer = StringBuffer();

    for (int i = 0; i < str.length; ++i) {
      final int c = str.codeUnitAt(i);

      // These 69 characters are safe for escaping.
      // ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789@*_+-./
      if ((c >= 0x30 && c <= 0x39) || // 0-9
          (c >= 0x41 && c <= 0x5A) || // A-Z
          (c >= 0x61 && c <= 0x7A) || // a-z
          c == 0x40 || // @
          c == 0x2A || // *
          c == 0x5F || // _
          c == 0x2D || // -
          c == 0x2B || // +
          c == 0x2E || // .
          c == 0x2F || // /
          (format == Format.rfc1738 && (c == 0x28 || c == 0x29))) {
        buffer.writeCharCode(c);
        continue;
      }

      if (c < 256) {
        buffer.write(hexTable[c]);
        continue;
      }

      buffer.writeAll(
        [
          '%u',
          c.toRadixString(16).padLeft(4, '0').toUpperCase(),
        ],
      );
    }

    return buffer.toString();
  }

  /// Dart representation of JavaScript’s deprecated `unescape` function.
  ///
  /// See MDN: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/unescape
  ///
  /// Used only for latin1 compatibility in [decode]. Prefer
  /// `Uri.decodeComponent` for UTF‑8.
  @internal
  @visibleForTesting
  @Deprecated('Use Uri.decodeComponent instead')
  static String unescape(final String str) {
    if (!str.contains('%')) return str;
    final StringBuffer buffer = StringBuffer();
    int i = 0;

    while (i < str.length) {
      final int c = str.codeUnitAt(i);

      if (c == 0x25) {
        // '%'
        // Ensure there's at least one character after '%'
        if (i + 1 < str.length) {
          if (str[i + 1] == 'u') {
            // Check that there are at least 6 characters for "%uXXXX"
            if (i + 6 <= str.length) {
              try {
                final int charCode =
                    int.parse(str.substring(i + 2, i + 6), radix: 16);
                buffer.writeCharCode(charCode);
                i += 6;
                continue;
              } on FormatException {
                // Not a valid %u escape: treat '%' as literal.
                buffer.writeCharCode(0x25);
                i++;
                continue;
              }
            } else {
              // Not enough characters for a valid %u escape: treat '%' as literal.
              buffer.writeCharCode(0x25);
              i++;
              continue;
            }
          } else {
            // For %XX escape: check that there are at least 3 characters.
            if (i + 3 <= str.length) {
              try {
                final int charCode =
                    int.parse(str.substring(i + 1, i + 3), radix: 16);
                buffer.writeCharCode(charCode);
                i += 3;
                continue;
              } on FormatException {
                // Parsing failed: treat '%' as literal.
                buffer.writeCharCode(0x25);
                i++;
                continue;
              }
            } else {
              // Not enough characters for a valid %XX escape: treat '%' as literal.
              buffer.writeCharCode(0x25);
              i++;
              continue;
            }
          }
        } else {
          // '%' is the last character; treat it as literal.
          buffer.writeCharCode(0x25);
          i++;
          continue;
        }
      }

      buffer.writeCharCode(c);
      i++;
    }

    return buffer.toString();
  }

  /// Formats a [double] like JavaScript `String(x)`.
  ///
  /// `double.toString` already writes the shortest round-trip digits with
  /// JavaScript's notation rules (plain when `1e-6 <= |x| < 1e21`, otherwise
  /// `1e+21` / `1e-7`), but on the VM it adds `.0` to whole numbers and keeps
  /// the sign of `-0.0`. JavaScript writes `2` and `0`.
  static String formatDouble(final double value) {
    if (value == 0) return '0';
    final String text = value.toString();
    return text.endsWith('.0') ? text.substring(0, text.length - 2) : text;
  }

  /// Stringifies a scalar or key like JavaScript `String(x)`: doubles via
  /// [formatDouble], anything else via `toString()`.
  static String toJsString(final Object? value) =>
      value is double ? formatDouble(value) : value.toString();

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
  }) {
    if (charset != utf8 && charset != latin1) {
      throw ArgumentError.value(
        charset,
        'charset',
        'Invalid charset; only utf8 and latin1 are supported',
      );
    }

    // These values cannot be encoded.
    if (value is Iterable ||
        value is Map ||
        value is Symbol ||
        value is Record ||
        value is Future ||
        value is Undefined) {
      return '';
    }

    final String? str = value is ByteBuffer
        ? (charset == utf8
            // Match Node Buffer.toString('utf8'): replace malformed sequences.
            // Strict decoding would throw and break Node qs parity for raw byte buffers.
            ? utf8.decode(value.asUint8List(), allowMalformed: true)
            : latin1.decode(value.asUint8List()))
        : value == null
            ? null
            : toJsString(value);

    if (str?.isEmpty ?? true) {
      return '';
    }

    if (charset == latin1) return _encodeLatin1(str!);

    final StringBuffer buffer = StringBuffer();
    final String s = str!;
    final int len = s.length;
    if (len <= _segmentLimit) {
      _writeEncodedSegment(s, buffer, format);
    } else {
      int j = 0;
      while (j < len) {
        int end = j + _segmentLimit;
        if (end > len) end = len;
        // Avoid splitting a UTF-16 surrogate pair across segment boundary.
        if (end < len) {
          final int last = s.codeUnitAt(end - 1);
          if (last >= 0xD800 && last <= 0xDBFF) {
            // Keep the high surrogate with its low surrogate in the next segment.
            end--;
          }
        }
        _writeEncodedSegment(s.substring(j, end), buffer, format);
        // Advance to the adjusted end.
        j = end;
      }
    }

    return buffer.toString();
  }

  /// Percent-encodes [s] for ISO-8859-1, as Node qs does: `A-Za-z0-9@*_-./`
  /// stay as they are, other Latin-1 characters become `%XX`, and everything
  /// beyond Latin-1 becomes a numeric entity (`&#NNNN;`, itself percent-encoded
  /// as `%26%23NNNN%3B`).
  ///
  /// Browsers write one entity per code point, so a surrogate pair is one
  /// entity and a lone surrogate (not a character) is `U+FFFD`. `+` is
  /// `%2B` (it would otherwise decode back to a space), and `(` / `)` are
  /// percent-encoded in every format, matching Node `qs` `6.17.2`.
  static String _encodeLatin1(final String s) {
    final StringBuffer buffer = StringBuffer();
    final int len = s.length;
    for (int i = 0; i < len; ++i) {
      int c = s.codeUnitAt(i);
      if ((c >= 0x30 && c <= 0x39) || // 0-9
          (c >= 0x41 && c <= 0x5A) || // A-Z
          (c >= 0x61 && c <= 0x7A) || // a-z
          c == 0x40 || // @
          c == 0x2A || // *
          c == 0x5F || // _
          c == 0x2D || // -
          c == 0x2E || // .
          c == 0x2F) {
        // /
        buffer.writeCharCode(c);
      } else if (c < 256) {
        buffer.write(hexTable[c]);
      } else {
        if (c >= 0xD800 && c <= 0xDBFF && i + 1 < len) {
          final int low = s.codeUnitAt(i + 1);
          if (low >= 0xDC00 && low <= 0xDFFF) {
            c = 0x10000 + (((c & 0x3FF) << 10) | (low & 0x3FF));
            i++;
          }
        }
        if (c >= 0xD800 && c <= 0xDFFF) c = 0xFFFD; // lone surrogate
        buffer
          ..write('%26%23')
          ..write(c)
          ..write('%3B');
      }
    }
    return buffer.toString();
  }

  static void _writeEncodedSegment(
    final String segment,
    final StringBuffer buffer,
    final Format? format,
  ) {
    for (int i = 0; i < segment.length; ++i) {
      int c = segment.codeUnitAt(i);

      switch (c) {
        case 0x2D: // -
        case 0x2E: // .
        case 0x5F: // _
        case 0x7E when format != Format.whatwg: // ~
        case int v when v >= 0x30 && v <= 0x39: // 0-9
        case int v when v >= 0x41 && v <= 0x5A: // A-Z
        case int v when v >= 0x61 && v <= 0x7A: // a-z
        case int v
            when format == Format.rfc1738 && (v == 0x28 || v == 0x29): // ( )
        case 0x2A when format == Format.whatwg: // *
          buffer.writeCharCode(c);
          continue;
        case int v when v < 0x80: // ASCII
          buffer.write(hexTable[v]);
          continue;
        case int v when v < 0x800: // 2 bytes
          buffer.writeAll([
            hexTable[0xC0 | (v >> 6)],
            hexTable[0x80 | (v & 0x3F)],
          ]);
          continue;
        case int v
            when v < 0xD800 || v >= 0xE000: // 3 bytes (BMP, non-surrogates)
          buffer.writeAll([
            hexTable[0xE0 | (v >> 12)],
            hexTable[0x80 | ((v >> 6) & 0x3F)],
            hexTable[0x80 | (v & 0x3F)],
          ]);
          continue;

        case int v when v >= 0xD800 && v <= 0xDBFF: // high surrogate
          if (i + 1 < segment.length) {
            final int w = segment.codeUnitAt(i + 1);
            if (w >= 0xDC00 && w <= 0xDFFF) {
              final int code = 0x10000 + (((v & 0x3FF) << 10) | (w & 0x3FF));
              buffer.writeAll([
                hexTable[0xF0 | (code >> 18)],
                hexTable[0x80 | ((code >> 12) & 0x3F)],
                hexTable[0x80 | ((code >> 6) & 0x3F)],
                hexTable[0x80 | (code & 0x3F)],
              ]);
              i++; // consume low surrogate
              continue;
            }
          }
          // Lone high surrogate: emit U+FFFD replacement bytes (matching URLSearchParams / TextEncoder).
          buffer.write('%EF%BF%BD');
          continue;

        case int v when v >= 0xDC00 && v <= 0xDFFF: // lone low surrogate
          buffer.write('%EF%BF%BD');
          continue;

        default:
          // Fallback: encode as 3 bytes of the code unit (should not be hit)
          buffer.writeAll([
            hexTable[0xE0 | (c >> 12)],
            hexTable[0x80 | ((c >> 6) & 0x3F)],
            hexTable[0x80 | (c & 0x3F)],
          ]);
          continue;
      }
    }
  }

  /// Fast latin1 percent-decoder
  static String _decodeLatin1Percent(final String s) {
    final StringBuffer sb = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      final int ch = s.codeUnitAt(i);
      if (ch == 0x25 /* % */ && i + 2 < s.length) {
        final int h1 = _hexVal(s.codeUnitAt(i + 1));
        final int h2 = _hexVal(s.codeUnitAt(i + 2));
        if (h1 >= 0 && h2 >= 0) {
          sb.writeCharCode((h1 << 4) | h2);
          i += 2;
          continue;
        }
      }
      sb.writeCharCode(ch);
    }
    return sb.toString();
  }

  /// Returns the numeric value of a hex digit character code, or -1 if invalid.
  static int _hexVal(final int cu) {
    if (cu >= 0x30 && cu <= 0x39) return cu - 0x30; // '0'..'9'
    if (cu >= 0x41 && cu <= 0x46) return cu - 0x41 + 10; // 'A'..'F'
    if (cu >= 0x61 && cu <= 0x66) return cu - 0x61 + 10; // 'a'..'f'
    return -1;
  }

  /// Decodes a percent-encoded token back to a scalar string.
  ///
  /// - Treats `'+'` as space before decoding (URL form semantics).
  /// - UTF‑8 path uses `Uri.decodeComponent`; on parse errors the original
  ///   string (with `'+'` → space) is returned.
  /// - latin1 path replaces `%XX` sequences via [unescape]; failures fall back
  ///   to returning the input unchanged (after `'+'` handling).
  ///
  /// Returns `null` if `str` is `null`.
  static String? decode(final String? str, {final Encoding? charset = utf8}) {
    if (str == null) return null;

    final bool hasPlus = str.contains('+');
    final bool hasPercent = str.contains('%');
    if (!hasPlus && !hasPercent) return str;

    final String strWithoutPlus = hasPlus ? str.replaceAll('+', ' ') : str;
    if (charset == latin1) {
      if (!hasPercent) return strWithoutPlus;
      try {
        return _decodeLatin1Percent(strWithoutPlus);
      } catch (_) {
        return strWithoutPlus;
      }
    }

    if (!hasPercent) return strWithoutPlus;

    try {
      return Uri.decodeComponent(strWithoutPlus);
    } catch (_) {
      return strWithoutPlus;
    }
  }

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

  /// A shallow copy of [map] with its key equality and overflow metadata.
  @internal
  static Map<dynamic, dynamic> copyMap(final Map<dynamic, dynamic> map) {
    final Map<dynamic, dynamic> copy =
        _allocateShallowCopy(map) as Map<dynamic, dynamic>;
    assert(_countWork(map.length));
    for (final MapEntry<dynamic, dynamic> entry in map.entries) {
      copy[entry.key] = entry.value;
    }
    _copyMapMetadata(map, copy);
    return copy;
  }

  /// The plain list a [SparseList] stands for, without its holes.
  static List<dynamic> _denseList(final SparseList list) {
    final List<dynamic> dense = list.definedValues();
    if (isConflict(list)) markConflict(dense, _getConflictIndex(list));
    return dense;
  }

  /// Removes [Undefined] markers and materializes [SparseList] holders inside
  /// [value] before storing it in a `Set` (which [compact] does not traverse).
  ///
  /// Any unowned container that requires cleanup is copied so caller-owned or
  /// unmodifiable containers are never mutated.
  static dynamic _compactForSet(
    final dynamic value,
    final Set<Object>? copiedContainers,
  ) {
    final Map<Object, Object> replaced = Map<Object, Object>.identity();

    bool needsListCleanup(final List<dynamic> list) {
      if (list is SparseList) return true;
      for (int i = 0; i < list.length; i++) {
        final dynamic el = list[i];
        if (el is Undefined || el is SparseList) return true;
      }
      return false;
    }

    bool needsMapCleanup(final Map<dynamic, dynamic> map) {
      for (final dynamic v in map.values) {
        if (v is Undefined || v is SparseList) return true;
      }
      return false;
    }

    dynamic prepareNode(final dynamic v) {
      if (v is SparseList) {
        return replaced[v] ??= _denseList(v);
      }
      if (v is List) {
        final Object? existing = replaced[v];
        if (existing != null) return existing;
        final bool owned =
            copiedContainers != null && copiedContainers.contains(v);
        if (!owned && needsListCleanup(v)) {
          final List<dynamic> copy = <dynamic>[
            for (int i = 0; i < v.length; i++)
              if (v[i] is! Undefined) v[i],
          ];
          if (isConflict(v)) markConflict(copy, _getConflictIndex(v));
          copiedContainers?.add(copy);
          replaced[v] = copy;
          return copy;
        }
        return v;
      }
      if (v is Map) {
        final Object? existing = replaced[v];
        if (existing != null) return existing;
        final bool owned =
            copiedContainers != null && copiedContainers.contains(v);
        if (!owned && needsMapCleanup(v)) {
          final Map<dynamic, dynamic> copy = copyMap(v);
          copiedContainers?.add(copy);
          replaced[v] = copy;
          return copy;
        }
        return v;
      }
      return v;
    }

    final dynamic root = prepareNode(value);
    final Set<Object> visited = Set<Object>.identity();
    final List<Object?> stack = <Object?>[root];
    while (stack.isNotEmpty) {
      final Object? node = stack.removeLast();
      if (node is! Map && node is! List) continue;
      if (!visited.add(node!)) continue;
      if (node is Map) {
        final bool owned =
            copiedContainers == null || copiedContainers.contains(node);
        for (final dynamic key in List<dynamic>.of(node.keys)) {
          final dynamic child = node[key];
          if (child is Undefined) {
            if (owned) node.remove(key);
            continue;
          }
          final dynamic prepared = prepareNode(child);
          if (!identical(child, prepared) && owned) {
            node[key] = prepared;
          }
          stack.add(prepared);
        }
      } else if (node is List) {
        final bool owned =
            copiedContainers == null || copiedContainers.contains(node);
        int write = 0;
        for (int i = 0; i < node.length; i++) {
          final dynamic element = node[i];
          if (element is Undefined) {
            continue;
          }
          final dynamic prepared = prepareNode(element);
          if (owned && (write != i || !identical(prepared, element))) {
            node[write] = prepared;
          }
          write++;
          stack.add(prepared);
        }
        if (owned && write < node.length) {
          node.removeRange(write, node.length);
        }
      }
    }
    return root;
  }

  static void _invalidateCompactedGeneratedKey(
    final Map<dynamic, dynamic> map,
    final String key,
    final Set<BigInt> genIndices,
    final bool isPureIdentity,
    final Set<String>? genKeyRefs,
    final int maxDigits,
  ) {
    if (isPureIdentity) {
      if (genKeyRefs != null && genKeyRefs.remove(key)) {
        final BigInt? idx = _parseBoundedGeneratedIndex(key, maxDigits);
        if (idx != null) {
          bool stillHasRef = false;
          for (final String ref in genKeyRefs) {
            if (_parseBoundedGeneratedIndex(ref, maxDigits) == idx) {
              stillHasRef = true;
              break;
            }
          }
          if (!stillHasRef) {
            genIndices.remove(idx);
          }
        }
        if (genKeyRefs.isEmpty) {
          _overflowGeneratedKeyRefs[map] = null;
        }
      }
    } else {
      final BigInt? idx = _parseBoundedGeneratedIndex(key, maxDigits);
      if (idx != null) {
        genIndices.remove(idx);
      }
    }
    if (genIndices.isEmpty) {
      _overflowGeneratedIndices[map] = null;
    }
  }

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
  ]) {
    final bool hasReplacements =
        widenedReplacements != null && widenedReplacements.isNotEmpty;
    final List<Object> stack = [root];

    // Identity-based visited set: ensures each concrete object is processed once
    final HashSet visited = HashSet.identity()..add(root);
    // Lazily allocated when a borrowed (unowned) container is encountered.
    Map<Object, Object>? cowCopies;
    Set<Object>? cleanBorrowed;
    // A list held in two places must stay one list once it is expanded;
    // input-copied lists update their original backing `List` in place.
    final Map<SparseList, List<dynamic>> expanded =
        Map<SparseList, List<dynamic>>.identity();
    List<dynamic> dense(final SparseList list) => expanded[list] ??= () {
          final List<dynamic>? origin = list.origin;
          if (origin != null) {
            final List<dynamic> values = list.definedValues();
            origin
              ..clear()
              ..addAll(values);
            if (isConflict(list)) markConflict(origin, _getConflictIndex(list));
            return origin;
          }
          final List<dynamic> created = _denseList(list);
          copiedContainers?.add(created);
          return created;
        }();

    // Iteratively compacts a borrowed (unowned) Map/List subgraph using
    // copy-on-write: clean borrowed nodes keep their exact identity, while any
    // borrowed node on a path (including cycles and read-only parents) to an
    // Undefined hole, SparseList, or replacement is copied into a fresh owned
    // container with aliases, cycles, key-equality mode, and metadata intact.
    Object compactBorrowed(final Object entry) {
      final Set<Object> ownedSet = copiedContainers!;
      final Map<Object, Object> copies =
          cowCopies ??= Map<Object, Object>.identity();
      final Set<Object> clean = cleanBorrowed ??= Set<Object>.identity();

      final Object? existingCopy = copies[entry];
      if (existingCopy != null) return existingCopy;
      if (clean.contains(entry)) return entry;

      final List<Object> discovered = <Object>[];
      final Set<Object> seenLocal = Set<Object>.identity()..add(entry);
      final Map<Object, List<Object>> borrowedParents =
          Map<Object, List<Object>>.identity();
      final Set<Object> dirty = Set<Object>.identity();
      final List<Object> dirtyQueue = <Object>[];
      final List<Object> ownedDescendants = <Object>[];
      final List<Object> bfs = <Object>[entry];

      void markDirty(final Object node) {
        if (dirty.add(node)) {
          dirtyQueue.add(node);
        }
      }

      void inspectChild(final Object parent, final dynamic rawChild) {
        dynamic v = rawChild;
        if (hasReplacements) {
          v = _resolveReplacement(v, widenedReplacements);
        }
        if (v is SparseList) {
          v = dense(v);
        }
        if (v is Undefined || !identical(v, rawChild)) {
          markDirty(parent);
        }
        if (v is Undefined) return;
        if (v is Map || v is List) {
          final Object childObj = v as Object;
          if (ownedSet.contains(childObj)) {
            ownedDescendants.add(childObj);
          } else if (copies.containsKey(childObj)) {
            markDirty(parent);
          } else if (!clean.contains(childObj)) {
            (borrowedParents[childObj] ??= <Object>[]).add(parent);
            if (seenLocal.add(childObj)) {
              bfs.add(childObj);
            }
          }
        } else if (v is Set && ownedSet.contains(v)) {
          ownedDescendants.add(v);
        }
      }

      while (bfs.isNotEmpty) {
        final Object cur = bfs.removeLast();
        discovered.add(cur);
        if (cur is Map) {
          assert(_countWork(cur.length));
          for (final dynamic value in cur.values) {
            inspectChild(cur, value);
          }
        } else if (cur is List) {
          assert(_countWork(cur.length));
          for (int i = 0; i < cur.length; i++) {
            inspectChild(cur, cur[i]);
          }
        }
      }

      while (dirtyQueue.isNotEmpty) {
        final Object d = dirtyQueue.removeLast();
        final List<Object>? parents = borrowedParents[d];
        if (parents == null) continue;
        for (final Object parent in parents) {
          if (dirty.add(parent)) {
            dirtyQueue.add(parent);
          }
        }
      }

      for (final Object u in dirty) {
        final Object copy = _allocateShallowCopy(u);
        copies[u] = copy;
        ownedSet.add(copy);
        visited.add(copy);
      }

      for (final Object u in dirty) {
        final Object dst = copies[u]!;
        if (u is Map && dst is Map) {
          assert(_countWork(u.length));
          _copyMapMetadata(u, dst);
          final Set<BigInt>? genIndices = _overflowGeneratedIndices[dst];
          final bool trackGenerated =
              genIndices != null && genIndices.isNotEmpty;
          final bool isPureIdentity = trackGenerated && _isPureIdentityMap(dst);
          final Set<String>? genKeyRefs =
              isPureIdentity ? _overflowGeneratedKeyRefs[dst] : null;
          final int maxDigits =
              trackGenerated ? _getOverflowIndex(dst).toString().length : 0;

          for (final MapEntry<dynamic, dynamic> e in u.entries) {
            dynamic value = e.value;
            if (hasReplacements) {
              value = _resolveReplacement(value, widenedReplacements);
            }
            if (value is SparseList) {
              value = dense(value);
            }
            if (value is Undefined) {
              if (trackGenerated && e.key is String) {
                _invalidateCompactedGeneratedKey(
                  dst,
                  e.key as String,
                  genIndices,
                  isPureIdentity,
                  genKeyRefs,
                  maxDigits,
                );
              }
              continue;
            }
            if (value is Object) {
              final Object? cow = copies[value];
              if (cow != null) value = cow;
            }
            dst[e.key] = value;
          }
        } else if (u is List && dst is List) {
          assert(_countWork(u.length));
          for (int i = 0; i < u.length; i++) {
            dynamic value = u[i];
            if (hasReplacements) {
              value = _resolveReplacement(value, widenedReplacements);
            }
            if (value is SparseList) {
              value = dense(value);
            }
            if (value is Undefined) continue;
            if (value is Object) {
              final Object? cow = copies[value];
              if (cow != null) value = cow;
            }
            dst.add(value);
          }
          if (isConflict(u)) {
            markConflict(dst, _getConflictIndex(u));
          }
        }
      }

      for (final Object u in discovered) {
        if (!dirty.contains(u)) {
          clean.add(u);
        }
      }
      for (final Object ownedChild in ownedDescendants) {
        if (visited.add(ownedChild)) {
          stack.add(ownedChild);
        }
      }

      return copies[entry] ?? entry;
    }

    if (hasReplacements) {
      for (final Object replacement in widenedReplacements.values) {
        if (replacement is SparseList) {
          final List<dynamic> materialized = dense(replacement);
          if (visited.add(materialized)) {
            stack.add(materialized);
          }
        }
      }
    }

    while (stack.isNotEmpty) {
      final Object node = stack.removeLast();

      if (node is Map) {
        assert(_countWork(node.length));
        final Set<BigInt>? genIndices = _overflowGeneratedIndices[node];
        final bool trackGenerated = genIndices != null && genIndices.isNotEmpty;
        final bool isPureIdentity = trackGenerated && _isPureIdentityMap(node);
        final Set<String>? genKeyRefs =
            isPureIdentity ? _overflowGeneratedKeyRefs[node] : null;
        final int maxDigits =
            trackGenerated ? _getOverflowIndex(node).toString().length : 0;

        for (final dynamic key in List<dynamic>.of(node.keys)) {
          dynamic value = node[key];
          if (hasReplacements) {
            final dynamic resolved =
                _resolveReplacement(value, widenedReplacements);
            if (!identical(resolved, value)) {
              node[key] = resolved;
              value = resolved;
            }
          }
          if (value is SparseList) {
            value = dense(value);
            node[key] = value;
          }
          if (copiedContainers != null &&
              (value is Map || value is List) &&
              !copiedContainers.contains(value)) {
            final Object compacted = compactBorrowed(value as Object);
            if (!identical(compacted, value)) {
              node[key] = compacted;
            }
            continue;
          }
          switch (value) {
            case Undefined():
              node.remove(key);
              if (trackGenerated && key is String) {
                _invalidateCompactedGeneratedKey(
                  node,
                  key,
                  genIndices,
                  isPureIdentity,
                  genKeyRefs,
                  maxDigits,
                );
              }
            case Map() || List() when visited.add(value):
              stack.add(value);
            case Set()
                when copiedContainers != null &&
                    copiedContainers.contains(value) &&
                    visited.add(value):
              stack.add(value);
            default:
              break;
          }
        }
      } else if (node is List) {
        // Close the gaps in one pass: `removeAt` per hole would be quadratic.
        assert(_countWork(node.length));
        int write = 0;
        for (int i = 0; i < node.length; i++) {
          final dynamic element = node[i];
          dynamic v = element;
          if (hasReplacements) {
            v = _resolveReplacement(v, widenedReplacements);
          }
          if (v is SparseList) {
            v = dense(v);
          }
          if (v is Undefined) {
            continue;
          }
          if (copiedContainers != null &&
              (v is Map || v is List) &&
              !copiedContainers.contains(v)) {
            v = compactBorrowed(v as Object);
          } else {
            switch (v) {
              case Map() || List() when visited.add(v):
                stack.add(v);
              case Set()
                  when copiedContainers != null &&
                      copiedContainers.contains(v) &&
                      visited.add(v):
                stack.add(v);
              default:
                break;
            }
          }
          if (write != i || !identical(v, element)) node[write] = v;
          write++;
        }
        if (write < node.length) node.removeRange(write, node.length);
      } else if (node is Set) {
        // Only merged sets owned by this decode reach here; caller-owned sets
        // and borrowed member graphs are never mutated in place.
        bool changed = false;
        final List<dynamic> rebuilt = <dynamic>[];
        for (final dynamic element in node) {
          dynamic v = element;
          if (hasReplacements) {
            v = _resolveReplacement(v, widenedReplacements);
          }
          if (v is SparseList) {
            v = dense(v);
          }
          if (v is Undefined) {
            changed = true;
            continue;
          }
          if (copiedContainers != null &&
              (v is Map || v is List) &&
              !copiedContainers.contains(v)) {
            v = compactBorrowed(v as Object);
          }
          if (!identical(v, element)) {
            changed = true;
          }
          rebuilt.add(v);
          switch (v) {
            case Map() || List()
                when (copiedContainers == null ||
                        copiedContainers.contains(v)) &&
                    visited.add(v):
              stack.add(v);
            case Set()
                when copiedContainers != null &&
                    copiedContainers.contains(v) &&
                    visited.add(v):
              stack.add(v);
            default:
              break;
          }
        }
        if (changed) {
          node
            ..clear()
            ..addAll(rebuilt);
        }
      }
    }

    return root;
  }

  /// Appends the elements of the overflow map [source] to the overflow map
  /// [target], [offset] indices further along, and returns [target].
  ///
  /// An element keeps its place relative to the others (a gap stays a gap).
  /// A key that is not an index takes the next free index instead.
  static Map<dynamic, dynamic> _appendOverflow(
    final Map<dynamic, dynamic> target,
    final BigInt offset,
    final Map<dynamic, dynamic> source, {
    final int? listLimit,
    final bool throwOnLimitExceeded = false,
  }) {
    BigInt currentMax = _getOverflowIndex(target);
    final BigInt? limitBig = listLimit != null ? BigInt.from(listLimit) : null;
    final Set<String>? exactKeys =
        (_isPureIdentityMap(target) || target is SplayTreeMap)
            ? _collectExactStringKeys(target)
            : null;
    for (final MapEntry<dynamic, dynamic> entry in source.entries.toList()) {
      final dynamic key = entry.key;
      final BigInt? idx = key is String
          ? (parseCanonicalIndex(key) ?? _parseLiveGeneratedIndex(source, key))
          : null;
      // `_nextFreeIndex` returns the first free index after its second
      // argument, so ask for the one just below the wanted position.
      final (BigInt nextIdx, String nextKey) = _nextFreeIndex(
        target,
        idx == null ? currentMax : offset + idx - BigInt.one,
        cachedExactStringKeys: exactKeys,
      );
      if (throwOnLimitExceeded &&
          listLimit != null &&
          (listLimit < 0 || nextIdx >= limitBig!)) {
        throwListLimitExceeded(listLimit);
      }
      target[nextKey] = entry.value;
      exactKeys?.add(nextKey);
      if (nextIdx > currentMax) currentMax = nextIdx;
      _recordOverflowGenerated(target, nextIdx, nextKey);
    }
    _setOverflowIndex(target, currentMax);
    return target;
  }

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
  }) {
    if (isOverflow(a)) {
      if (throwOnLimitExceeded && listLimit != null) {
        throwListLimitExceeded(listLimit);
      }
      final Map<dynamic, dynamic> overflowMap = a as Map<dynamic, dynamic>;
      if (isOverflow(b)) {
        return _appendOverflow(
          overflowMap,
          _getOverflowIndex(overflowMap) + BigInt.one,
          b as Map<dynamic, dynamic>,
        );
      }
      BigInt currentMax = _getOverflowIndex(overflowMap);
      final Set<String>? exactKeys =
          (_isPureIdentityMap(overflowMap) || overflowMap is SplayTreeMap)
              ? _collectExactStringKeys(overflowMap)
              : null;
      if (b is Iterable) {
        for (final dynamic item in b) {
          final (BigInt nextIdx, String nextKey) = _nextFreeIndex(
            overflowMap,
            currentMax,
            cachedExactStringKeys: exactKeys,
          );
          overflowMap[nextKey] = item;
          exactKeys?.add(nextKey);
          currentMax = nextIdx;
          _recordOverflowGenerated(overflowMap, nextIdx, nextKey);
        }
      } else {
        final (BigInt nextIdx, String nextKey) = _nextFreeIndex(
          overflowMap,
          currentMax,
          cachedExactStringKeys: exactKeys,
        );
        overflowMap[nextKey] = b;
        currentMax = nextIdx;
        _recordOverflowGenerated(overflowMap, nextIdx, nextKey);
      }
      _setOverflowIndex(overflowMap, currentMax);
      return overflowMap;
    }

    if (isOverflow(b)) {
      // `b` is an array past `listLimit`: spread it after `a`, one index per
      // element, the way an array is spread by concatenation.
      final List<dynamic> head = a is Iterable ? a.toList() : <dynamic>[a];
      if (throwOnLimitExceeded &&
          listLimit != null &&
          (listLimit < 0 || head.length > listLimit)) {
        throwListLimitExceeded(listLimit);
      }
      final Map<dynamic, dynamic> target = _createDefinedIndexMap(head);
      markOverflow(target, head.length - 1);
      return _appendOverflow(
        target,
        BigInt.from(head.length),
        b as Map<dynamic, dynamic>,
        listLimit: listLimit,
        throwOnLimitExceeded: throwOnLimitExceeded,
      );
    }

    final List<dynamic> result = <dynamic>[
      if (a is Iterable) ...a else a,
      if (b is Iterable) ...b else b,
    ];
    assert(_countWork(result.length));

    if (listLimit != null && result.length > listLimit) {
      if (throwOnLimitExceeded) {
        throwListLimitExceeded(listLimit);
      }
      final Map<String, dynamic> overflow = _createDefinedIndexMap(result);
      return markOverflow(overflow, result.length - 1);
    }

    return result;
  }

  /// Applies `fn` to a scalar or maps it over an iterable, returning the result.
  ///
  /// Handy when a caller may pass a single value or a collection.
  static dynamic apply<T>(dynamic val, final T Function(T) fn) =>
      val is Iterable ? val.map((item) => fn(item)).toList() : fn(val);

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
  ]) {
    if (val is String) {
      return skipNulls ? val.isNotEmpty : true;
    }

    if (val is num ||
        val is BigInt ||
        val is bool ||
        val is Enum ||
        val is DateTime ||
        val is Duration) {
      return true;
    }

    if (val is Uri) {
      return skipNulls ? val.toString().isNotEmpty : true;
    }

    if (val is Object) {
      if (val is Iterable ||
          val is Map ||
          val is Symbol ||
          val is Record ||
          val is Future ||
          val is Undefined) {
        return false;
      }
      return true;
    }

    return false;
  }

  /// Generic emptiness predicate for values handled by the encoder.
  ///
  /// Treats `null`, [Undefined], empty strings, empty iterables and empty maps
  /// as “empty”.
  static bool isEmpty(final dynamic val) =>
      val == null ||
      val is Undefined ||
      (val is String && val.isEmpty) ||
      (val is Iterable && val.isEmpty) ||
      (val is Map && val.isEmpty);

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
  static String interpretNumericEntities(final String s) {
    final int n = s.length;
    if (n < 4) return s;
    int i = s.indexOf('&#');
    if (i < 0) return s;

    final StringBuffer sb = StringBuffer();
    int copied = 0;
    while (i >= 0) {
      final (int code, int end) = _scanNumericEntity(s, i);
      if (end < 0) {
        // Not a well-formed entity: keep the literal '&' and look further.
        i = s.indexOf('&#', i + 1);
        continue;
      }
      sb.write(s.substring(copied, i));
      int next = end;
      if (code > 0x10FFFF) {
        sb.writeCharCode(0xFFFD);
      } else if (code >= 0xD800 && code <= 0xDFFF) {
        bool paired = false;
        if (code <= 0xDBFF) {
          final (int low, int lowEnd) = _scanNumericEntity(s, end);
          if (lowEnd >= 0 && low >= 0xDC00 && low <= 0xDFFF) {
            sb
              ..writeCharCode(code)
              ..writeCharCode(low);
            next = lowEnd;
            paired = true;
          }
        }
        if (!paired) sb.writeCharCode(0xFFFD);
      } else {
        // `StringBuffer.writeCharCode` writes a surrogate pair for `> 0xFFFF`.
        sb.writeCharCode(code);
      }
      copied = next;
      i = next < n ? s.indexOf('&#', next) : -1;
    }
    sb.write(s.substring(copied));
    return sb.toString();
  }

  /// Scans a decimal entity `&#digits;` starting at [start].
  ///
  /// Returns `(codePoint, endExclusive)`, with the value saturated at
  /// `0x110000` (anything above `U+10FFFF`), or `(0, -1)` when there is no
  /// well-formed entity at [start].
  static (int, int) _scanNumericEntity(final String s, final int start) {
    final int n = s.length;
    if (start + 3 >= n ||
        s.codeUnitAt(start) != 0x26 /* & */ ||
        s.codeUnitAt(start + 1) != 0x23 /* # */) {
      return (0, -1);
    }
    int j = start + 2;
    int code = 0;
    while (j < n) {
      final int cu = s.codeUnitAt(j);
      if (cu < 0x30 || cu > 0x39) break; // 0..9
      if (code <= 0x10FFFF) {
        code = code * 10 + (cu - 0x30);
        if (code > 0x10FFFF) code = 0x110000;
      }
      j++;
    }
    if (j == start + 2 || j >= n || s.codeUnitAt(j) != 0x3B /* ; */) {
      return (0, -1);
    }
    return (code, j + 1);
  }

  /// Create an index-keyed map from an iterable.
  static Map<String, dynamic> createIndexMap(final Iterable it) => it is List
      ? <String, dynamic>{
          for (int i = 0; i < it.length; i++) i.toString(): it[i],
        }
      : <String, dynamic>{
          for (final (int i, dynamic value) in it.indexed) i.toString(): value,
        };
}

enum _MapKeyMode {
  standard,
  hybrid,
  pureIdentity,
}
