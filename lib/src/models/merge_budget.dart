import 'dart:math' show max;
import 'dart:typed_data' show TypedData;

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

  /// For a query string: what all its keys and values add to the input size,
  /// those not read yet included. Asked only when the count is about to pass
  /// the limit, so that the place of a key does not change it.
  int Function()? wholeQuery;

  /// What [wholeQuery] said.
  int? _wholeQuery;

  /// The keys and values of a query string in [_size], as [wholeQuery] has them:
  /// the keys before they were decoded.
  int _query = 0;

  /// The `Map` input, until it is measured.
  Map<String, dynamic>? _input;

  /// The values still to be measured.
  final List<Object?> _unmeasured = <Object?>[];

  /// The containers that are part of [_size].
  Set<Object>? _measured;

  /// The lazy values whose elements were noted as they were read.
  Set<Object>? _watched;

  /// Cached element snapshots for caller `Set`s whose `length` threw and had to
  /// be iterated once during comma-limit checking. Kept per decode call so the
  /// original `Set` retains standalone identity without being iterated a second
  /// time by duplicate combining, folding, `[]`, `Utils.merge`, or `_measure()`.
  Map<Object, List<dynamic>>? _snapshots;

  set input(final Map<String, dynamic> value) => _input = value;

  /// Whether the decoder returned a container, so that a copy may be counted.
  bool get hasReturned => _returned != null;

  /// Adds a top-level key read from a query string, [written] characters long
  /// there, to the input size.
  void addKey(final String key, final int written) {
    _size += key.length;
    _query += written;
  }

  /// Adds [count] values read from a query string to the input size: every
  /// value, and every item of a comma value, may be merged as one entry.
  void addValues(final int count) {
    _size += count;
    _query += count;
  }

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
  void converted(final Object container, final List<dynamic> list) {
    if (!(_returned?.containsKey(container) ?? false)) return;
    _returned![list] = 1;
    // A lazy value was read here and is not read again, so size it now.
    if (_isLazy(container)) _sizeIterable(container, list.length);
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
    _sizeIterable(iterable, list.length, list);
    if (copied(iterable, list.length)) markCounted(list);
  }

  /// Records a single-pass element [snapshot] of [container] and sizes it so
  /// [_measure] will not iterate [container] again.
  void cacheSnapshot(final Object container, final List<dynamic> snapshot) {
    (_snapshots ??= Map<Object, List<dynamic>>.identity())[container] =
        snapshot;
    _sizeIterable(container, snapshot.length, snapshot);
  }

  /// Returns the cached element snapshot of [container], if any.
  List<dynamic>? snapshotOf(final Object container) => _snapshots?[container];

  /// [container] as it is to be iterated where its elements are copied. Those
  /// of a lazy value are not found where the input is measured, and only there
  /// are they at hand, so they are noted as they are read, the first time only:
  /// a lazy value may make new ones every time.
  Iterable<dynamic> watched(final Iterable<dynamic> container) {
    final List<dynamic>? cached = _snapshots?[container];
    if (cached != null) return cached;
    return _isLazy(container) &&
            (_watched ??= Set<Object>.identity()).add(container)
        ? _noting(container)
        : container;
  }

  /// Not `map`, which a class of the caller may override.
  Iterable<dynamic> _noting(final Iterable<dynamic> container) sync* {
    for (final dynamic element in container) {
      if (element is Map || element is Iterable) _unmeasured.add(element);
      yield element;
    }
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
    note(source, entries, copy is Map ? copy.values : copy as Iterable);
    if (!shared) return;
    if (!isCounted(source)) spend(entries);
    markCounted(copy);
  }

  /// Notes that a step reads [container], which holds [entries] entries.
  /// [elements] are what the step took out of it.
  void note(
    final Object container,
    final int entries, [
    final Iterable<dynamic>? elements,
  ]) {
    if (_owned.contains(container)) return;
    if (!(_read ??= Set<Object>.identity()).add(container)) {
      shared = true;
    } else if (_isLazy(container)) {
      // Only reading it can tell what it holds.
      _sizeIterable(container, entries, elements);
    }
  }

  /// Counts the [entries] entries that one step reads, copies or scans.
  void spend(final int entries) {
    if (!shared) return;
    _visited += entries;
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
  void read(
    final Object container,
    final int entries, [
    final Iterable<dynamic>? elements,
  ]) {
    note(container, entries, elements);
    spend(entries);
  }

  static bool _isLazy(final Object container) =>
      container is! Map && container is! List && container is! Set;

  /// Adds a lazy value to the input size. The containers among its [elements]
  /// are input too, and are measured with the rest. Copies decode made of them
  /// are not.
  void _sizeIterable(
    final Object iterable,
    final int length, [
    final Iterable<dynamic>? elements,
  ]) {
    if (!(_measured ??= Set<Object>.identity()).add(iterable)) return;
    _size += length;
    if (elements == null) return;
    for (final dynamic element in elements) {
      if ((element is Map || element is Iterable) &&
          !_owned.contains(element)) {
        _unmeasured.add(element);
      }
    }
  }

  /// The input size: the length of each top-level key, the values of a query
  /// string with the items of its comma values, the entries of each distinct
  /// container as the caller or the decoder gave it and, when the strings of a
  /// `Map` input are split, the further items of each top-level string. Lists
  /// that decode made are no part of it. Those a decoder has yet to return, and
  /// lazy values not read yet, are not in it yet.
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
      // What cannot be read adds nothing. Decode may have dropped it, and if it
      // needs it, it fails there.
      try {
        final Iterable<dynamic> children = switch (next) {
          SparseList() => next.definedValues(),
          Map() => next.values,
          _ => next as Iterable<dynamic>,
        };
        // Counted as they are read: a class of the caller may have no length.
        int length = next is TypedData ? children.length : 0;
        // Only a container has anything to measure, and typed data holds none.
        // Most entries are strings, which a list of work would copy.
        if (next is! TypedData) {
          for (final Object? child in children) {
            length++;
            if (child is Map || child is List || child is Set) {
              _unmeasured.add(child);
            }
          }
        }
        _size += length;
      } catch (_) {}
    }
    final int Function()? whole = wholeQuery;
    if (whole == null) return _size;
    return _size + max(0, (_wholeQuery ??= whole()) - _query);
  }
}
