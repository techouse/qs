// Duplicate-key combining, bracket-spelling folding, and lazy/Set snapshotting.
//
// Responsibilities:
// - Combines duplicate values without changing a caller's containers
//   (`_combineDuplicate`) and counts the copies this makes (`_countCopy`).
// - Reads lazy iterables and length-less sets once (`_materializeReturned`).
// - Turns an over-limit comma list into a map (`_promoteCommaListIfNeeded`).
// - Folds the plain and `[]` spellings of a key into one
//   (`_foldBracketSpellings`).
//
// Dependencies: `_splitKeyIntoSegments` (`decode_keys.dart`).

part of '../qs.dart';

/// The decoded pairs of a query string in the order they arrived.
final class _ArrivalLog {
  final List<String> keys = <String>[];
  final List<dynamic> values = <dynamic>[];

  void add(final String key, final dynamic value) {
    keys.add(key);
    values.add(value);
  }
}

/// Prefix-tree node counting flat keys passing through or ending at a segment path.
final class _KeyTreeNode {
  int ends = 0;
  int passes = 0;
  final Map<String, _KeyTreeNode> next = <String, _KeyTreeNode>{};
}

/// Applies comma-list limit handling after values have been decoded and
/// after `[]` suffix wrapping, matching Node `qs` ordering.
dynamic _promoteCommaListIfNeeded(
  final dynamic val,
  final DecodeOptions options, [
  final MergeBudget? budget,
]) {
  if (!options.comma || val is! Iterable) {
    return val;
  }
  final Iterable<dynamic> iterable;
  final int length;
  if (val is Set && _needsMaterialize(val)) {
    final List<dynamic>? cached = budget?.snapshotOf(val);
    final List<dynamic> items;
    if (cached != null) {
      items = cached;
    } else {
      items = <dynamic>[];
      for (final dynamic item in val) {
        items.add(item);
        if (options.throwOnLimitExceeded && items.length > options.listLimit) {
          Utils.throwListLimitExceeded(options.listLimit);
        }
      }
      budget?.cacheSnapshot(val, items);
    }
    if (items.length <= options.listLimit) {
      budget?.spend(items.length);
      return val;
    }
    iterable = items;
    length = items.length;
  } else {
    if (val.length <= options.listLimit) {
      return val;
    }
    iterable = val;
    length = val.length;
  }
  if (options.throwOnLimitExceeded) {
    Utils.throwListLimitExceeded(options.listLimit);
  }
  budget?.copied(val, length);
  return Utils.combine(
    [],
    iterable,
    listLimit: options.listLimit,
    throwOnLimitExceeded: options.throwOnLimitExceeded,
  );
}

bool _isLazyIterable(final dynamic value) =>
    value is Iterable && value is! List && value is! Set;

/// Whether [value] must be copied by iteration before combining: a lazy
/// iterable, or a caller's own `Set` whose `length` throws.
bool _needsMaterialize(final dynamic value) {
  if (value is! Iterable || value is List) return false;
  if (value is! Set) return true;
  try {
    value.length;
    return false;
  } catch (_) {
    return true;
  }
}

/// [_materializeLazyIterable] while a query string is read.
List<dynamic> _materializeReturned(
  final Iterable<dynamic> value,
  final MergeBudget budget,
) {
  final List<dynamic>? cached = budget.snapshotOf(value);
  final List<dynamic> list = cached != null
      ? List<dynamic>.of(cached)
      : _materializeLazyIterable(value);
  budget.materialized(value, list);
  return list;
}

/// Counts the copy that combining makes of the elements of [value], a list,
/// set or overflow map. A map is added as it is, which is one entry. Returns
/// whether the entries of [value] are counted, now or as it was built.
///
/// When [target] is `true` and [value] is an overflow map whose appends scan
/// all of its keys ([Utils.scansToAppend]), the scan is counted even after
/// [value] is owned and no longer counted by `MergeBudget.copied`.
bool _countCopy(
  final MergeBudget budget,
  final dynamic value, {
  final bool target = false,
}) {
  // Spares ordinary input the type tests.
  if (!budget.hasReturned) return false;
  bool now = false;
  switch (value) {
    case Iterable<dynamic>():
      now = budget.copied(value, value.length);
    case Map<dynamic, dynamic>():
      final bool overflow = Utils.isOverflow(value);
      now = budget.copied(value, overflow ? value.length : 1);
      if (!now && target && overflow && Utils.scansToAppend(value)) {
        budget.spend(value.length);
        now = true;
      }
  }
  return now || budget.isCounted(value);
}

List<dynamic> _materializeLazyIterable(
  final Iterable<dynamic> value,
) =>
    <dynamic>[for (final dynamic item in value) item];

/// Combines the duplicate value `right` into `left`, appending in place only
/// when `own` is `true` (a list previously built by duplicate combining here).
/// Never mutates a caller-owned list or overflow map. Callers materialize
/// lazy iterables first, so that each is iterated once.
dynamic _combineDuplicate(
  final dynamic left,
  final dynamic right, {
  required final bool own,
  required final DecodeOptions options,
  required final Set<Object> copiedContainers,
}) {
  if (own &&
      left is List &&
      !Utils.isOverflow(right) &&
      left.length + (right is Iterable ? right.length : 1) <=
          options.listLimit) {
    if (right is Iterable) {
      left.addAll(right);
    } else {
      left.add(right);
    }
    return left;
  }

  // `combine` appends to an overflow map in place, so copy one that was not
  // created as an owned combined container here. An owned one is already in
  // `copiedContainers`, and so it stays there when it is returned again.
  final dynamic base = !own && Utils.isOverflow(left)
      ? Utils.copyMap(left as Map<dynamic, dynamic>)
      : left;
  final dynamic combined = Utils.combine(
    base,
    right,
    listLimit: options.listLimit,
    throwOnLimitExceeded: options.throwOnLimitExceeded,
  );
  if (!own || !identical(combined, left)) {
    copiedContainers.add(combined as Object);
  }
  return combined;
}

