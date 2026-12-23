import 'dart:math' show max;

import 'package:meta/meta.dart' show internal, visibleForTesting;

/// The merge limit of one `decode` call: decoding throws
/// [RangeError] when merging repeated references to one container visits too
/// many entries.
///
/// Nothing is counted until a container is met a second time.
@internal
final class MergeBudget {
  MergeBudget(this._owned);

  /// A count past both [floor] and [factor] times [size] is refused.
  @visibleForTesting
  static int floor = 100000;

  @visibleForTesting
  static int factor = 10;

  /// The containers the decoder made. Any other one is the caller's, and is
  /// recognised here when a second merge walks it.
  final Set<Object> _owned;

  Set<Object>? _seen;

  /// Whether a container was met twice.
  bool shared = false;

  /// The size of the input: its container entries and top-level key lengths.
  int size = 0;

  int _visited = 0;

  /// Notes that a merge walks [source], which holds [entries] entries.
  void note(final Object source, final int entries) {
    if (_owned.contains(source)) return;
    if ((_seen ??= Set<Object>.identity()).add(source)) {
      size += entries;
    } else {
      shared = true;
    }
  }

  /// Counts one merge that walks [source], which holds [entries] entries.
  void spend(final Object source, final int entries) {
    note(source, entries);
    if (!shared) return;
    _visited += 1 + entries;
    if (_visited > floor && _visited > factor * size) {
      final int limit = max(floor, factor * size);
      throw RangeError(
        'Merge limit exceeded. Merging repeated references to one container '
        'visits more than $limit entries.',
      );
    }
  }
}
