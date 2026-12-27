import 'dart:collection' show ListBase, SplayTreeMap;

import 'package:meta/meta.dart' show internal;
import 'package:qs_dart/src/models/undefined.dart';

/// A list that stores only its defined elements; every other index below
/// [length] reads as `Undefined`.
///
/// The decoder builds one for a bracketed index such as `a[16000]=x`, and
/// `Utils.merge` keeps a sparse target in this form however often it writes to
/// it, so the cost of a list follows the number of elements it holds, not its
/// highest index. `Utils.compact` replaces every one with a plain growable list
/// before the result reaches the caller.
@internal
final class SparseList extends ListBase<dynamic> {
  SparseList([this._length = 0, this.origin]);

  /// A copy of [source] without its `Undefined` elements, of the same length.
  factory SparseList.from(
    final List<dynamic> source, {
    final List<dynamic>? origin,
  }) {
    final SparseList list = SparseList(source.length, origin);
    for (int i = 0; i < source.length; i++) {
      list[i] = source[i];
    }
    return list;
  }

  /// Backing list to update in place on compaction so aliased/cyclic input
  /// lists keep one identity across sparse promotion.
  final List<dynamic>? origin;

  final SplayTreeMap<int, dynamic> _entries = SplayTreeMap<int, dynamic>();
  int _length;

  /// The number of defined elements.
  int get definedCount => _entries.length;

  /// The indices that hold a value, in ascending order.
  Iterable<int> get definedIndices => _entries.keys;

  /// The defined elements in index order, as a plain growable list.
  List<dynamic> definedValues() => List<dynamic>.of(_entries.values);

  /// A detached shallow copy with the same length and defined entries, without
  /// an [origin] link (for `b[]` snapshot semantics without materializing holes).
  SparseList cloneDetached() {
    final SparseList copy = SparseList(_length);
    copy._entries.addAll(_entries);
    return copy;
  }

  /// Stores [value] at [index], growing the list to reach it.
  void put(final int index, final dynamic value) {
    RangeError.checkNotNegative(index, 'index');
    if (index >= _length) _length = index + 1;
    this[index] = value;
  }

  @override
  int get length => _length;

  @override
  set length(final int newLength) {
    RangeError.checkNotNegative(newLength, 'length');
    while (_entries.isNotEmpty && _entries.lastKey()! >= newLength) {
      _entries.remove(_entries.lastKey());
    }
    _length = newLength;
  }

  @override
  dynamic operator [](final int index) {
    RangeError.checkValidIndex(index, this);
    return _entries.containsKey(index) ? _entries[index] : const Undefined();
  }

  @override
  void operator []=(final int index, final dynamic value) {
    RangeError.checkValidIndex(index, this);
    if (value is Undefined) {
      _entries.remove(index);
    } else {
      _entries[index] = value;
    }
  }

  @override
  void add(final dynamic element) => put(_length, element);
}
