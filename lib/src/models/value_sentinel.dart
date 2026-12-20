import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

// Internal marker used for synthetic "value" entries (for example comma-list
// joins) so traversal can distinguish sentinel payloads from normal keys.
@internal
final class ValueSentinel with Equatable {
  const ValueSentinel(this.value, {this.encoded = false});

  final dynamic value;

  /// Whether [value] is already percent-encoded text (a comma-joined list whose
  /// items were encoded one by one), so the child frame must not encode it again.
  final bool encoded;

  @override
  List<Object?> get props => [value, encoded];
}
