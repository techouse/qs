// Iterative graph compaction and Set-member cleanup.
//
// Responsibilities:
// - Removes `Undefined` markers and materializes `SparseList` holders across
//   owned and copy-on-write borrowed container graphs while preserving cycles,
//   aliases, key-equality modes, and generated-key metadata.
// - Compacts elements inserted into `Set` containers via `_compactForSet`.
//
// Dependencies: `metadata.dart`, `map_keys.dart`, `copy.dart`, `SparseList`,
// `Undefined`, and `_countWork`.

part of '../utils.dart';

/// The plain list a [SparseList] stands for, without its holes.
List<dynamic> _denseList(final SparseList list) {
  final List<dynamic> dense = list.definedValues();
  if (_isConflict(list)) _markConflict(dense, _getConflictIndex(list));
  return dense;
}

/// Removes [Undefined] markers and materializes [SparseList] holders inside
/// [value] before storing it in a `Set` (which [compact] does not traverse).
///
/// Any unowned container that requires cleanup is copied so caller-owned or
/// unmodifiable containers are never mutated.
dynamic _compactForSet(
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
        if (_isConflict(v)) _markConflict(copy, _getConflictIndex(v));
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
        final Map<dynamic, dynamic> copy = _copyMap(v);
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

void _invalidateCompactedGeneratedKey(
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
Map<String, dynamic> _compact(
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
          if (_isConflict(list)) _markConflict(origin, _getConflictIndex(list));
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
        final bool trackGenerated = genIndices != null && genIndices.isNotEmpty;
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
        if (_isConflict(u)) {
          _markConflict(dst, _getConflictIndex(u));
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
              when (copiedContainers == null || copiedContainers.contains(v)) &&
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
