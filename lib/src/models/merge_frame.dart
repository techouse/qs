import 'package:meta/meta.dart' show internal;
import 'package:qs_dart/src/models/decode_options.dart';
import 'package:qs_dart/src/enums/merge_phase.dart';

/// Stack frame for the iterative [Utils.merge] traversal.
///
/// Captures the current target/source pair plus intermediate iterators and
/// buffers so the merge can walk deeply nested structures without recursion.
@internal
final class MergeFrame {
  MergeFrame({
    required this.target,
    required this.source,
    required this.options,
    required this.onResult,
    this.holds = false,
  });

  dynamic target;
  dynamic source;
  final DecodeOptions? options;
  final void Function(dynamic result) onResult;

  MergePhase phase = MergePhase.start;

  Map<dynamic, dynamic>? mergeTarget;
  Map<dynamic, dynamic>? sourceMap;
  Map<dynamic, dynamic>? lastCheckedSourceMap;
  List<dynamic>? sourceKeys;
  List<int>? sourceListIndices;
  int sourceKeyIndex = 0;

  bool sourceIsPureIdentity = false;
  bool hasPendingWriteKey = false;
  dynamic pendingWriteKey;
  Map<String, String>? preExistingUniqueStringKeys;

  List<dynamic>? targetList;
  List<dynamic>? sourceList;
  int sourceListLength = 0;
  int listIndex = 0;
  bool targetIsSet = false;
  bool copySourceElements = false;
  BigInt? targetConflictIndex;

  /// Whether this step, or one above it, merges entries of the input.
  bool holds;
  bool targetReused = false;

  Object? activePairTarget;
  Object? activePairSource;
}
