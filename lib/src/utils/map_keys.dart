// Map key-equality mode classification, destination map allocation, and metadata propagation.
//
// Responsibilities:
// - Classifies maps as standard, hybrid, or pure-identity (`_MapKeyMode`,
//   Decision F03b) using verified runtime `Type` tables.
// - Allocates destination maps preserving key equality, tracks exact/unique
//   string keys, computes next free overflow indices, and propagates overflow
//   and conflict metadata between maps.
//
// Dependencies: `metadata.dart` (`Expando` tables & overflow/conflict helpers),
// `Utils.maxSafeArrayIndex`, and `_countWork`.

part of '../utils.dart';

enum _MapKeyMode {
  standard,
  hybrid,
  pureIdentity,
}

final Type _plainStringMapType = <String, dynamic>{}.runtimeType;

final Type _plainDynamicMapType = <dynamic, dynamic>{}.runtimeType;

Set<Type> _ordinaryMapTypesForKey<K>() => <Type>{
      <K, dynamic>{}.runtimeType,
      <K, Object?>{}.runtimeType,
      <K, Object>{}.runtimeType,
      <K, String>{}.runtimeType,
      <K, int>{}.runtimeType,
      <K, bool>{}.runtimeType,
      <K, bool?>{}.runtimeType,
      HashMap<K, dynamic>().runtimeType,
      HashMap<K, Object?>().runtimeType,
      HashMap<K, Object>().runtimeType,
      HashMap<K, String>().runtimeType,
      HashMap<K, int>().runtimeType,
      HashMap<K, bool>().runtimeType,
      HashMap<K, bool?>().runtimeType,
    };

/// Verified value-equality `LinkedHashMap` and `HashMap` runtime types
/// (VM & `dart2js`), kept strictly value-based even if an internal caller
/// supplies `generatedKeyRefs`.
final Set<Type> _ordinaryValueMapTypes = <Type>{
  ..._ordinaryMapTypesForKey<String>(),
  ..._ordinaryMapTypesForKey<dynamic>(),
  ..._ordinaryMapTypesForKey<Object>(),
  ..._ordinaryMapTypesForKey<Object?>(),
};

/// Verified `String`-keyed identity map runtime types (VM & `dart2js`).
final Set<Type> _stringIdentityMapTypes = _identityMapTypes<String>();

/// Verified broad-key identity map runtime types (VM & `dart2js`).
final Set<Type> _broadIdentityMapTypes = <Type>{
  ..._identityMapTypes<dynamic>(),
  ..._identityMapTypes<Object>(),
  ..._identityMapTypes<Object?>(),
};

