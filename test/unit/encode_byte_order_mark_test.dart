// A `ByteBuffer` that starts with EF BB BF is written with those bytes, as Node
// qs writes a `Buffer`. Expected values are from Node qs 6.17.2, except under
// `charset: latin1`, where Dart reads the buffer as Latin-1 text and Node as
// UTF-8.

import 'dart:convert' show latin1;
import 'dart:typed_data' show ByteBuffer, Uint8List;

import 'package:qs_dart/qs_dart.dart';
import 'package:test/test.dart';

ByteBuffer _buffer(final List<int> bytes) => Uint8List.fromList(bytes).buffer;

const List<int> _mark = [0xEF, 0xBB, 0xBF];

/// Bytes, and the text Node reads from them.
final Map<String, (List<int>, String)> _cases = {
  'the mark and a letter': ([..._mark, 0x78], '\uFEFFx'),
  'the mark alone': (_mark, '\uFEFF'),
  'two marks': ([..._mark, ..._mark, 0x78], '\uFEFF\uFEFFx'),
  'the mark and a malformed byte': ([..._mark, 0xFF], '\uFEFF\uFFFD'),
  'the mark and a two-byte character': ([..._mark, 0xC3, 0xA9], '\uFEFF\u00E9'),
  'the mark after a letter': ([0x78, ..._mark], 'x\uFEFF'),
};

void main() {
  group('ByteBuffer that starts with a byte order mark', () {
    _cases.forEach((final String name, final (List<int>, String) value) {
      final (List<int> bytes, String text) = value;
      final String encoded = Uri.encodeComponent(text);

      test(name, () {
        final ByteBuffer b = _buffer(bytes);

        expect(QS.encode({'a': b}), 'a=$encoded');
        expect(
          QS.encode({'a': b}, const EncodeOptions(encodeValuesOnly: true)),
          'a=$encoded',
        );
        expect(
          QS.encode({'a': b}, const EncodeOptions(encode: false)),
          'a=$text',
        );
        expect(
          QS.encode({
            'a': {
              'b': {'c': b},
            },
          }, const EncodeOptions(encode: false)),
          'a[b][c]=$text',
        );
        expect(
          QS.encode({
            'a': [b, 'y'],
          }),
          'a%5B0%5D=$encoded&a%5B1%5D=y',
        );
      });

      test('$name, in a comma list', () {
        final ByteBuffer b = _buffer(bytes);
        const EncodeOptions comma = EncodeOptions(listFormat: ListFormat.comma);
        const EncodeOptions raw =
            EncodeOptions(listFormat: ListFormat.comma, encode: false);

        expect(
          QS.encode({
            'a': [b, 'y'],
          }, comma),
          'a=$encoded,y',
        );
        expect(
          QS.encode({
            'a': [b],
          }, comma),
          'a=$encoded',
        );
        expect(
          QS.encode({
            'a': [b, 'y'],
          }, raw),
          'a=$text,y',
        );
        expect(
          QS.encode({
            'a': [
              [b, 'y'],
              'z',
            ],
          }, comma),
          'a=$encoded%2Cy,z',
        );
        expect(
          QS.encode({
            'a': [
              [b, 'y'],
              'z',
            ],
          }, raw),
          'a=$text,y,z',
        );
      });
    });

    test('is read as Latin-1 under charset latin1, as before', () {
      expect(
        QS.encode(
          {
            'a': _buffer([..._mark, 0x78])
          },
          const EncodeOptions(charset: latin1),
        ),
        'a=%EF%BB%BFx',
      );
    });
  });
}