/// Returns whether `segment` matches JS `/^\[\d+\]$/` (ASCII digits `0`-`9`).
bool _isBracketedAsciiDigits(final String segment) {
  if (segment.length < 3 ||
      segment.codeUnitAt(0) != 0x5B ||
      segment.codeUnitAt(segment.length - 1) != 0x5D) {
    return false;
  }
  for (int i = 1; i < segment.length - 1; i++) {
    final int cu = segment.codeUnitAt(i);
    if (cu < 0x30 || cu > 0x39) return false;
  }
  return true;
}

/// Rebuilds paired plain and `[]` spellings in arrival order under whichever
/// spelling came first (upstream Node `qs` commit `0ca5fa89`, without JS-only
/// `__proto__` substring exclusion because Dart treats all string keys as data).
void _foldBracketSpellings(
  final Map<String, dynamic> obj,
  final _ArrivalLog log,
  final DecodeOptions options,
  final Set<Object> copiedContainers,
  final MergeBudget budget,
) {
  final List<String> keys = obj.keys.toList(growable: false);
  final List<String> bases = <String>[];
  for (final String key in keys) {
    if (key.length > 2 && key.endsWith('[]')) {
      final String base = key.substring(0, key.length - 2);
      if (!base.endsWith('[]') && obj.containsKey(base)) {
        bases.add(base);
      }
    }
  }
  if (bases.isEmpty) return;

  final Map<String, List<String>> segmentsOf = <String, List<String>>{};
  final _KeyTreeNode root = _KeyTreeNode();
  try {
    for (final String key in keys) {
      final List<String> segments = _splitKeyIntoSegments(
        originalKey: key,
        allowDots: options.allowDots,
        maxDepth: options.depth,
        strictDepth: options.strictDepth,
      );
      segmentsOf[key] = segments;
      _KeyTreeNode node = root;
      for (final String seg in segments) {
        node = node.next.putIfAbsent(seg, _KeyTreeNode.new);
        node.passes++;
      }
      node.ends++;
    }
  } on RangeError {
    // `strictDepth` throws here; leave keys intact so `_parseKeys` throws in original order.
    return;
  }

  final Map<String, List<dynamic>> valsByGroup = <String, List<dynamic>>{};
  for (final String base in bases) {
    final List<String> baseSegments = segmentsOf[base]!;
    final String bracketKey = '$base[]';
    final List<String> bracketSegments = segmentsOf[bracketKey]!;
    bool foldable = bracketSegments.length == baseSegments.length + 1 &&
        bracketSegments.last == '[]' &&
        !_isBracketedAsciiDigits(baseSegments.last);
    _KeyTreeNode node = root;
    if (foldable) {
      for (int s = 0; s < baseSegments.length; s++) {
        final String seg = baseSegments[s];
        if (seg == '[]' || (s > 0 && node.ends != 0)) {
          foldable = false;
          break;
        }
        node = node.next[seg]!;
      }
    }
    final dynamic bracketVal = obj[bracketKey];
    if (foldable &&
        node.passes == 2 &&
        !(options.allowEmptyLists &&
            (bracketVal == '' ||
                (options.strictNullHandling && bracketVal == null)))) {
      valsByGroup[base] = <dynamic>[];
    }
  }
  if (valsByGroup.isEmpty) return;

  final Map<String, String> firstByGroup = <String, String>{};
  for (int e = 0; e < log.keys.length; e++) {
    final String entryKey = log.keys[e];
    final dynamic entryVal = log.values[e];
    final String group = entryKey.endsWith('[]')
        ? entryKey.substring(0, entryKey.length - 2)
        : entryKey;
    final List<dynamic>? groupVals = valsByGroup[group];
    if (groupVals != null) {
      firstByGroup.putIfAbsent(group, () => entryKey);
      groupVals.add(entryVal);
    }
  }

  firstByGroup.forEach((final String group, final String survivor) {
    final List<dynamic> vals = valsByGroup[group]!;
    dynamic folded = vals[0];
    for (int v = 1; v < vals.length; v++) {
      // An overflow map that must not grow is refused before `vals[v]` is read.
      if (options.throwOnLimitExceeded && Utils.isOverflow(folded)) {
        Utils.throwListLimitExceeded(options.listLimit);
      }
      // Materialised here, so that the count below does not iterate again.
      final dynamic left = v == 1 && _needsMaterialize(folded)
          ? _materializeReturned(folded as Iterable<dynamic>, budget)
          : folded;
      final dynamic right = _needsMaterialize(vals[v])
          ? _materializeReturned(vals[v] as Iterable<dynamic>, budget)
          : vals[v];
      final bool countedLeft = _countCopy(budget, left, target: true);
      final bool countedRight = _countCopy(budget, right);
      // `vals[0]` can belong to a custom decoder, so only append in place after `v == 1`.
      folded = _combineDuplicate(
        left,
        right,
        own: v > 1,
        options: options,
        copiedContainers: copiedContainers,
      );
      if (countedLeft || countedRight) {
        budget.markCounted(folded as Object);
      }
    }
    final String otherKey = survivor == group ? '$group[]' : group;
    obj.remove(otherKey);
    obj[survivor] = folded;
  });
}
