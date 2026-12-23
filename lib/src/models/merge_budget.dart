import 'dart:math' show max;

import 'package:meta/meta.dart' show internal, visibleForTesting;
import 'package:qs_dart/src/models/sparse_list.dart';

/// The merge limit of one `decode` call: decoding throws [RangeError] when
/// containers of the input are read and copied too many times, which takes
/// repeated references to one of them.
///
/// Every step that reads, copies or scans a container counts its entries, once
/// per step however many passes it makes over them. Nothing is counted until a
/// container is met a second time.
@internal
final class MergeBudget {
  MergeBudget(this._owned, {required final bool splitCommas})
      : _splitCommas = splitCommas;

  /// A count past both [floor] and [factor] times the input size is refused.
  @visibleForTesting
  static int floor = 100000;

  @visibleForTesting
  static int factor = 10;

  /// The containers the decoder made. Any other one is the caller's, and is
  /// recognised here when a second step reads it.
  final Set<Object> _owned;

  /// Whether the strings of a `Map` input are split at commas.
  final bool _splitCommas;

  /// Whether a container was met twice.
  bool shared = false;

  /// The containers that merges and `[]` keys have read.
  Set<Object>? _read;

  /// The containers a custom decoder returned while a query string was read,
  /// each with the number of its copies that are still to be counted.
  Map<Object, int>? _returned;

  /// Lists and maps whose entries decode counted as it built them.
  Set<Object>? _counted;

  int _visited = 0;

  /// The limit as last worked out, when the count passed [floor].
  int _limit = 0;

  /// The size of what has been measured of the input so far.
  int _size = 0;

  /// The `Map` input, until it is measured.
  Map<String, dynamic>? _input;

  /// The values still to be measured.
  final List<Object?> _unmeasured = <Object?>[];

  /// The containers that are part of [_size].
  Set<Object>? _measured;

  set input(final Map<String, dynamic> value) => _input = value;

  /// Whether the decoder returned a container, so that a copy may be counted.
  bool get hasReturned => _returned != null;

  /// Adds a top-level key read from a query string to the input size.
  void addKey(final String key) => _size += key.length;

  /// Notes a container the decoder returned for a value of a query string.
  void returned(final Object container) {
    final Map<Object, int> returned = _returned ??= Map<Object, int>.identity();
    final int? copies = returned[container];
    if (copies == null) {
      _unmeasured.add(container);
    } else {
      shared = true;
    }
    returned[container] = (copies ?? 0) + 1;
  }

  /// Notes that [list] holds the entries of [container], turned into text for
  /// numeric entities. That is not counted, but copying [list] is.
  void converted(final Object container, final Object list) {
    if (_returned?.containsKey(container) ?? false) _returned![list] = 1;
  }

  /// Counts a copy of the [entries] entries of [container], made while a query
  /// string is read: once for each time the decoder returned it. What decode
  /// built itself was counted as it was copied there. Returns whether this was
  /// such a copy.
  bool copied(final Object container, final int entries) {
    final int copies = _returned?[container] ?? 0;
    if (copies == 0) return false;
    _returned![container] = copies - 1;
    spend(entries);
    return true;
  }

  /// [copied] for a lazy [iterable] that was read into [list], which is also
  /// when its share of the input size is known.
  void materialized(final Object iterable, final List<dynamic> list) {
    _sizeIterable(iterable, list.length);
    if (copied(iterable, list.length)) markCounted(list);
  }

  /// Whether decode counted the entries of [value] as it built it.
  bool isCounted(final Object? value) => _counted?.contains(value) ?? false;

  /// Notes that the entries of [value], which decode built, are counted.
  void markCounted(final Object value) =>
      (_counted ??= Set<Object>.identity()).add(value);

  /// [read] for a `[]` key that copies [source] into [copy]. Entries that were
  /// counted as decode built [source] are not counted again.
  void readCopy(
    final Object source,
    final Object copy,
    final int entries,
  ) {
    note(source, entries);
    if (!shared) return;
    if (!isCounted(source)) spend(entries);
    markCounted(copy);
  }

  /// Notes that a step reads [container], which holds [entries] entries.
  void note(final Object container, final int entries) {
    if (_owned.contains(container)) return;
    if (!(_read ??= Set<Object>.identity()).add(container)) {
      shared = true;
    } else if (container is! Map && container is! List && container is! Set) {
      // Only reading it can tell how many entries it has.
      _sizeIterable(container, entries);
    }
  }

  /// Counts one step that reads, copies or scans [entries] entries.
  void spend(final int entries) {
    if (!shared) return;
    _visited += 1 + entries;
    if (_visited <= floor || _visited <= _limit) return;
    _limit = max(floor, factor * _measure());
    if (_visited > _limit) {
      throw RangeError(
        'Merge limit exceeded. Merging repeated references to one container '
        'visits more than $_limit entries.',
      );
    }
  }

  /// [note] and [spend] for a step that reads [container] once.
  void read(final Object container, final int entries) {
    note(container, entries);
    spend(entries);
  }

  void _sizeIterable(final Object iterable, final int length) {
    if ((_measured ??= Set<Object>.identity()).add(iterable)) _size += length;
  }

  /// The input size: the length of each top-level key, the entries of each
  /// distinct container as the caller or the decoder gave it and, when the
  /// strings of a `Map` input are split, the further items of each top-level
  /// string. Lists that decode made are no part of it.
  ///
  /// What was measured before is not measured again.
  int _measure() {
    _input?.forEach((final String key, final dynamic value) {
      _size += key.length;
      if (_splitCommas && value is String) {
        _size += ','.allMatches(value).length;
      }
      _unmeasured.add(value);
    });
    _input = null;

    final Set<Object> measured = _measured ??= Set<Object>.identity();
    while (_unmeasured.isNotEmpty) {
      final Object? next = _unmeasured.removeLast();
      if (next is! Map && next is! List && next is! Set) continue;
      if (!measured.add(next!)) continue;
      final Iterable<dynamic> children = switch (next) {
        SparseList() => next.definedValues(),
        Map() => next.values,
        _ => next as Iterable<dynamic>,
      };
      _size += children.length;
      _unmeasured.addAll(children);
    }
    return _size;
  }
}
