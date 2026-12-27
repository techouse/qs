// Overflow, conflict, and identity-map side-channel metadata owned by `Utils`.
//
// Responsibilities:
// - Owns all 9 library-private `Expando` tables (`_overflowIndex`,
//   `_overflowGeneratedIndices`, `_overflowGeneratedKeyRefs`, `_namedOverflow`,
//   `_conflictIndex`, `_pureIdentityMaps`, `_hybridIdentityMaps`,
//   `_broadIdentityMaps`, `_copiedInputList`) so shared mutable
//   identity-sensitive metadata lives in one auditable location.
// - Owns canonical numeric index parsing (Decision D9) and overflow/conflict
//   marking and inspection helpers.
//
// Dependencies: `Utils.maxSafeArrayIndex`, `_countWork`,
// `_cacheExternalIdentityMap`, `_normalizeGeneratedKeyRefs`, and
// `_usesGeneratedKeyRefs`.
// Note: `_pureIdentityMaps`/`_hybridIdentityMaps`/`_broadIdentityMaps` are
// maintained by `map_keys.dart`; `_copiedInputList` is maintained by
// `copy.dart` and read by `merge.dart`.

part of '../utils.dart';

/// Tracks array-overflow objects (from listLimit) without mutating user data.
final Expando<BigInt> _overflowIndex = Expando<BigInt>('qsOverflowIndex');

/// Tracks generated overflow indices above [Utils.maxSafeArrayIndex].
final Expando<Set<BigInt>> _overflowGeneratedIndices =
    Expando<Set<BigInt>>('qsOverflowGeneratedIndices');

/// Tracks exact generated `String` key references on identity-keyed overflow
/// maps classified in `_pureIdentityMaps` or `_broadIdentityMaps`
/// (see `_usesGeneratedKeyRefs`).
final Expando<Set<String>> _overflowGeneratedKeyRefs =
    Expando<Set<String>>('qsOverflowGeneratedKeyRefs');

/// Tracks overflow maps that hold a named (non-index) key or were merged
/// into as an object: those are objects past `listLimit`, not stand-ins for
/// an array, so a later array does not merge into them as an array.
final Expando<bool> _namedOverflow = Expando<bool>('qsNamedOverflow');

/// Tracks containers created by `strictMerge` object/primitive conflicts.
final Expando<BigInt> _conflictIndex = Expando<BigInt>('qsConflictIndex');

/// Tracks maps allocated with pure reference-identity key equality as well as
/// externally created `String`-keyed identity maps cached at overflow/conflict
/// mark time.
final Expando<bool> _pureIdentityMaps = Expando<bool>('qsPureIdentityMaps');

/// Tracks maps allocated with hybrid equality (`String` by value, non-`String` by identity).
final Expando<bool> _hybridIdentityMaps = Expando<bool>('qsHybridIdentityMaps');

/// Tracks externally created broad-key identity maps (e.g.
/// `Map<dynamic, dynamic>.identity()`) and cached/probed map equality
/// (assuming uniform `String` key equality across each map):
/// - `true`: proven identity-keyed map (sticky),
/// - `false`: ordinary value-equality map, `SplayTreeMap`, or probed value map
///   (negative cache to skip repeated `runtimeType` checks and probes),
/// - `null`: unclassified / inconclusive.
final Expando<bool> _broadIdentityMaps = Expando<bool>('qsBroadIdentityMaps');

/// Tracks lists created by [Utils.copyInputValue] that may be aliased or cyclic in structured input.
final Expando<bool> _copiedInputList = Expando<bool>('qsCopiedInputList');

/// Implementation of [Utils.parseCanonicalIndex].
BigInt? _parseCanonicalIndex(final String key) {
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
  if (parsed == null || parsed > Utils.maxSafeArrayIndex) return null;
  return parsed;
}

