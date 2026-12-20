// Value combination, overflow-map append, iterable mapping, and index-map helpers.
//
// Responsibilities:
// - Combines scalars, iterables, and overflow maps with optional soft/strict
//   `listLimit` enforcement (`_combine`, `_appendOverflow`).
// - Provides `_apply` and `_createIndexMap` utilities.
//
// Dependencies: `metadata.dart`, `list_limits.dart`, `map_keys.dart`, and `_countWork`.

part of '../utils.dart';

/// Appends the elements of the overflow map [source] to the overflow map
/// [target], [offset] indices further along, and returns [target].
///
/// An element keeps its place relative to the others (a gap stays a gap).
/// A key that is not an index takes the next free index instead.
Map<dynamic, dynamic> _appendOverflow(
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
        ? (_parseCanonicalIndex(key) ?? _parseLiveGeneratedIndex(source, key))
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
      _throwListLimitExceeded(listLimit);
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
dynamic _combine(
  final dynamic a,
  final dynamic b, {
  final int? listLimit,
  final bool throwOnLimitExceeded = false,
}) {
  if (_isOverflow(a)) {
    if (throwOnLimitExceeded && listLimit != null) {
      _throwListLimitExceeded(listLimit);
    }
    final Map<dynamic, dynamic> overflowMap = a as Map<dynamic, dynamic>;
    if (_isOverflow(b)) {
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

  if (_isOverflow(b)) {
    // `b` is an array past `listLimit`: spread it after `a`, one index per
    // element, the way an array is spread by concatenation.
    final List<dynamic> head = a is Iterable ? a.toList() : <dynamic>[a];
    if (throwOnLimitExceeded &&
        listLimit != null &&
        (listLimit < 0 || head.length > listLimit)) {
      _throwListLimitExceeded(listLimit);
    }
    final Map<dynamic, dynamic> target = _createDefinedIndexMap(head);
    _markOverflow(target, head.length - 1);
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
      _throwListLimitExceeded(listLimit);
    }
    final Map<String, dynamic> overflow = _createDefinedIndexMap(result);
    return _markOverflow(overflow, result.length - 1);
  }

  return result;
}

/// Applies `fn` to a scalar or maps it over an iterable, returning the result.
///
/// Handy when a caller may pass a single value or a collection.
dynamic _apply<T>(dynamic val, final T Function(T) fn) =>
    val is Iterable ? val.map((item) => fn(item)).toList() : fn(val);

/// Create an index-keyed map from an iterable.
Map<String, dynamic> _createIndexMap(final Iterable it) => it is List
    ? <String, dynamic>{
        for (int i = 0; i < it.length; i++) i.toString(): it[i],
      }
    : <String, dynamic>{
        for (final (int i, dynamic value) in it.indexed) i.toString(): value,
      };
