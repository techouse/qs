import 'dart:math' show max;

import 'package:meta/meta.dart' show internal, visibleForTesting;
import 'package:qs_dart/src/models/sparse_list.dart';

/// The merge limit of one `decode` call: decoding throws [RangeError] when
/// merging repeated references to one container visits too many entries.
///
/// Every step of a merge or of a `[]` key that reads, copies or scans a
/// container counts its entries. Nothing is counted until a container is met a
/// second time.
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

  Map<String, dynamic> _input = const <String, dynamic>{};

  /// The `Map` input, or the values read from a query string.
  set input(final Map<String, dynamic> value) {
    _input = value;
    _inputSize = null;
  }

  /// Whether the strings of a `Map` input are split at commas.
  final bool _splitCommas;

  Set<Object>? _read;

  /// Whether a container was met twice.
  bool shared = false;

  /// The input size, worked out when the count first passes [floor].
  int? _inputSize;

  /// The entries of the iterables that are not part of [_inputSize].
  int _iterableEntries = 0;

  int _visited = 0;

  /// Notes that a step reads [container], which holds [entries] entries.
  void note(final Object container, final int entries) {
    if (_owned.contains(container)) return;
    if (!(_read ??= Set<Object>.identity()).add(container)) {
      shared = true;
    } else if (container is! Map && container is! List && container is! Set) {
      // Only reading it can tell how many entries it has.
      _iterableEntries += entries;
    }
  }

  /// Counts one step that reads, copies or scans [entries] entries.
  void spend(final int entries) {
    if (!shared) return;
    _visited += 1 + entries;
    if (_visited <= floor) return;
    final int size = (_inputSize ??= _measure()) + _iterableEntries;
    final int limit = max(floor, factor * size);
    if (_visited > limit) {
      throw RangeError(
        'Merge limit exceeded. Merging repeated references to one container '
        'visits more than $limit entries.',
      );
    }
  }

  /// [note] and [spend] for a step that reads [container] once.
  void read(final Object container, final int entries) {
    note(container, entries);
    spend(entries);
  }

  /// The length of each top-level key, the entries of each `Map`, `List` and
  /// `Set` of the input and, when strings are split, the further items of each
  /// top-level string.
  int _measure() {
    int size = 0;
    final List<Object?> pending = <Object?>[];
    _input.forEach((final String key, final dynamic value) {
      size += key.length;
      if (_splitCommas && value is String) {
        size += ','.allMatches(value).length;
      }
      pending.add(value);
    });

    final Set<Object> seen = Set<Object>.identity();
    while (pending.isNotEmpty) {
      final Object? next = pending.removeLast();
      if (next is! Map && next is! List && next is! Set) continue;
      if (!seen.add(next!)) continue;
      final Iterable<dynamic> children = switch (next) {
        SparseList() => next.definedValues(),
        Map() => next.values,
        _ => next as Iterable<dynamic>,
      };
      // A list the decoder made may have grown since it was read.
      if (!_owned.contains(next)) size += children.length;
      pending.addAll(children);
    }
    return size;
  }
}
