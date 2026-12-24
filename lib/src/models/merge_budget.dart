import 'dart:math' show max;

import 'package:meta/meta.dart' show internal, visibleForTesting;

/// The merge limit of one `decode` call: decoding throws [RangeError] when
/// merging repeated references to one container visits too many entries.
///
/// A step that reads, copies or scans a container holding entries of the input
/// counts those entries, once per step. Nothing is counted until a container is
/// met a second time.
@internal
final class MergeBudget {
  /// A count past both [floor] and [factor] times the input size is refused.
  @visibleForTesting
  static int floor = 100000;

  @visibleForTesting
  static int factor = 10;

  /// The `Map` input, until it is measured.
  Map<String, dynamic>? input;

  /// Whether the strings of a `Map` input are split at commas.
  bool splitCommas = false;

  /// The copies made of the containers of a `Map` input.
  Set<Object>? copies;

  /// Whether a container was met twice.
  bool shared = false;

  /// Whether a `Map` input holds an iterable other than a list. It is not
  /// copied, so it is only recognised when a second step reads it.
  bool iterables = false;

  /// The containers a custom decoder returned.
  Set<Object>? _returned;

  /// The containers decode built, and whether each holds entries of the input.
  /// Weak, as most of them are dropped again before decode returns.
  late final Expando<bool> _built = Expando<bool>();

  /// Containers that are not built by decode and have been read.
  Set<Object>? _read;

  /// Lists and maps whose entries were counted as decode built them.
  late final Expando<bool> _counted = Expando<bool>();

  int _visited = 0;

  /// The limit as last worked out, when the count passed [floor].
  int _limit = 0;

  /// The size of what has been measured of the input so far.
  int _size = 0;

  /// The values still to be measured.
  final List<Object?> _unmeasured = <Object?>[];

  /// The containers that are part of [_size].
  Set<Object>? _measured;

  /// Whether the decoder returned a container for a query string.
  bool get returnedContainers => _returned != null;

  /// Whether the steps that follow have anything to count.
  bool get needed => shared || iterables || returnedContainers;

  /// Notes a container the decoder returned for a query string whose values so
  /// far are [soFar].
  void returned(final Object container, final Map<String, dynamic> soFar) {
    if (_returned == null) {
      _returned = Set<Object>.identity();
      // Everything built before the first one holds strings only.
      for (final MapEntry<String, dynamic> entry in soFar.entries) {
        _size += entry.key.length;
        final dynamic value = entry.value;
        if (value is Map || value is Iterable) {
          _built[value as Object] = false;
        }
      }
    }
    if (_returned!.add(container)) {
      _unmeasured.add(container);
    } else {
      shared = true;
    }
  }

  /// Adds a new top-level key of a query string to the input size.
  void addKey(final String key) {
    if (returnedContainers) _size += key.length;
  }

  /// Whether [value] is a container that holds entries of the input.
  bool holds(final Object? value) =>
      (value is Map || value is Iterable) && (_built[value!] ?? true);

  /// Notes that decode built [value].
  void built(final Object value, {required final bool holds}) =>
      _built[value] = holds;

  /// Whether decode built [value].
  bool isBuilt(final Object value) => _built[value] != null;

  /// Notes that [value], if decode built it, holds entries of the input: it is
  /// part of a merge of such entries.
  void taint(final Object? value) {
    if ((value is Map || value is Iterable) && _built[value!] == false) {
      _built[value] = true;
    }
  }

  /// Notes what a merge of [target] and [source] resulted in.
  void merged(
    final Object? result,
    final Object? target,
    final Object? source, {
    required final bool holds,
  }) {
    if (result is! Map && result is! Iterable) return;
    if (!identical(result, target) && !identical(result, source)) {
      _built[result!] = holds;
    } else if (holds && _built[result!] == false) {
      _built[result] = true;
    }
  }

  /// Notes that a step reads [container], which holds [entries] entries.
  void note(final Object container, final int entries) {
    if (isBuilt(container) || (copies?.contains(container) ?? false)) return;
    if (!(_read ??= Set<Object>.identity()).add(container)) {
      shared = true;
    } else if (container is! Map && container is! List && container is! Set) {
      // Only reading it can tell how many entries it has.
      size(container, entries);
    }
  }

  /// Makes the [entries] entries of [container] part of the input size.
  void size(final Object container, final int entries) {
    if ((_measured ??= Set<Object>.identity()).add(container)) {
      _size += entries;
    }
  }

  /// [note] and [spend] for a step that reads [container] once.
  void read(final Object container, final int entries) {
    if (!holds(container)) return;
    note(container, entries);
    spend(entries);
  }

  /// [read] for a `[]` key that copies [source]. Entries that were counted as
  /// decode built [source] are not counted again.
  void copying(final Object source, final int entries) {
    if (!holds(source)) return;
    note(source, entries);
    if (_counted[source] == null) spend(entries);
  }

  /// Notes that the entries of [value], which decode built, are counted.
  void counted(final Object value) => _counted[value] = true;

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

  /// The input size: the length of each top-level key, the entries of each
  /// distinct container as the caller or the decoder gave it and, when the
  /// strings of a `Map` input are split, the further items of each top-level
  /// string. Containers that decode built are no part of it.
  ///
  /// What was measured before is not measured again.
  int _measure() {
    input?.forEach((final String key, final dynamic value) {
      _size += key.length;
      if (splitCommas && value is String) {
        _size += ','.allMatches(value).length;
      }
      _unmeasured.add(value);
    });
    input = null;

    final Set<Object> measured = _measured ??= Set<Object>.identity();
    while (_unmeasured.isNotEmpty) {
      final Object? next = _unmeasured.removeLast();
      if (next is! Map && next is! List && next is! Set) continue;
      if (!measured.add(next!)) continue;
      final Iterable<dynamic> children =
          next is Map ? next.values : next as Iterable<dynamic>;
      _size += children.length;
      _unmeasured.addAll(children);
    }
    return _size;
  }
}
