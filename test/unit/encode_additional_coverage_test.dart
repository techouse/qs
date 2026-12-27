import 'dart:convert' show Encoding, latin1;
import 'dart:typed_data' show ByteBuffer, Uint8List;

import 'package:qs_dart/qs_dart.dart';
import 'package:test/test.dart';

void main() {
  group('Additional encode coverage', () {
    test('empty list with allowEmptyLists emits key[]', () {
      expect(
        QS.encode({'a': []},
            const EncodeOptions(allowEmptyLists: true, encode: false)),
        'a[]',
      );
    });

    test('commaRoundTrip single item list adds []', () {
      expect(
        QS.encode(
            {
              'a': ['x']
            },
            const EncodeOptions(
                listFormat: ListFormat.comma,
                commaRoundTrip: true,
                encode: false)),
        'a[]=x',
      );
    });

    test('commaCompactNulls drops null entries before joining', () {
      expect(
        QS.encode(
          {
            'a': {
              'b': [true, false, null, true]
            }
          },
          const EncodeOptions(
            listFormat: ListFormat.comma,
            commaCompactNulls: true,
            encode: false,
          ),
        ),
        'a[b]=true,false,true',
      );
    });

    test('commaCompactNulls omits key when all entries are null', () {
      expect(
        QS.encode(
          {
            'a': [null, null]
          },
          const EncodeOptions(
            listFormat: ListFormat.comma,
            commaCompactNulls: true,
            encode: false,
          ),
        ),
        isEmpty,
      );
    });

    test('commaCompactNulls keeps round-trip marker after filtering', () {
      expect(
        QS.encode(
          {
            'a': [null, 'foo']
          },
          const EncodeOptions(
            listFormat: ListFormat.comma,
            commaRoundTrip: true,
            commaCompactNulls: true,
            encode: false,
          ),
        ),
        'a[]=foo',
      );
    });

    test(
        'deep single-key map chain encodes deterministically with encode=false',
        () {
      Map<String, dynamic> payload = <String, dynamic>{'leaf': 'x'};
      for (int i = 0; i < 12000; i++) {
        payload = <String, dynamic>{'a': payload};
      }

      final String encoded =
          QS.encode(payload, const EncodeOptions(encode: false));

      expect(encoded.length, equals(36006));
      expect(encoded.startsWith('a[a][a][a]'), isTrue);
      expect(encoded.endsWith('[leaf]=x'), isTrue);
    });

    test('generic path decodes ByteBuffer with utf8 and latin1 charsets', () {
      final ByteBuffer utf8Buffer = Uint8List.fromList([0x68, 0x69]).buffer;
      final ByteBuffer latin1Buffer = Uint8List.fromList([0xE4]).buffer;

      expect(
        QS.encode(
          {'a': utf8Buffer},
          const EncodeOptions(encode: false, allowDots: true),
        ),
        equals('a=hi'),
      );
      expect(
        QS.encode(
          {'a': latin1Buffer},
          const EncodeOptions(encode: false, allowDots: true, charset: latin1),
        ),
        equals('a=ä'),
      );
    });

    test('generic path sorts list indices when sort callback is provided', () {
      int reverseLex(dynamic a, dynamic b) =>
          b.toString().compareTo(a.toString());

      expect(
        QS.encode(
          {
            'a': ['x', 'y']
          },
          EncodeOptions(encode: false, sort: reverseLex),
        ),
        equals('a[1]=y&a[0]=x'),
      );
    });

    test('linear fast path emits trailing equals for null leaf', () {
      expect(
        QS.encode(
          {
            'a': {'b': null}
          },
          const EncodeOptions(encode: false),
        ),
        equals('a[b]='),
      );
    });

    test('linear fast path decodes ByteBuffer with utf8 charset', () {
      final ByteBuffer buffer = Uint8List.fromList([0x68, 0x69]).buffer;
      expect(
        QS.encode(
          {'a': buffer},
          const EncodeOptions(encode: false),
        ),
        equals('a=hi'),
      );
    });

    test('multi-key map branch preserves output under encode=false', () {
      expect(
        QS.encode(
          {
            'a': {'x': 1, 'y': 2}
          },
          const EncodeOptions(encode: false),
        ),
        equals('a[x]=1&a[y]=2'),
      );
    });

    test('custom filter preserves output with strictNullHandling', () {
      expect(
        QS.encode(
          {
            'a': {'b': null}
          },
          EncodeOptions(
            encode: false,
            strictNullHandling: true,
            filter: (String _, dynamic value) => value,
          ),
        ),
        equals('a[b]'),
      );
    });

    test('strictNullHandling key-only branch applies rfc1738 formatter', () {
      expect(
        QS.encode(
          {'a b': null, 'c d': 'e f'},
          const EncodeOptions(
            strictNullHandling: true,
            format: Format.rfc1738,
          ),
        ),
        equals('a+b&c+d=e+f'),
      );
    });

    test('comma encodeValuesOnly preserves null slots without encoding them',
        () {
      String rejectingNullEncoder(
        dynamic value, {
        Encoding? charset,
        Format? format,
      }) {
        if (value == null) {
          throw StateError('null should not be passed to encoder');
        }
        return value.toString();
      }

      expect(
        QS.encode(
          {
            'a': [null, 'b']
          },
          EncodeOptions(
            listFormat: ListFormat.comma,
            encodeValuesOnly: true,
            encoder: rejectingNullEncoder,
          ),
        ),
        equals('a=,b'),
      );

      expect(
        QS.encode(
          {
            'a': [null]
          },
          const EncodeOptions(
            listFormat: ListFormat.comma,
            encodeValuesOnly: true,
          ),
        ),
        equals('a='),
      );

      expect(
        QS.encode(
          {
            'a': [null]
          },
          const EncodeOptions(
            listFormat: ListFormat.comma,
            encodeValuesOnly: true,
            strictNullHandling: true,
          ),
        ),
        equals('a'),
      );

      expect(
        QS.encode(
          {
            'a': [null]
          },
          const EncodeOptions(
            listFormat: ListFormat.comma,
            encodeValuesOnly: true,
            skipNulls: true,
          ),
        ),
        isEmpty,
      );
    });

    test('round-trips keys containing percent-encoded bracket text', () {
      final cases = <Map<String, dynamic>>[
        {'a%5Bb': 'c'},
        {'a%5Db': 'c'},
        {'a%255Bb': 'c'},
        {'a%255Db': 'c'},
        {
          'a': {'b%5Bc': 'd'}
        },
        {
          'a': {'b%255Bc': 'd'}
        },
        {'a%5B%255Bb': 'c'},
      ];

      for (final testCase in cases) {
        expect(QS.decode(QS.encode(testCase)), equals(testCase));
      }
    });

    test('allowDots mode preserves output under encode=false', () {
      expect(
        QS.encode(
          {
            'a': {
              'b': {'c': 1}
            }
          },
          const EncodeOptions(
            encode: false,
            allowDots: true,
          ),
        ),
        equals('a.b.c=1'),
      );
    });

    test('comma mode preserves output under encode=false', () {
      expect(
        QS.encode(
          {
            'a': ['x']
          },
          const EncodeOptions(
            encode: false,
            listFormat: ListFormat.comma,
            commaRoundTrip: true,
          ),
        ),
        equals('a[]=x'),
      );
    });

    test('linear fast path falls back for unsupported scalar types', () {
      expect(
        QS.encode(
          {'a': #sym},
          const EncodeOptions(encode: false),
        ),
        isEmpty,
      );
    });

    test('cycle detection throws RangeError', () {
      final map = <String, dynamic>{};
      map['self'] = map; // self reference
      expect(
        () => QS.encode(map),
        throwsA(isA<RangeError>()),
      );
    });

    test('linear fast path still throws on active-path cycles', () {
      final map = <String, dynamic>{};
      map['self'] = map;

      expect(
        () => QS.encode(map, const EncodeOptions(encode: false)),
        throwsA(isA<RangeError>()),
      );
    });
  });
}
