import 'dart:collection' show ListBase;

import 'package:meta/meta.dart' show internal;
import 'package:qs_dart/src/models/undefined.dart';

/// A read-only list of `slot + 1` elements in which only [slot] is defined.
///
/// The decoder builds one for a bracketed index such as `a[16000]=x`. It reads
/// like the `Undefined`-padded list it stands for, but costs `O(1)` to create
/// and lets `Utils.merge` jump straight to [slot] instead of walking the holes,
/// which keeps long runs of `a[0]=…&a[1]=…` keys linear. `Utils.merge` copies
/// it before changing anything and `Utils.compact` replaces it with a plain
/// list. `compact` does not walk into a `Set`, so one that structured input
/// merged into a caller's `Set` stays in the result, read-only, with the same
/// `Undefined` padding that such a `Set` element has always kept.
@internal
final class SparseSlotList extends ListBase<dynamic> {
  SparseSlotList(this.slot, this.value) : assert(slot >= 0);

  /// The only index that holds a value.
  final int slot;

  /// The value stored at [slot].
  final dynamic value;

  @override
  int get length => slot + 1;

  @override
  set length(final int newLength) =>
      throw UnsupportedError('Cannot change the length of a SparseSlotList');

  @override
  dynamic operator [](final int index) {
    RangeError.checkValidIndex(index, this);
    return index == slot ? value : const Undefined();
  }

  @override
  void operator []=(final int index, final dynamic value) =>
      throw UnsupportedError('Cannot modify a SparseSlotList');
}
