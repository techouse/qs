import 'dart:math' show max;
import 'dart:typed_data' show TypedData;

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

  /// The containers decode built, and how many entries of the input each holds.
  /// Weak, as most of them are dropped again before decode returns.
  late final Expando<int> _built = Expando<int>();

  /// Containers that are not built by decode and have been read.
  Set<Object>? _read;

  /// Lists and maps whose entries were counted as decode built them.
  late final Expando<bool> _counted = Expando<bool>();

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

  /// The length of the keys of a query string in [_size], as [wholeQuery] has
  /// them: before they were decoded.
  int _keys = 0;

  /// The values still to be measured.
  final List<Object?> _unmeasured = <Object?>[];

  /// The containers that are part of [_size].
  Set<Object>? _measured;

  /// How many entries a merge read from a lazy value.
  late final Expando<int> _lengths = Expando<int>();

  /// The lazy values whose elements were noted as they were read.
  Set<Object>? _watched;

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
        final dynamic value = entry.value;
        if (value is Map || value is Iterable) {
          _built[value as Object] = 0;
        }
      }
    }
    if (_returned!.add(container)) {
      _unmeasured.add(container);
    } else {
      shared = true;
    }
  }

  /// Adds a new top-level key of a query string, [written] characters long
  /// there, to the input size.
  void addKey(final String key, final int written) {
    _size += key.length;
    _keys += written;
  }

  /// Whether [value] is a container that holds entries of the input.
  bool holds(final Object? value) =>
      (value is Map || value is Iterable) && _built[value!] != 0;

  /// How many entries of the input [value] holds, a container of [length].
  int entries(final Object value, final int length) {
    final int? held = _built[value];
    return held == null || held > length ? length : held;
  }

  /// Notes that decode built [value], which holds [entries] entries of the
  /// input. One value added to a copy of a `Map` input is read again for each
  /// reference to it, so there a container that holds any holds all.
  void built(final Object value, final int entries) =>
      _built[value] = entries == 0 || copies == null ? entries : _all;

  static const int _all = 0x7fffffff;

  /// Whether decode built [value].
  bool isBuilt(final Object value) => _built[value] != null;

  /// [container] as it is to be iterated where its elements are copied. Those
  /// of a lazy value are not found where the input is measured, and only there
  /// are they at hand, so they are noted as they are read, the first time only:
  /// a lazy value may make new ones every time.
  Iterable<dynamic> watched(final Iterable<dynamic> container) =>
      container is List ||
              container is Set ||
              !(_watched ??= Set<Object>.identity()).add(container)
          ? container
          : _noting(container);

  /// Not `map`, which a class of the caller may override.
  Iterable<dynamic> _noting(final Iterable<dynamic> container) sync* {
    for (final dynamic element in container) {
      if (element is Map || element is Iterable) _unmeasured.add(element);
      yield element;
    }
  }

  bool _isOwn(final Object value) =>
      isBuilt(value) || (copies?.contains(value) ?? false);

  /// Notes that [value], if decode built it, holds entries of the input: it is
  /// part of a merge of such entries.
  void taint(final Object? value) {
    if (copies != null &&
        (value is Map || value is Iterable) &&
        _built[value!] == 0) {
      _built[value] = _all;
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
    final bool kept = identical(result, target) || identical(result, source);
    if (kept && _built[result!] == null) return;
    if (copies != null) {
      if (holds || !kept) _built[result!] = holds ? _all : 0;
    } else if (!kept) {
      _built[result!] = _heldBy(target) + _heldBy(source);
    } else if (identical(result, target)) {
      _built[result!] = _built[result]! + _heldBy(source);
    }
  }

  int _heldBy(final Object? value) => switch (value) {
        Map() => entries(value, _lengthOf(value)),
        List() => entries(value, _lengthOf(value)),
        Set() => entries(value, _lengths[value] ?? _lengthOf(value)),
        Iterable() => _lengths[value] ?? _all,
        _ => 0,
      };

  /// A class of the caller may have no length, which decode does not need. All
  /// entries of what is made of it count then.
  static int _lengthOf(final Object value) {
    try {
      return value is Map ? value.length : (value as Iterable<dynamic>).length;
    } catch (_) {
      return _all;
    }
  }

  /// Notes that a step reads [container], which holds [entries] entries.
  /// [elements] are what the step took out of it.
  void note(
    final Object container,
    final int entries, [
    final Iterable<dynamic>? elements,
  ]) {
    if (_isOwn(container)) return;
    final bool lazy =
        container is! Map && container is! List && container is! Set;
    if (lazy || container is Set) _lengths[container] = entries;
    if (!(_read ??= Set<Object>.identity()).add(container)) {
      shared = true;
    } else if (lazy) {
      // Only reading it can tell what it holds.
      size(container, entries, elements);
    }
  }

  /// Makes the [entries] entries of [container] part of the input size. The
  /// containers among its [elements] are input too, and are measured with the
  /// rest; those that decode made are not.
  void size(
    final Object container,
    final int entries, [
    final Iterable<dynamic>? elements,
  ]) {
    if (!(_measured ??= Set<Object>.identity()).add(container)) return;
    _size += entries;
    if (elements == null) return;
    for (final dynamic element in elements) {
      if ((element is Map || element is Iterable) &&
          !_isOwn(element as Object)) {
        _unmeasured.add(element);
      }
    }
  }

  /// [note] for a set or lazy value of which a step read [read] elements and
  /// kept [kept] for a later step to count, and [spend] for those it left out,
  /// as it does an `Undefined`: they were read all the same.
  void noteKept(final Object container, final int read, final int kept) {
    note(container, read);
    // What a merge result holds of a lazy value is what was kept of it.
    if (_lengths[container] != null) _lengths[container] = kept;
    spend(entries(container, read) - entries(container, kept));
  }

  /// [noteKept] where no later step counts those that were kept.
  void readKept(final Object container, final int read, final int kept) {
    noteKept(container, read, kept);
    spend(entries(container, kept));
  }

  /// [note] and [spend] for a step that reads [container] once.
  void read(
    final Object container,
    final int length, [
    final Iterable<dynamic>? elements,
  ]) {
    final int held = entries(container, length);
    if (held == 0 && isBuilt(container)) return;
    note(container, length, elements);
    spend(held);
  }

  /// [read] for a `[]` key that copies [source]. Entries that were counted as
  /// decode built [source] are not counted again.
  void copying(
    final Object source,
    final int entries, [
    final Iterable<dynamic>? elements,
  ]) {
    if (!holds(source)) return;
    note(source, entries, elements);
    if (_counted[source] == null) spend(this.entries(source, entries));
  }

  /// Notes that the entries of [value], which decode built, are counted.
  void counted(final Object value) => _counted[value] = true;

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

  /// The input size: the length of each top-level key, the values of a query
  /// string with the items of its comma values, the entries of each distinct
  /// container as the caller or the decoder gave it and, when the strings of a
  /// `Map` input are split, the further items of each top-level string.
  /// Containers that decode built are no part of it. Those a decoder has yet to
  /// return, and lazy values not read yet, are not in it yet.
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
      // What cannot be read adds nothing. Decode may have dropped it, and if it
      // needs it, it fails there.
      try {
        final Iterable<dynamic> children =
            next is Map ? next.values : next as Iterable<dynamic>;
        // Counted as they are read: a class of the caller may have no length.
        int length = next is TypedData ? children.length : 0;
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
    return _size + max(0, (_wholeQuery ??= whole()) - _keys);
  }
}