Set<Type> _identityMapTypes<K>() => <Type>{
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

/// `true` on runtimes where distinct `String` objects with identical text can
/// exist (Dart VM); `false` on JavaScript (`dart2js`) where equal strings are
/// always identical.
final bool _hasDistinctEqualStrings =
    !identical('qs', String.fromCharCodes(const <int>[0x71, 0x73]));

/// Probes an unclassified map with a read-only `containsKey` check using
/// [candidateKey] (if `length > 1`) or, when [candidateKey] is omitted, the
/// first `String` key of `length > 1` in `map.keys` (single-char ASCII strings
/// are canonicalized on Dart VM).
///
/// Stickily caches both definitive outcomes in [_broadIdentityMaps]:
/// - `true` when proven to compare `String` keys by reference identity,
/// - `false` when proven to compare `String` keys by value (preventing
///   repeated prefix scans on subsequent writes).
/// Returns `null` (leaving [_broadIdentityMaps] unset) when no probeable key
/// exists yet, or on JavaScript where equal strings are always identical.
bool? _probeExternalStringIdentity(
  final Map<dynamic, dynamic> map, {
  final String? candidateKey,
}) {
  if (!_hasDistinctEqualStrings) return null;
  if (candidateKey != null) {
    if (candidateKey.length <= 1) return null;
    final String probe = String.fromCharCodes(candidateKey.codeUnits);
    if (!identical(probe, candidateKey)) {
      final bool isIdentity = !map.containsKey(probe);
      _broadIdentityMaps[map] = isIdentity;
      return isIdentity;
    }
    return null;
  }
  for (final dynamic k in map.keys) {
    if (k is String && k.length > 1) {
      final String probe = String.fromCharCodes(k.codeUnits);
      if (!identical(probe, k)) {
        final bool isIdentity = !map.containsKey(probe);
        _broadIdentityMaps[map] = isIdentity;
        return isIdentity;
      }
    }
  }
  return null;
}

/// Caches identity-map classification once on externally constructed maps when
/// they receive overflow or conflict metadata, keeping hot-path checks free of
/// `runtimeType` and `Set<Type>` lookups.
///
/// When [candidateKey] is provided (after inserting a newly generated or
/// conflict key), probes only that key without scanning existing entries.
void _cacheExternalIdentityMap(
  final Map<dynamic, dynamic> map, {
  final String? candidateKey,
}) {
  if (_pureIdentityMaps[map] == true ||
      _hybridIdentityMaps[map] == true ||
      _broadIdentityMaps[map] != null) {
    return;
  }
  final Type type = map.runtimeType;
  if (type == _plainStringMapType ||
      type == _plainDynamicMapType ||
      map is SplayTreeMap ||
      _ordinaryValueMapTypes.contains(type)) {
    return;
  }
  if (_stringIdentityMapTypes.contains(type)) {
    _pureIdentityMaps[map] = true;
  } else if (_broadIdentityMapTypes.contains(type)) {
    _broadIdentityMaps[map] = true;
  } else {
    _probeExternalStringIdentity(map, candidateKey: candidateKey);
  }
}

/// Returns `true` for internally allocated pure-identity maps and externally
/// created `String`-keyed identity maps cached at overflow/conflict mark time.
///
/// Broad-key identity maps (e.g. `Map<dynamic, dynamic>.identity()`) and
/// probed custom identity maps are tracked in [_broadIdentityMaps]; callers
/// needing reference-based generated-key provenance or exact-text key scans
/// should use [_usesGeneratedKeyRefs] and [_needsExactStringKeyScan].
bool _isPureIdentityMap(final Map<dynamic, dynamic> map) =>
    _pureIdentityMaps[map] == true;

/// Filters [generatedKeyRefs] according to [obj]'s sticky identity
/// classification ([_usesGeneratedKeyRefs]) at overflow marking time.
///
/// Ordinary value-equality maps, hybrid maps, `SplayTreeMap`, and unclassified
/// maps without a probeable `String` key (`length > 1`) drop attached refs at
/// marking time (matching Stage D checkpoint `B`); an initially unclassified
/// identity map still switches to exact reference tracking once it receives a
/// probeable generated key via [_recordOverflowGenerated]. External callers
/// pass through [Utils.markOverflowBigInt], which defensively copies incoming
/// sets into owned mutable containers; internal callers pass fresh owned sets
/// directly into [_markOverflowBigInt] with zero copy.
Set<String>? _normalizeGeneratedKeyRefs(
  final Map<dynamic, dynamic> obj,
  final Set<String>? generatedKeyRefs,
) {
  if (generatedKeyRefs == null || generatedKeyRefs.isEmpty) return null;
  return _usesGeneratedKeyRefs(obj) ? generatedKeyRefs : null;
}

/// Returns `true` if generated overflow provenance on [map] must be matched by
/// exact `String` key reference (`_overflowGeneratedKeyRefs[map]`).
///
/// Purely sticky classification: true iff [map] is tracked in
/// [_pureIdentityMaps] or [_broadIdentityMaps] (including external identity
/// maps proven by [_probeExternalStringIdentity]). Never depends on whether
/// `_overflowGeneratedKeyRefs[map]` is currently non-empty, so draining refs
/// during invalidation or compaction cannot flip an identity map back to value
/// mode.
bool _usesGeneratedKeyRefs(final Map<dynamic, dynamic> map) =>
    _pureIdentityMaps[map] == true || _broadIdentityMaps[map] == true;

/// Returns `true` if `containsKey(candidateStr)` on [map] cannot be trusted
/// for ASCII numeric string-value occupancy checks (identity maps compare
/// `String` keys by reference; `SplayTreeMap` may use a custom comparator).
bool _needsExactStringKeyScan(final Map<dynamic, dynamic> map) =>
    _pureIdentityMaps[map] == true ||
    _broadIdentityMaps[map] == true ||
    map is SplayTreeMap;

bool _isHybridIdentityMap(final Map<dynamic, dynamic> map) =>
    _hybridIdentityMaps[map] == true;

bool _hasEqualDistinctStringKeys(final Map<dynamic, dynamic> source) {
  if (source.length < 2) return false;
  final Set<String> seen = HashSet<String>();
  for (final dynamic key in source.keys) {
    if (key is String && !seen.add(key)) {
      return true;
    }
  }
  return false;
}

bool _hasEqualDistinctKeys(final Map<dynamic, dynamic> source) {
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
_MapKeyMode _mapKeyMode(final Map<dynamic, dynamic> source) {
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

_MapKeyMode _combineKeyModes(
  final _MapKeyMode a,
  final _MapKeyMode b,
) =>
    a.index >= b.index ? a : b;

Map<dynamic, dynamic> _createDestinationMap(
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

Set<String> _collectExactStringKeys(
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

Map<String, String?> _buildPreExistingUniqueStringKeys(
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

(BigInt, String) _nextFreeIndex(
  final Map<dynamic, dynamic> target,
  final BigInt currentMax, {
  final Set<String>? cachedExactStringKeys,
  final Map<String, String?>? liveNumericKeys,
  final bool assumeDirectContainsKey = false,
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
  if (!assumeDirectContainsKey && _needsExactStringKeyScan(target)) {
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

void _recordOverflowGenerated(
  final Map<dynamic, dynamic> map,
  final BigInt index,
  final String keyStr,
) {
  if (index <= Utils.maxSafeArrayIndex) return;
  final Set<BigInt> indices = _overflowGeneratedIndices[map] ??= <BigInt>{};
  indices.add(index);
  if (!_usesGeneratedKeyRefs(map) && _broadIdentityMaps[map] == null) {
    _cacheExternalIdentityMap(map, candidateKey: keyStr);
  }
  if (_usesGeneratedKeyRefs(map)) {
    final Set<String> refs =
        _overflowGeneratedKeyRefs[map] ??= Set<String>.identity();
    refs.add(keyStr);
  }
}

/// Invalidates stale generated-key provenance for [key] before writing a
/// previously absent key to a reused overflow map (and before recording any
/// genuine source provenance).
///
/// Avoids rescanning [map]: returns after one `Expando` read when no generated
/// indices exist, uses identity-set removal in ref mode, and bounded decimal
/// parsing (proportional to the digit count of the max index) in value mode.
void _invalidateStaleGeneratedKey(
  final Map<dynamic, dynamic> map,
  final dynamic key,
) {
  if (key is! String) return;
  final Set<BigInt>? gens = _overflowGeneratedIndices[map];
  if (gens == null || gens.isEmpty) return;
  if (_usesGeneratedKeyRefs(map)) {
    final Set<String>? refs = _overflowGeneratedKeyRefs[map];
    if (refs != null && refs.remove(key) && refs.isEmpty) {
      _overflowGeneratedKeyRefs[map] = null;
      _overflowGeneratedIndices[map] = null;
    }
    return;
  }
  final int maxDigits = _getOverflowIndex(map).toString().length;
  final BigInt? idx = _parseBoundedGeneratedIndex(key, maxDigits);
  if (idx != null && gens.remove(idx) && gens.isEmpty) {
    _overflowGeneratedIndices[map] = null;
  }
}

/// Copies conflict, overflow-index, and named-overflow markers from [src] to
/// [dst] (caching [dst]'s external identity classification first), returning
/// [src]'s overflow max index or `null` if [src] is not an overflow map.
BigInt? _copyBaseMapMetadata(
  final Map<dynamic, dynamic> src,
  final Map<dynamic, dynamic> dst,
) {
  if (_isConflict(src)) {
    _markConflict(dst, _getConflictIndex(src));
  }
  if (!_isOverflow(src)) return null;
  _cacheExternalIdentityMap(dst);
  final BigInt maxIndex = _getOverflowIndex(src);
  _overflowIndex[dst] = maxIndex;
  if (_isNamedOverflow(src)) _markNamedOverflow(dst);
  return maxIndex;
}

void _copyMapMetadata(
  final Map<dynamic, dynamic> src,
  final Map<dynamic, dynamic> dst,
) {
  final BigInt? maxIndex = _copyBaseMapMetadata(src, dst);
  if (maxIndex == null) return;
  final Set<BigInt>? srcGen = _overflowGeneratedIndices[src];
  Set<BigInt>? dstGen;
  Set<String>? dstRefs;
  if (srcGen != null && srcGen.isNotEmpty) {
    final int maxDigits = maxIndex.toString().length;
    final bool srcUsesKeyRefs = _usesGeneratedKeyRefs(src);
    final bool dstUsesKeyRefs = _usesGeneratedKeyRefs(dst);
    final Set<String>? srcRefs =
        srcUsesKeyRefs ? _overflowGeneratedKeyRefs[src] : null;
    for (final dynamic k in src.keys) {
      if (k is! String) continue;
      if (srcUsesKeyRefs && (srcRefs == null || !srcRefs.contains(k))) {
        continue;
      }
      final BigInt? idx = _parseBoundedGeneratedIndex(k, maxDigits);
      if (idx != null && srcGen.contains(idx)) {
        (dstGen ??= <BigInt>{}).add(idx);
        if (dstUsesKeyRefs) {
          (dstRefs ??= Set<String>.identity()).add(k);
        }
      }
    }
  }
  _overflowGeneratedIndices[dst] = dstGen;
  _overflowGeneratedKeyRefs[dst] = dstRefs;
}
