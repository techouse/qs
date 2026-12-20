// Iterative structured-input copying, shallow map copies, and replacement resolution.
//
// Responsibilities:
// - Deep-copies structured `Map`/`List` input graphs iteratively while
//   preserving shared references, cycles, key-equality modes, and overflow/conflict
//   metadata.
// - Resolves widened/promoted container replacements and creates shallow copies
//   of maps with metadata intact.
//
// Dependencies: `metadata.dart` (`_copiedInputList`, conflict helpers),
// `map_keys.dart` (`_mapKeyMode`, `_createDestinationMap`, `_copyMapMetadata`),
// and `_countWork`.

part of '../utils.dart';

/// Copies the entries of the top-level structured input map in iteration order
/// without aliasing [input] into [memo] or [copiedContainers] and without
/// collapsing distinct keys from identity or custom-equality top-level maps.
List<MapEntry<String, dynamic>> _copyTopLevelInputEntries(
  final Map<String, dynamic> input,
  final Map<Object, Object> memo,
  final Set<Object> copiedContainers,
) =>
    <MapEntry<String, dynamic>>[
      for (final MapEntry<String, dynamic> entry in input.entries)
        MapEntry<String, dynamic>(
          entry.key,
          _copyInputValue(entry.value, memo, copiedContainers),
        ),
    ];

dynamic _resolveReplacement(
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

/// Iteratively copies structured input containers (`Map` and `List`),
/// preserving shared references, cycles, overflow/conflict metadata, and
/// key-equality semantics while leaving `Set`, generic non-`List` `Iterable`,
/// and opaque objects intact by reference.
dynamic _copyInputValue(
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
      if (_isConflict(src)) {
        _markConflict(dst, _getConflictIndex(src));
      }
    }
  }

  return rootCopy;
}

dynamic _enqueueCopy(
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

Object _allocateShallowCopy(final Object obj) {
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

/// A shallow copy of [map] with its key equality and overflow metadata.
Map<dynamic, dynamic> _copyMap(final Map<dynamic, dynamic> map) {
  final Map<dynamic, dynamic> copy =
      _allocateShallowCopy(map) as Map<dynamic, dynamic>;
  assert(_countWork(map.length));
  for (final MapEntry<dynamic, dynamic> entry in map.entries) {
    copy[entry.key] = entry.value;
  }
  _copyMapMetadata(map, copy);
  return copy;
}
