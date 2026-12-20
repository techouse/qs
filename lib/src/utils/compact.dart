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

/// Compacts all members of a freshly created `Set` in place using shared
/// copy-on-write caches [copies] and [clean], preserving insertion order and
/// avoiding reallocation when every member is already clean.
void _compactSetInPlace(
  final Set<dynamic> set, {
  required final Map<Object, Object> copies,
  required final Set<Object> clean,
}) {
  bool changed = false;
  List<dynamic>? rebuilt;
  int index = 0;
  for (final dynamic el in set) {
    final dynamic compacted = _compactForSet(el, copies: copies, clean: clean);
    if (!changed && !identical(compacted, el)) {
      changed = true;
      rebuilt = set.take(index).toList();
    }
    if (changed) {
      rebuilt!.add(compacted);
    }
    index++;
  }
  if (changed) {
    set
      ..clear()
      ..addAll(rebuilt!);
  }
}

/// Removes [Undefined] markers and materializes [SparseList] holders inside
/// [value] before finalizing a `Set` (which [Utils.compact] does not
/// traverse).
///
/// Every container is treated as unowned (copy-on-write): clean containers keep
/// their exact identity, while any container on a path (including cycles and
/// unmodifiable parents) to an [Undefined] hole or [SparseList] is copied
/// without mutating caller-owned containers.
///
/// Shares [copies] and [clean] across all finalized `Set` containers in a merge
/// session to preserve alias identity and keep DAG traversal linear.
dynamic _compactForSet(
  final dynamic value, {
  required final Map<Object, Object> copies,
  required final Set<Object> clean,
}) {
  if (value is! Map && value is! List) return value;
  final Object entry = value as Object;
  final Map<Object, Object> cowCopies = copies;
  final Set<Object> cleanNodes = clean;

  final Object? existingCopy = cowCopies[entry];
  if (existingCopy != null) return existingCopy;
  if (cleanNodes.contains(entry)) return entry;

  final List<Object> discovered = <Object>[];
  final Set<Object> seenLocal = Set<Object>.identity()..add(entry);
  final Map<Object, List<Object>> parents =
      Map<Object, List<Object>>.identity();
  final Set<Object> dirty = Set<Object>.identity();
  final List<Object> dirtyQueue = <Object>[];
  final List<Object> bfs = <Object>[entry];

  void markDirty(final Object node) {
    if (dirty.add(node)) {
      dirtyQueue.add(node);
    }
  }

  void inspectChild(final Object parent, final dynamic rawChild) {
    if (rawChild is Undefined) {
      markDirty(parent);
      return;
    }
    if (rawChild is! Map && rawChild is! List) return;
    final Object childObj = rawChild as Object;
    if (cowCopies.containsKey(childObj)) {
      markDirty(parent);
      return;
    }
    if (cleanNodes.contains(childObj)) return;
    (parents[childObj] ??= <Object>[]).add(parent);
    if (childObj is SparseList) {
      markDirty(childObj);
    }
    if (seenLocal.add(childObj)) {
      bfs.add(childObj);
    }
  }

  if (entry is SparseList) {
    markDirty(entry);
  }

  while (bfs.isNotEmpty) {
    final Object cur = bfs.removeLast();
    discovered.add(cur);
    if (cur is Map) {
      assert(_countWork(cur.length));
      for (final dynamic v in cur.values) {
        inspectChild(cur, v);
      }
    } else if (cur is SparseList) {
      assert(_countWork(cur.definedCount));
      for (final int i in cur.definedIndices) {
        inspectChild(cur, cur[i]);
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
    final List<Object>? nodeParents = parents[d];
    if (nodeParents == null) continue;
    for (final Object parent in nodeParents) {
      if (dirty.add(parent)) {
        dirtyQueue.add(parent);
      }
    }
  }

  for (final Object u in dirty) {
    cowCopies[u] = _allocateShallowCopy(u);
  }

  for (final Object u in dirty) {
    final Object dst = cowCopies[u]!;
    if (u is Map && dst is Map) {
      assert(_countWork(u.length));
      _copyMapMetadata(u, dst);
      final _GeneratedKeyCleanup? genCleanup = _GeneratedKeyCleanup.forMap(dst);

      for (final MapEntry<dynamic, dynamic> e in u.entries) {
        dynamic childVal = e.value;
        if (childVal is Undefined) {
          genCleanup?.onRemovedKey(e.key);
          continue;
        }
        if (childVal is Object) {
          final Object? cow = cowCopies[childVal];
          if (cow != null) childVal = cow;
        }
        dst[e.key] = childVal;
      }
      genCleanup?.finish();
    } else if (u is SparseList && dst is List) {
      assert(_countWork(u.definedCount));
      for (final int i in u.definedIndices) {
        dynamic childVal = u[i];
        if (childVal is Undefined) continue;
        if (childVal is Object) {
          final Object? cow = cowCopies[childVal];
          if (cow != null) childVal = cow;
        }
        dst.add(childVal);
      }
      if (_isConflict(u)) {
        _markConflict(dst, _getConflictIndex(u));
      }
    } else if (u is List && dst is List) {
      assert(_countWork(u.length));
      for (int i = 0; i < u.length; i++) {
        dynamic childVal = u[i];
        if (childVal is Undefined) continue;
        if (childVal is Object) {
          final Object? cow = cowCopies[childVal];
          if (cow != null) childVal = cow;
        }
        dst.add(childVal);
      }
      if (_isConflict(u)) {
        _markConflict(dst, _getConflictIndex(u));
      }
    }
  }

  for (final Object u in discovered) {
    if (!dirty.contains(u)) {
      cleanNodes.add(u);
    }
  }

  return cowCopies[entry] ?? entry;
}

/// Linear-time tracker for invalidating generated overflow key provenance
/// during map compaction (`DART-M2`).
///
/// Removing generated keys from a pure-identity map defers index-set
/// reconciliation until the map's entry loop finishes, scanning any surviving
/// key references at most once ($O(k)$ total instead of $O(k^2)$) and recording
/// cleanup work via [_countWork].
final class _GeneratedKeyCleanup {
  _GeneratedKeyCleanup._(
    this.map,
    this.genIndices,
    this.enforceKeyRefs,
    this.genKeyRefs,
    this.maxDigits,
  );

  static _GeneratedKeyCleanup? forMap(final Map<dynamic, dynamic> map) {
    final Set<BigInt>? genIndices = _overflowGeneratedIndices[map];
    if (genIndices == null || genIndices.isEmpty) return null;
    final bool enforceKeyRefs = _usesGeneratedKeyRefs(map);
    final Set<String>? genKeyRefs =
        enforceKeyRefs ? _overflowGeneratedKeyRefs[map] : null;
    return _GeneratedKeyCleanup._(
      map,
      genIndices,
      enforceKeyRefs,
      genKeyRefs,
      _getOverflowIndex(map).toString().length,
    );
  }

  final Map<dynamic, dynamic> map;
  final Set<BigInt> genIndices;
  final bool enforceKeyRefs;
  final Set<String>? genKeyRefs;
  final int maxDigits;
  bool _anyRefRemoved = false;
  Set<BigInt>? _removedPureIndices;

  void onRemovedKey(final dynamic key) {
    if (key is! String) return;
    if (enforceKeyRefs) {
      final Set<String>? refs = genKeyRefs;
      if (refs != null && refs.remove(key)) {
        _anyRefRemoved = true;
        assert(_countWork(1));
        final BigInt? idx = _parseBoundedGeneratedIndex(key, maxDigits);
        if (idx != null) {
          (_removedPureIndices ??= <BigInt>{}).add(idx);
        }
      }
    } else {
      assert(_countWork(1));
      final BigInt? idx = _parseBoundedGeneratedIndex(key, maxDigits);
      if (idx != null) {
        genIndices.remove(idx);
      }
    }
  }

  void finish() {
    if (_anyRefRemoved) {
      final Set<String> refs = genKeyRefs!;
      final Set<BigInt>? removed = _removedPureIndices;
      if (refs.isEmpty) {
        _overflowGeneratedKeyRefs[map] = null;
        if (removed != null) {
          for (final BigInt idx in removed) {
            genIndices.remove(idx);
          }
        }
      } else if (removed != null) {
        assert(_countWork(refs.length));
        final Set<BigInt> surviving = <BigInt>{};
        for (final String ref in refs) {
          final BigInt? idx = _parseBoundedGeneratedIndex(ref, maxDigits);
          if (idx != null) {
            surviving.add(idx);
          }
        }
        for (final BigInt idx in removed) {
          if (!surviving.contains(idx)) {
            genIndices.remove(idx);
          }
        }
      }
    }
    if (genIndices.isEmpty) {
      _overflowGeneratedIndices[map] = null;
    }
  }
}

/// Implementation of [Utils.compact].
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
        final _GeneratedKeyCleanup? genCleanup =
            _GeneratedKeyCleanup.forMap(dst);

        for (final MapEntry<dynamic, dynamic> e in u.entries) {
          dynamic value = e.value;
          if (hasReplacements) {
            value = _resolveReplacement(value, widenedReplacements);
          }
          if (value is SparseList) {
            value = dense(value);
          }
          if (value is Undefined) {
            genCleanup?.onRemovedKey(e.key);
            continue;
          }
          if (value is Object) {
            final Object? cow = copies[value];
            if (cow != null) value = cow;
          }
          dst[e.key] = value;
        }
        genCleanup?.finish();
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
      final _GeneratedKeyCleanup? genCleanup =
          _GeneratedKeyCleanup.forMap(node);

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
            genCleanup?.onRemovedKey(key);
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
      genCleanup?.finish();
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
