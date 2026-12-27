import 'dart:typed_data' show ByteBuffer, Uint8List;

// Ensure Dart 3.0.0 compatibility
ByteBuffer byteBufferFrom(List<int> bytes) => Uint8List.fromList(bytes).buffer;