/// Bounded canonical decimal parser used only for checking keys against
/// generated overflow indices (`> maxSafeArrayIndex`).
BigInt? _parseBoundedGeneratedIndex(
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

BigInt? _parseLiveGeneratedIndex(
  final Map<dynamic, dynamic> map,
  final dynamic key,
) {
  if (key is! String) return null;
  final Set<BigInt>? gens = _overflowGeneratedIndices[map];
  if (gens == null || gens.isEmpty) return null;
  if (_usesGeneratedKeyRefs(map)) {
    final Set<String>? refs = _overflowGeneratedKeyRefs[map];
    if (refs == null || !refs.contains(key)) return null;
  }
  final int maxDigits = _getOverflowIndex(map).toString().length;
  final BigInt? idx = _parseBoundedGeneratedIndex(key, maxDigits);
  return (idx != null && gens.contains(idx)) ? idx : null;
}

/// Implementation of [Utils.markOverflow].
T _markOverflow<T extends Map<dynamic, dynamic>>(
  final T obj,
  final int maxIndex,
) =>
    _markOverflowBigInt(obj, BigInt.from(maxIndex));

/// Implementation of [Utils.markOverflowBigInt].
T _markOverflowBigInt<T extends Map<dynamic, dynamic>>(
  final T obj,
  final BigInt maxIndex, {
  final Set<BigInt>? generatedIndices,
  final Set<String>? generatedKeyRefs,
}) {
  _cacheExternalIdentityMap(obj);
  _overflowIndex[obj] = maxIndex;
  final bool hasGenIndices =
      generatedIndices != null && generatedIndices.isNotEmpty;
  _overflowGeneratedIndices[obj] = hasGenIndices ? generatedIndices : null;
  _overflowGeneratedKeyRefs[obj] =
      hasGenIndices ? _normalizeGeneratedKeyRefs(obj, generatedKeyRefs) : null;
  return obj;
}

/// Implementation of [Utils.isOverflow].
bool _isOverflow(final dynamic obj) =>
    obj is Map && _overflowIndex[obj] != null;

/// Implementation of [Utils.getOverflowIndex].
BigInt? _getOverflowIndexOrNull(final Map<dynamic, dynamic> obj) =>
    _overflowIndex[obj];

/// Implementation of [Utils.getOverflowGeneratedIndices].
Set<BigInt>? _getOverflowGeneratedIndices(
  final Map<dynamic, dynamic> obj,
) =>
    _overflowGeneratedIndices[obj];

/// Implementation of [Utils.getOverflowGeneratedKeyRefs].
Set<String>? _getOverflowGeneratedKeyRefs(
  final Map<dynamic, dynamic> obj,
) =>
    _overflowGeneratedKeyRefs[obj];

bool _isNamedOverflow(final Map<dynamic, dynamic> obj) =>
    _namedOverflow[obj] == true;

void _markNamedOverflow(final Map<dynamic, dynamic> obj) =>
    _namedOverflow[obj] = true;

/// Returns the tracked max numeric index for an overflow map, or `-1`.
BigInt _getOverflowIndex(final Map<dynamic, dynamic> obj) =>
    _overflowIndex[obj] ?? -BigInt.one;

/// Updates the tracked max numeric index for an overflow map.
void _setOverflowIndex(
  final Map<dynamic, dynamic> obj,
  final BigInt maxIndex,
) =>
    _overflowIndex[obj] = maxIndex;

/// Implementation of [Utils.markConflict].
T _markConflict<T extends Object>(
  final T obj,
  final BigInt maxIndex,
) {
  if (obj is Map<dynamic, dynamic> && _broadIdentityMaps[obj] == null) {
    _cacheExternalIdentityMap(obj);
  }
  _conflictIndex[obj] = maxIndex;
  return obj;
}

/// Updates the tracked conflict max index on an already-marked container
/// without rescanning its keys (probing only [candidateKey] if the map is
/// still unclassified).
void _setConflictIndex(
  final Object obj,
  final BigInt maxIndex, {
  final String? candidateKey,
}) {
  if (obj is Map<dynamic, dynamic> &&
      candidateKey != null &&
      _broadIdentityMaps[obj] == null) {
    _cacheExternalIdentityMap(obj, candidateKey: candidateKey);
  }
  _conflictIndex[obj] = maxIndex;
}

/// Implementation of [Utils.isConflict].
bool _isConflict(final dynamic obj) =>
    (obj is Map || obj is List) && _conflictIndex[obj] != null;

/// Returns the tracked conflict max index, or `-1`.
BigInt _getConflictIndex(final Object obj) =>
    _conflictIndex[obj] ?? -BigInt.one;

/// Returns the larger of [current] and [parseCanonicalIndex(key)] (if valid).
BigInt _updateCanonicalMax(final BigInt current, final String key) {
  final BigInt? parsed = _parseCanonicalIndex(key);
  if (parsed == null) {
    return current;
  }
  return parsed > current ? parsed : current;
}

/// Returns the max of [min] and every canonical numeric `String` key in [map].
BigInt _maxCanonicalNumericIndex(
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
