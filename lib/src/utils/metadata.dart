// Overflow, conflict, and identity-map side-channel metadata owned by `Utils`.
//
// Responsibilities:
// - Owns all 8 library-private `Expando` tables (`_overflowIndex`,
//   `_overflowGeneratedIndices`, `_overflowGeneratedKeyRefs`, `_namedOverflow`,
//   `_conflictIndex`, `_pureIdentityMaps`, `_hybridIdentityMaps`,
//   `_copiedInputList`) so shared mutable identity-sensitive metadata lives in
//   one auditable location.
// - Owns canonical numeric index parsing (Decision D9) and overflow/conflict
//   marking and inspection helpers.
//
// Dependencies: `Utils.maxSafeArrayIndex`, `_countWork`, and `_isPureIdentityMap`.
// Note: `_pureIdentityMaps`/`_hybridIdentityMaps` are maintained by `map_keys.dart`;
// `_copiedInputList` is maintained by `copy.dart` and read by `merge.dart`.

part of '../utils.dart';

/// Tracks array-overflow objects (from listLimit) without mutating user data.
final Expando<BigInt> _overflowIndex = Expando<BigInt>('qsOverflowIndex');

/// Tracks generated overflow indices above [maxSafeArrayIndex].
final Expando<Set<BigInt>> _overflowGeneratedIndices =
    Expando<Set<BigInt>>('qsOverflowGeneratedIndices');

/// Tracks exact generated `String` key references on pure identity maps.
final Expando<Set<String>> _overflowGeneratedKeyRefs =
    Expando<Set<String>>('qsOverflowGeneratedKeyRefs');

/// Tracks overflow maps that hold a named (non-index) key or were merged
/// into as an object: those are objects past `listLimit`, not stand-ins for
/// an array, so a later array does not merge into them as an array.
final Expando<bool> _namedOverflow = Expando<bool>('qsNamedOverflow');

/// Tracks containers created by `strictMerge` object/primitive conflicts.
final Expando<BigInt> _conflictIndex = Expando<BigInt>('qsConflictIndex');

/// Tracks maps allocated with pure reference-identity key equality.
final Expando<bool> _pureIdentityMaps = Expando<bool>('qsPureIdentityMaps');

/// Tracks maps allocated with hybrid equality (`String` by value, non-`String` by identity).
final Expando<bool> _hybridIdentityMaps = Expando<bool>('qsHybridIdentityMaps');

/// Tracks lists created by [copyInputValue] that may be aliased or cyclic in structured input.
final Expando<bool> _copiedInputList = Expando<bool>('qsCopiedInputList');

/// Parses [key] as a canonical ASCII non-negative decimal integer in
/// `0..=maxSafeArrayIndex` without leading zeros.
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
  if (_isPureIdentityMap(map)) {
    final Set<String>? refs = _overflowGeneratedKeyRefs[map];
    if (refs == null || !refs.contains(key)) return null;
  }
  final int maxDigits = _getOverflowIndex(map).toString().length;
  final BigInt? idx = _parseBoundedGeneratedIndex(key, maxDigits);
  return (idx != null && gens.contains(idx)) ? idx : null;
}

/// Marks a map as an overflow container with the given `int` max index.
T _markOverflow<T extends Map<dynamic, dynamic>>(
  final T obj,
  final int maxIndex,
) =>
    _markOverflowBigInt(obj, BigInt.from(maxIndex));

/// Marks a map as an overflow container with a [BigInt] max index and
/// optional generated-index provenance.
T _markOverflowBigInt<T extends Map<dynamic, dynamic>>(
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
bool _isOverflow(final dynamic obj) =>
    obj is Map && _overflowIndex[obj] != null;

/// Returns the tracked max numeric index for an overflow map, or `null`.
BigInt? _getOverflowIndexOrNull(final Map<dynamic, dynamic> obj) =>
    _overflowIndex[obj];

/// Returns the tracked generated overflow indices (`> maxSafeArrayIndex`), or `null`.
Set<BigInt>? _getOverflowGeneratedIndices(
  final Map<dynamic, dynamic> obj,
) =>
    _overflowGeneratedIndices[obj];

/// Returns the tracked generated key references on pure identity maps, or `null`.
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

/// Marks a container (`List` or `Map`) as produced by a `strictMerge` conflict.
T _markConflict<T extends Object>(
  final T obj,
  final BigInt maxIndex,
) {
  _conflictIndex[obj] = maxIndex;
  return obj;
}

/// Returns `true` if [obj] is marked as a `strictMerge` conflict container.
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
