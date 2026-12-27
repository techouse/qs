// ignore_for_file: deprecated_member_use_from_same_package

import 'dart:convert' show Encoding, utf8;

import 'package:qs_dart/qs_dart.dart';
import 'package:qs_dart/src/utils.dart';
import 'package:test/test.dart';

void main() {
  /// Copied and adapted from https://github.com/luffynando/dart_api_query/blob/main/test/unit/qs/stringify_test.dart
  group('dart_api_query tests', () {
    test('encodes a query string object', () {
      expect(QS.encode({'a': 'b'}), equals('a=b'));
      expect(QS.encode({'a': 1}), equals('a=1'));
      expect(QS.encode({'a': 1, 'b': 2}), equals('a=1&b=2'));
      expect(QS.encode({'a': 'A_Z'}), equals('a=A_Z'));
      expect(QS.encode({'a': '€'}), equals('a=%E2%82%AC'));
      expect(QS.encode({'a': ''}), equals('a=%EE%80%80'));
      expect(QS.encode({'a': 'א'}), equals('a=%D7%90'));
      expect(QS.encode({'a': '𐐷'}), equals('a=%F0%90%90%B7'));
    });

    test('encodes falsy values', () {
      expect(QS.encode(null), equals(''));
      expect(
        QS.encode(null, const EncodeOptions(strictNullHandling: true)),
        equals(''),
      );
      expect(QS.encode(false), equals(''));
      expect(QS.encode(0), equals(''));
    });

    test('encodes big ints', () {
      final three = BigInt.from(3);
      String encodeWithN(
        dynamic value, {
        Encoding? charset,
        Format? format,
      }) {
        final String result =
            Utils.encode(value.toString(), charset: charset ?? utf8);
        return value is BigInt ? '${result}n' : result;
      }

      expect(QS.encode(three), equals(''));
      expect(QS.encode([three]), equals('0=3'));
      expect(
        QS.encode([three], EncodeOptions(encoder: encodeWithN)),
        equals('0=3n'),
      );
      expect(QS.encode({'a': three}), equals('a=3'));
      expect(
        QS.encode(
          {'a': three},
          EncodeOptions(encoder: encodeWithN),
        ),
        equals('a=3n'),
      );
      expect(
        QS.encode(
          {
            'a': [three],
          },
          const EncodeOptions(
            encodeValuesOnly: true,
            listFormat: ListFormat.brackets,
          ),
        ),
        equals('a[]=3'),
      );
      expect(
        QS.encode(
          {
            'a': [three],
          },
          EncodeOptions(
            encodeValuesOnly: true,
            encoder: encodeWithN,
            listFormat: ListFormat.brackets,
          ),
        ),
        equals('a[]=3n'),
      );
    });

    test('adds query prefix', () {
      expect(
        QS.encode({'a': 'b'}, const EncodeOptions(addQueryPrefix: true)),
        equals('?a=b'),
      );
    });

    test('with query prefix, outputs blank string given an empty object', () {
      expect(
        QS.encode(
          <String, dynamic>{},
          const EncodeOptions(addQueryPrefix: true),
        ),
        equals(''),
      );
    });

    test('encodes nested falsy values', () {
      expect(
        QS.encode({
          'a': {
            'b': {'c': null},
          },
        }),
        equals('a%5Bb%5D%5Bc%5D='),
      );
      expect(
        QS.encode(
          {
            'a': {
              'b': {'c': null},
            },
          },
          const EncodeOptions(strictNullHandling: true),
        ),
        equals('a%5Bb%5D%5Bc%5D'),
      );
      expect(
        QS.encode({
          'a': {
            'b': {'c': false},
          },
        }),
        equals('a%5Bb%5D%5Bc%5D=false'),
      );
    });

    test('encodes a nested object', () {
      expect(
        QS.encode({
          'a': {'b': 'c'},
        }),
        equals('a%5Bb%5D=c'),
      );
      expect(
        QS.encode({
          'a': {
            'b': {
              'c': {'d': 'e'},
            },
          },
        }),
        equals('a%5Bb%5D%5Bc%5D%5Bd%5D=e'),
      );
    });

    test('encodes a nested object with dots notation', () {
      expect(
        QS.encode(
          {
            'a': {'b': 'c'},
          },
          const EncodeOptions(allowDots: true),
        ),
        equals('a.b=c'),
      );
      expect(
        QS.encode(
          {
            'a': {
              'b': {
                'c': {'d': 'e'},
              },
            },
          },
          const EncodeOptions(allowDots: true),
        ),
        equals('a.b.c.d=e'),
      );
    });

    test('encodes an array value', () {
      expect(
        QS.encode(
          {
            'a': ['b', 'c', 'd'],
          },
          const EncodeOptions(listFormat: ListFormat.indices),
        ),
        equals('a%5B0%5D=b&a%5B1%5D=c&a%5B2%5D=d'),
        reason: 'indices => indices',
      );
      expect(
        QS.encode(
          {
            'a': ['b', 'c', 'd'],
          },
          const EncodeOptions(listFormat: ListFormat.brackets),
        ),
        equals('a%5B%5D=b&a%5B%5D=c&a%5B%5D=d'),
        reason: 'brackets => brackets',
      );
      expect(
        QS.encode(
          {
            'a': ['b', 'c', 'd'],
          },
          const EncodeOptions(listFormat: ListFormat.comma),
        ),
        equals('a=b,c,d'),
        reason: 'comma => comma',
      );
      expect(
        QS.encode({
          'a': ['b', 'c', 'd'],
        }),
        equals('a%5B0%5D=b&a%5B1%5D=c&a%5B2%5D=d'),
        reason: 'default => indices',
      );
    });

    test('omits nulls when asked', () {
      expect(
        QS.encode(
          {'a': 'b', 'c': null},
          const EncodeOptions(skipNulls: true),
        ),
        equals('a=b'),
      );
    });

    test('omits nested null when asked', () {
      expect(
        QS.encode(
          {
            'a': {'b': 'c', 'd': null},
          },
          const EncodeOptions(skipNulls: true),
        ),
        equals('a%5Bb%5D=c'),
      );
    });

    test('omits array indices when asked', () {
      expect(
        QS.encode(
          {
            'a': ['b', 'c', 'd'],
          },
          const EncodeOptions(indices: false),
        ),
        equals('a=b&a=c&a=d'),
      );
    });

    group('encodes an array value with one item vs multiple items', () {
      test('non-array item', () {
        expect(
          QS.encode(
            {'a': 'c'},
            const EncodeOptions(
              encodeValuesOnly: true,
              listFormat: ListFormat.indices,
            ),
          ),
          equals('a=c'),
        );
        expect(
          QS.encode(
            {'a': 'c'},
            const EncodeOptions(
              encodeValuesOnly: true,
              listFormat: ListFormat.brackets,
            ),
          ),
          equals('a=c'),
        );
        expect(
          QS.encode(
            {'a': 'c'},
            const EncodeOptions(
              encodeValuesOnly: true,
              listFormat: ListFormat.comma,
            ),
          ),
          equals('a=c'),
        );
        expect(
          QS.encode(
            {'a': 'c'},
            const EncodeOptions(encodeValuesOnly: true),
          ),
          equals('a=c'),
        );
      });

      test('array with a single item', () {
        expect(
          QS.encode(
            {
              'a': ['c'],
            },
            const EncodeOptions(
              encodeValuesOnly: true,
              listFormat: ListFormat.indices,
            ),
          ),
          equals('a[0]=c'),
        );
        expect(
          QS.encode(
            {
              'a': ['c'],
            },
            const EncodeOptions(
              encodeValuesOnly: true,
              listFormat: ListFormat.brackets,
            ),
          ),
          equals('a[]=c'),
        );
        expect(
          QS.encode(
            {
              'a': ['c'],
            },
            const EncodeOptions(
              encodeValuesOnly: true,
              listFormat: ListFormat.comma,
            ),
          ),
          equals('a=c'),
        );
        expect(
          QS.encode(
            {
              'a': ['c'],
            },
            const EncodeOptions(
              encodeValuesOnly: true,
              listFormat: ListFormat.comma,
              commaRoundTrip: true,
            ),
          ),
          equals('a[]=c'),
        );
        expect(
          QS.encode(
            {
              'a': ['c'],
            },
            const EncodeOptions(encodeValuesOnly: true),
          ),
          equals('a[0]=c'),
        );
      });

      test('array with multiple items', () {
        expect(
          QS.encode(
            {
              'a': ['c', 'd'],
            },
            const EncodeOptions(
              encodeValuesOnly: true,
              listFormat: ListFormat.indices,
            ),
          ),
          equals('a[0]=c&a[1]=d'),
        );
        expect(
          QS.encode(
            {
              'a': ['c', 'd'],
            },
            const EncodeOptions(
              encodeValuesOnly: true,
              listFormat: ListFormat.brackets,
            ),
          ),
          equals('a[]=c&a[]=d'),
        );
        expect(
          QS.encode(
            {
              'a': ['c', 'd'],
            },
            const EncodeOptions(
              encodeValuesOnly: true,
              listFormat: ListFormat.comma,
            ),
          ),
          equals('a=c,d'),
        );
        expect(
          QS.encode(
            {
              'a': ['c', 'd'],
            },
            const EncodeOptions(encodeValuesOnly: true),
          ),
          equals('a[0]=c&a[1]=d'),
        );
      });

      test('array with multiple items with a comma inside', () {
        expect(
          QS.encode(
            {
              'a': ['c,d', 'e'],
            },
            const EncodeOptions(
              encodeValuesOnly: true,
              listFormat: ListFormat.comma,
            ),
          ),
          equals('a=c%2Cd,e'),
        );
        expect(
          QS.encode(
            {
              'a': ['c,d', 'e'],
            },
            const EncodeOptions(listFormat: ListFormat.comma),
          ),
          equals('a=c%2Cd,e'),
        );
      });
    });

    test('encodes a nested array value', () {
      expect(
        QS.encode(
          {
            'a': {
              'b': ['c', 'd'],
            },
          },
          const EncodeOptions(
            encodeValuesOnly: true,
            listFormat: ListFormat.indices,
          ),
        ),
        equals('a[b][0]=c&a[b][1]=d'),
      );
      expect(
        QS.encode(
          {
            'a': {
              'b': ['c', 'd'],
            },
          },
          const EncodeOptions(
            encodeValuesOnly: true,
            listFormat: ListFormat.brackets,
          ),
        ),
        equals('a[b][]=c&a[b][]=d'),
      );
      expect(
        QS.encode(
          {
            'a': {
              'b': ['c', 'd'],
            },
          },
          const EncodeOptions(
            encodeValuesOnly: true,
            listFormat: ListFormat.comma,
          ),
        ),
        equals('a[b]=c,d'),
      );
      expect(
        QS.encode(
          {
            'a': {
              'b': ['c', 'd'],
            },
          },
          const EncodeOptions(encodeValuesOnly: true),
        ),
        equals('a[b][0]=c&a[b][1]=d'),
      );
    });

    test('encodes comma and empty array values', () {
      expect(
        QS.encode(
          {
            'a': [',', '', 'c,d%'],
          },
          const EncodeOptions(
            encode: false,
            listFormat: ListFormat.indices,
          ),
        ),
        equals('a[0]=,&a[1]=&a[2]=c,d%'),
      );
      expect(
        QS.encode(
          {
            'a': [',', '', 'c,d%'],
          },
          const EncodeOptions(
            encode: false,
            listFormat: ListFormat.brackets,
          ),
        ),
        equals('a[]=,&a[]=&a[]=c,d%'),
      );
      expect(
        QS.encode(
          {
            'a': [',', '', 'c,d%'],
          },
          const EncodeOptions(
            encode: false,
            listFormat: ListFormat.comma,
          ),
        ),
        equals('a=,,,c,d%'),
      );
      expect(
        QS.encode(
          {
            'a': [',', '', 'c,d%'],
          },
          const EncodeOptions(
            encode: false,
            listFormat: ListFormat.repeat,
          ),
        ),
        equals('a=,&a=&a=c,d%'),
      );

      expect(
        QS.encode(
          {
            'a': [',', '', 'c,d%'],
          },
          const EncodeOptions(
            encode: true,
            encodeValuesOnly: true,
            listFormat: ListFormat.indices,
          ),
        ),
        equals('a[0]=%2C&a[1]=&a[2]=c%2Cd%25'),
      );
      expect(
        QS.encode(
          {
            'a': [',', '', 'c,d%'],
          },
          const EncodeOptions(
            encode: true,
            encodeValuesOnly: true,
            listFormat: ListFormat.brackets,
          ),
        ),
        equals('a[]=%2C&a[]=&a[]=c%2Cd%25'),
      );
      expect(
        QS.encode(
          {
            'a': [',', '', 'c,d%'],
          },
          const EncodeOptions(
            encode: true,
            encodeValuesOnly: true,
            listFormat: ListFormat.comma,
          ),
        ),
        equals('a=%2C,,c%2Cd%25'),
      );
      expect(
        QS.encode(
          {
            'a': [',', '', 'c,d%'],
          },
          const EncodeOptions(
            encode: true,
            encodeValuesOnly: true,
            listFormat: ListFormat.repeat,
          ),
        ),
        equals('a=%2C&a=&a=c%2Cd%25'),
      );

      expect(
        QS.encode(
          {
            'a': [',', '', 'c,d%'],
          },
          const EncodeOptions(
            encode: true,
            encodeValuesOnly: false,
            listFormat: ListFormat.indices,
          ),
        ),
        equals('a%5B0%5D=%2C&a%5B1%5D=&a%5B2%5D=c%2Cd%25'),
      );
      expect(
        QS.encode(
          {
            'a': [',', '', 'c,d%'],
          },
          const EncodeOptions(
            encode: true,
            encodeValuesOnly: false,
            listFormat: ListFormat.brackets,
          ),
        ),
        equals('a%5B%5D=%2C&a%5B%5D=&a%5B%5D=c%2Cd%25'),
      );
      expect(
        QS.encode(
          {
            'a': [',', '', 'c,d%'],
          },
          const EncodeOptions(
            encode: true,
            encodeValuesOnly: false,
            listFormat: ListFormat.comma,
          ),
        ),
        equals('a=%2C,,c%2Cd%25'),
      );
      expect(
        QS.encode(
          {
            'a': [',', '', 'c,d%'],
          },
          const EncodeOptions(
            encode: true,
            encodeValuesOnly: false,
            listFormat: ListFormat.repeat,
          ),
        ),
        equals('a=%2C&a=&a=c%2Cd%25'),
      );
    });

    test('encodes comma and empty non-array values', () {
      expect(
        QS.encode(
          {'a': ',', 'b': '', 'c': 'c,d%'},
          const EncodeOptions(
            encode: false,
            listFormat: ListFormat.indices,
          ),
        ),
        equals('a=,&b=&c=c,d%'),
      );
      expect(
        QS.encode(
          {'a': ',', 'b': '', 'c': 'c,d%'},
          const EncodeOptions(
            encode: false,
            listFormat: ListFormat.brackets,
          ),
        ),
        equals('a=,&b=&c=c,d%'),
      );
      expect(
        QS.encode(
          {'a': ',', 'b': '', 'c': 'c,d%'},
          const EncodeOptions(
            encode: false,
            listFormat: ListFormat.comma,
          ),
        ),
        equals('a=,&b=&c=c,d%'),
      );
      expect(
        QS.encode(
          {'a': ',', 'b': '', 'c': 'c,d%'},
          const EncodeOptions(
            encode: false,
            listFormat: ListFormat.repeat,
          ),
        ),
        equals('a=,&b=&c=c,d%'),
      );

      expect(
        QS.encode(
          {'a': ',', 'b': '', 'c': 'c,d%'},
          const EncodeOptions(
            encode: true,
            encodeValuesOnly: true,
            listFormat: ListFormat.indices,
          ),
        ),
        equals('a=%2C&b=&c=c%2Cd%25'),
      );
      expect(
        QS.encode(
          {'a': ',', 'b': '', 'c': 'c,d%'},
          const EncodeOptions(
            encode: true,
            encodeValuesOnly: true,
            listFormat: ListFormat.brackets,
          ),
        ),
        equals('a=%2C&b=&c=c%2Cd%25'),
      );
      expect(
        QS.encode(
          {'a': ',', 'b': '', 'c': 'c,d%'},
          const EncodeOptions(
            encode: true,
            encodeValuesOnly: true,
            listFormat: ListFormat.comma,
          ),
        ),
        equals('a=%2C&b=&c=c%2Cd%25'),
      );
      expect(
        QS.encode(
          {'a': ',', 'b': '', 'c': 'c,d%'},
          const EncodeOptions(
            encode: true,
            encodeValuesOnly: true,
            listFormat: ListFormat.repeat,
          ),
        ),
        equals('a=%2C&b=&c=c%2Cd%25'),
      );

      expect(
        QS.encode(
          {'a': ',', 'b': '', 'c': 'c,d%'},
          const EncodeOptions(
            encode: true,
            encodeValuesOnly: false,
            listFormat: ListFormat.indices,
          ),
        ),
        equals('a=%2C&b=&c=c%2Cd%25'),
      );
      expect(
        QS.encode(
          {'a': ',', 'b': '', 'c': 'c,d%'},
          const EncodeOptions(
            encode: true,
            encodeValuesOnly: false,
            listFormat: ListFormat.brackets,
          ),
        ),
        equals('a=%2C&b=&c=c%2Cd%25'),
      );
      expect(
        QS.encode(
          {'a': ',', 'b': '', 'c': 'c,d%'},
          const EncodeOptions(
            encode: true,
            encodeValuesOnly: false,
            listFormat: ListFormat.comma,
          ),
        ),
        equals('a=%2C&b=&c=c%2Cd%25'),
      );
      expect(
        QS.encode(
          {'a': ',', 'b': '', 'c': 'c,d%'},
          const EncodeOptions(
            encode: true,
            encodeValuesOnly: false,
            listFormat: ListFormat.repeat,
          ),
        ),
        equals('a=%2C&b=&c=c%2Cd%25'),
      );
    });

    test('encodes a nested array value with dots notation', () {
      expect(
        QS.encode(
          {
            'a': {
              'b': ['c', 'd'],
            },
          },
          const EncodeOptions(
            allowDots: true,
            encodeValuesOnly: true,
            listFormat: ListFormat.indices,
          ),
        ),
        equals('a.b[0]=c&a.b[1]=d'),
        reason: 'indices: encodes with dots + indices',
      );
      expect(
        QS.encode(
          {
            'a': {
              'b': ['c', 'd'],
            },
          },
          const EncodeOptions(
            allowDots: true,
            encodeValuesOnly: true,
            listFormat: ListFormat.brackets,
          ),
        ),
        equals('a.b[]=c&a.b[]=d'),
        reason: 'brackets: encodes with dots + brackets',
      );
      expect(
        QS.encode(
          {
            'a': {
              'b': ['c', 'd'],
            },
          },
          const EncodeOptions(
            allowDots: true,
            encodeValuesOnly: true,
            listFormat: ListFormat.comma,
          ),
        ),
        equals('a.b=c,d'),
        reason: 'comma: encodes with dots + comma',
      );
      expect(
        QS.encode(
          {
            'a': {
              'b': ['c', 'd'],
            },
          },
          const EncodeOptions(
            allowDots: true,
            encodeValuesOnly: true,
          ),
        ),
        equals('a.b[0]=c&a.b[1]=d'),
        reason: 'default: encodes with dots + indices',
      );
    });

    test('encodes an object inside an array', () {
      expect(
        QS.encode(
          {
            'a': [
              {'b': 'c'},
            ],
          },
          const EncodeOptions(listFormat: ListFormat.indices),
        ),
        equals('a%5B0%5D%5Bb%5D=c'), // a[0][b]=c
        reason: 'indices => brackets',
      );
      expect(
        QS.encode(
          {
            'a': [
              {'b': 'c'},
            ],
          },
          const EncodeOptions(listFormat: ListFormat.brackets),
        ),
        equals('a%5B%5D%5Bb%5D=c'), // a[][b]=c
        reason: 'brackets => brackets',
      );
      expect(
        QS.encode({
          'a': [
            {'b': 'c'},
          ],
        }),
        equals('a%5B0%5D%5Bb%5D=c'),
        reason: 'default => indices',
      );

      expect(
        QS.encode(
          {
            'a': [
              {
                'b': {
                  'c': [1],
                },
              }
            ],
          },
          const EncodeOptions(listFormat: ListFormat.indices),
        ),
        equals('a%5B0%5D%5Bb%5D%5Bc%5D%5B0%5D=1'),
        reason: 'indices => indices',
      );
      expect(
        QS.encode(
          {
            'a': [
              {
                'b': {
                  'c': [1],
                },
              }
            ],
          },
          const EncodeOptions(listFormat: ListFormat.brackets),
        ),
        equals('a%5B%5D%5Bb%5D%5Bc%5D%5B%5D=1'),
        reason: 'brackets => brackets',
      );
      expect(
        QS.encode({
          'a': [
            {
              'b': {
                'c': [1],
              },
            }
          ],
        }),
        equals('a%5B0%5D%5Bb%5D%5Bc%5D%5B0%5D=1'),
        reason: 'default => indices',
      );
    });

    test('encodes an array with mixed objects and primitives', () {
      expect(
        QS.encode(
          {
            'a': [
              {'b': 1},
              2,
              3,
            ],
          },
          const EncodeOptions(
            encodeValuesOnly: true,
            listFormat: ListFormat.indices,
          ),
        ),
        equals('a[0][b]=1&a[1]=2&a[2]=3'),
        reason: 'indices => indices',
      );
      expect(
        QS.encode(
          {
            'a': [
              {'b': 1},
              2,
              3,
            ],
          },
          const EncodeOptions(
            encodeValuesOnly: true,
            listFormat: ListFormat.brackets,
          ),
        ),
        equals('a[][b]=1&a[]=2&a[]=3'),
        reason: 'brackets => brackets',
      );
      expect(
        QS.encode(
          {
            'a': [
              {'b': 1},
              2,
              3,
            ],
          },
          const EncodeOptions(encodeValuesOnly: true),
        ),
        equals('a[0][b]=1&a[1]=2&a[2]=3'),
        reason: 'default => indices',
      );
    });

    test('encodes an object inside an array with dots notation', () {
      expect(
        QS.encode(
          {
            'a': [
              {'b': 'c'},
            ],
          },
          const EncodeOptions(
            allowDots: true,
            encode: false,
            listFormat: ListFormat.indices,
          ),
        ),
        equals('a[0].b=c'),
        reason: 'indices => indices',
      );
      expect(
        QS.encode(
          {
            'a': [
              {'b': 'c'},
            ],
          },
          const EncodeOptions(
            allowDots: true,
            encode: false,
            listFormat: ListFormat.brackets,
          ),
        ),
        equals('a[].b=c'),
        reason: 'brackets => brackets',
      );
      expect(
        QS.encode(
          {
            'a': [
              {'b': 'c'},
            ],
          },
          const EncodeOptions(
            allowDots: true,
            encode: false,
          ),
        ),
        equals('a[0].b=c'),
        reason: 'default => indices',
      );

      expect(
        QS.encode(
          {
            'a': [
              {
                'b': {
                  'c': [1],
                },
              }
            ],
          },
          const EncodeOptions(
            allowDots: true,
            encode: false,
            listFormat: ListFormat.indices,
          ),
        ),
        equals('a[0].b.c[0]=1'),
        reason: 'indices => indices',
      );
      expect(
        QS.encode(
          {
            'a': [
              {
                'b': {
                  'c': [1],
                },
              }
            ],
          },
          const EncodeOptions(
            allowDots: true,
            encode: false,
            listFormat: ListFormat.brackets,
          ),
        ),
        equals('a[].b.c[]=1'),
        reason: 'brackets => brackets',
      );
      expect(
        QS.encode(
          {
            'a': [
              {
                'b': {
                  'c': [1],
                },
              }
            ],
          },
          const EncodeOptions(
            allowDots: true,
            encode: false,
          ),
        ),
        equals('a[0].b.c[0]=1'),
        reason: 'default => indices',
      );
    });
  });
}
