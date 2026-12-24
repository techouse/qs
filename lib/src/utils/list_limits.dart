// List-limit counting, sparse defined-index helpers, and limit exceptions.
//
// Responsibilities:
// - Counts defined (non-`Undefined`) elements in dense and `SparseList` lists.
// - Builds index-keyed maps from defined slots and raises standardized
//   `RangeError` exceptions when `listLimit` is exceeded.
//
// Dependencies: `SparseList`, `Undefined`, and `_countWork`.

part of '../utils.dart';

int _countDefinedElements(final List<dynamic> list) {
  if (list is SparseList) return list.definedCount;
  assert(_countWork(list.length));
  int count = 0;
  for (int i = 0; i < list.length; i++) {
    if (list[i] is! Undefined) {
      count++;
    }
  }
  return count;
}

bool _hasUndefinedHoles(final List<dynamic> list) => list is SparseList
    ? list.definedCount < list.length
    : list.any((final el) => el is Undefined);

Map<String, dynamic> _createDefinedIndexMap(final List<dynamic> list) {
  final Map<String, dynamic> map = <String, dynamic>{};
  assert(_countWork(_definedCount(list)));
  for (final int i in _definedIndices(list)) {
    final dynamic value = list[i];
    if (value is! Undefined) {
      map[i.toString()] = value;
    }
  }
  return map;
}

/// The indices of [list] that may hold a value: all of them, or only the
/// defined ones of a [SparseList].
Iterable<int> _definedIndices(final List<dynamic> list) => list is SparseList
    ? list.definedIndices
    : Iterable<int>.generate(list.length);

/// How many indices [_definedIndices] yields.
int _definedCount(final List<dynamic> list) =>
    list is SparseList ? list.definedCount : list.length;

/// How many entries [_countDefinedElements] and [_hasUndefinedHoles] read: a
/// [SparseList] knows both numbers without a scan.
int _scannedCount(final List<dynamic> list) =>
    list is SparseList ? 0 : list.length;

Never _throwListLimitExceeded(final int listLimit) => throw RangeError(
      listLimit < 0
          ? 'List parsing is disabled (listLimit < 0).'
          : 'List limit exceeded. Only $listLimit '
              'element${listLimit == 1 ? '' : 's'} allowed in a list.',
    );
