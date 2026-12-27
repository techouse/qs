import 'dart:convert' show latin1, utf8;

import 'package:qs_dart/qs_dart.dart';
import 'package:qs_dart/src/models/undefined.dart';
import 'package:test/test.dart';

import '../fixtures/data/empty_test_cases.dart';
import '../fixtures/dummy_enum.dart';
import '../support/byte_buffer.dart';

void main() {
  group('encode', () {
    test(
      'encodes an empty value',
      () {
        expect(
          QS.encode({'a': ''}),
          equals('a='),
        );

        expect(
          QS.encode({'a': null}, const EncodeOptions(strictNullHandling: true)),
          equals('a'),
        );

        expect(
          QS.encode({'a': '', 'b': ''}),
          equals('a=&b='),
        );

        expect(
          QS.encode(
            {'a': null, 'b': ''},
            const EncodeOptions(strictNullHandling: true),
          ),
          equals('a&b='),
        );

        expect(
          QS.encode({
            'a': {'b': ''}
          }),
          equals('a%5Bb%5D='),
        );

        expect(
          QS.encode(
            {
              'a': {'b': null}
            },
            const EncodeOptions(strictNullHandling: true),
          ),
          equals('a%5Bb%5D'),
        );

        expect(
          QS.encode(
            {
              'a': {'b': null}
            },
            const EncodeOptions(strictNullHandling: false),
          ),
          equals('a%5Bb%5D='),
        );
      },
    );

    group('encodes an empty list in different listFormat', () {
      test('default parameters', () {
        expect(
          QS.encode(
            {
              'a': [],
              'b': [null],
              'c': 'c'
            },
            const EncodeOptions(encode: false),
          ),
          equals('b[0]=&c=c'),
        );
      });

      test('listFormat default', () {
        expect(
          QS.encode(
            {
              'a': [],
              'b': [null],
              'c': 'c'
            },
            const EncodeOptions(encode: false, listFormat: ListFormat.indices),
          ),
          equals('b[0]=&c=c'),
        );

        expect(
          QS.encode(
            {
              'a': [],
              'b': [null],
              'c': 'c'
            },
            const EncodeOptions(encode: false, listFormat: ListFormat.brackets),
          ),
          equals('b[]=&c=c'),
        );

        expect(
          QS.encode(
            {
              'a': [],
              'b': [null],
              'c': 'c'
            },
            const EncodeOptions(encode: false, listFormat: ListFormat.repeat),
          ),
          equals('b=&c=c'),
        );

        expect(
          QS.encode(
            {
              'a': [],
              'b': [null],
              'c': 'c'
            },
            const EncodeOptions(encode: false, listFormat: ListFormat.comma),
          ),
          equals('b=&c=c'),
        );

        expect(
          QS.encode(
            {
              'a': [],
              'b': [null],
              'c': 'c'
            },
            const EncodeOptions(
              encode: false,
              listFormat: ListFormat.comma,
              commaRoundTrip: true,
            ),
          ),
          equals('b[]=&c=c'),
        );
      });

      test('with strictNullHandling', () {
        expect(
          QS.encode(
            {
              'a': [],
              'b': [null],
              'c': 'c'
            },
            const EncodeOptions(
              encode: false,
              listFormat: ListFormat.brackets,
              strictNullHandling: true,
            ),
          ),
          equals('b[]&c=c'),
        );

        expect(
          QS.encode(
            {
              'a': [],
              'b': [null],
              'c': 'c'
            },
            const EncodeOptions(
              encode: false,
              listFormat: ListFormat.repeat,
              strictNullHandling: true,
            ),
          ),
          equals('b&c=c'),
        );

        expect(
          QS.encode(
            {
              'a': [],
              'b': [null],
              'c': 'c'
            },
            const EncodeOptions(
              encode: false,
              listFormat: ListFormat.comma,
              strictNullHandling: true,
            ),
          ),
          equals('b&c=c'),
        );

        expect(
          QS.encode(
            {
              'a': [],
              'b': [null],
              'c': 'c'
            },
            const EncodeOptions(
              encode: false,
              listFormat: ListFormat.comma,
              strictNullHandling: true,
              commaRoundTrip: true,
            ),
          ),
          equals('b[]&c=c'),
        );
      });

      test('with skipNulls', () {
        expect(
          QS.encode(
            {
              'a': [],
              'b': [null],
              'c': 'c'
            },
            const EncodeOptions(
              encode: false,
              listFormat: ListFormat.indices,
              skipNulls: true,
            ),
          ),
          equals('c=c'),
        );

        expect(
          QS.encode(
            {
              'a': [],
              'b': [null],
              'c': 'c'
            },
            const EncodeOptions(
              encode: false,
              listFormat: ListFormat.brackets,
              skipNulls: true,
            ),
          ),
          equals('c=c'),
        );

        expect(
          QS.encode(
            {
              'a': [],
              'b': [null],
              'c': 'c'
            },
            const EncodeOptions(
              encode: false,
              listFormat: ListFormat.repeat,
              skipNulls: true,
            ),
          ),
          equals('c=c'),
        );

        expect(
          QS.encode(
            {
              'a': [],
              'b': [null],
              'c': 'c'
            },
            const EncodeOptions(
              encode: false,
              listFormat: ListFormat.comma,
              skipNulls: true,
            ),
          ),
          equals('c=c'),
        );
      });
    });

    test(
      'encodes a null map',
      () {
        final Map<String, dynamic> obj = {};
        obj['a'] = 'b';
        expect(QS.encode(obj), equals('a=b'));
      },
    );

    test(
      'returns an empty string for invalid input',
      () {
        expect(QS.encode(null), equals(''));
        expect(QS.encode(false), equals(''));
        expect(QS.encode(''), equals(''));
      },
    );

    test(
      'encodes a map with a null map as a child',
      () {
        final Map<String, dynamic> obj = {
          'a': {},
        };
        obj['a']['b'] = 'c';
        expect(QS.encode(obj), equals('a%5Bb%5D=c'));
      },
    );

    test(
      'url encodes values',
      () {
        expect(QS.encode({'a': 'b c'}), equals('a=b%20c'));
      },
    );

    test(
      'encodes a date',
      () {
        final DateTime now = DateTime.now();
        final String str = 'a=${Uri.encodeComponent(now.toIso8601String())}';
        expect(QS.encode({'a': now}), equals(str));
      },
    );

    test(
      'encodes the weird map from qs',
      () {
        expect(
          QS.encode({'my weird field': '~q1!2"\'w\$5&7/z8)?'}),
          equals('my%20weird%20field=~q1%212%22%27w%245%267%2Fz8%29%3F'),
        );
      },
    );

    test(
      'encodes boolean values',
      () {
        expect(QS.encode({'a': true}), equals('a=true'));
        expect(
          QS.encode({
            'a': {'b': true}
          }),
          equals('a%5Bb%5D=true'),
        );
        expect(QS.encode({'b': false}), equals('b=false'));
        expect(
          QS.encode({
            'b': {'c': false}
          }),
          equals('b%5Bc%5D=false'),
        );
      },
    );

    test(
      'encodes buffer values',
      () {
        expect(
          QS.encode({'a': byteBufferFrom(utf8.encode('test'))}),
          equals('a=test'),
        );
        expect(
          QS.encode({
            'a': {'b': byteBufferFrom(utf8.encode('test'))}
          }),
          equals('a%5Bb%5D=test'),
        );
      },
    );

    test(
      'encodes a map using an alternative delimiter',
      () {
        expect(
          QS.encode(
            {'a': 'b', 'c': 'd'},
            const EncodeOptions(delimiter: ';'),
          ),
          equals('a=b;c=d'),
        );
      },
    );
  });

  group('encodes empty keys', () {
    for (Map<String, dynamic> element in emptyTestCases) {
      test(
        'encodes a map with empty string key with ${element['input']}',
        () {
          expect(
            QS.encode(
              element['withEmptyKeys'],
              const EncodeOptions(
                  encode: false, listFormat: ListFormat.indices),
            ),
            equals(element['stringifyOutput']['indices']),
            reason: 'test case: ${element['input']}, indices',
          );

          expect(
            QS.encode(
              element['withEmptyKeys'],
              const EncodeOptions(
                  encode: false, listFormat: ListFormat.brackets),
            ),
            equals(element['stringifyOutput']['brackets']),
            reason: 'test case: ${element['input']}, brackets',
          );

          expect(
            QS.encode(
              element['withEmptyKeys'],
              const EncodeOptions(encode: false, listFormat: ListFormat.repeat),
            ),
            equals(element['stringifyOutput']['repeat']),
            reason: 'test case: ${element['input']}, repeat',
          );
        },
      );
    }

    test('edge case with map/lists', () {
      expect(
        QS.encode(
          {
            '': {
              '': [2, 3]
            }
          },
          const EncodeOptions(encode: false),
        ),
        equals('[][0]=2&[][1]=3'),
      );

      expect(
        QS.encode(
          {
            '': {
              '': [2, 3],
              'a': 2
            }
          },
          const EncodeOptions(encode: false),
        ),
        equals('[][0]=2&[][1]=3&[a]=2'),
      );

      expect(
        QS.encode(
          {
            '': {
              '': [2, 3]
            }
          },
          const EncodeOptions(encode: false, listFormat: ListFormat.indices),
        ),
        equals('[][0]=2&[][1]=3'),
      );

      expect(
        QS.encode(
          {
            '': {
              '': [2, 3],
              'a': 2
            }
          },
          const EncodeOptions(encode: false, listFormat: ListFormat.indices),
        ),
        equals('[][0]=2&[][1]=3&[a]=2'),
      );
    });

    test('encodes non-String keys', () {
      expect(
        QS.encode(
          {
            'a': 'b',
            'false': {},
          },
          const EncodeOptions(
            filter: ['a', false, null],
            allowDots: true,
            encodeDotInKeys: true,
          ),
        ),
        equals('a=b'),
      );

      expect(
        QS.encode(
          {
            'a': 'b',
            'null': 'x',
            'c': 'd',
          },
          const EncodeOptions(filter: ['a', null, 'c']),
        ),
        equals('a=b&c=d'),
      );
    });
  });

  group('encode non-Strings', () {
    test('encodes a null value', () {
      expect(QS.encode({'a': null}), equals('a='));
    });

    test('encodes a boolean value', () {
      expect(QS.encode({'a': true}), equals('a=true'));
      expect(QS.encode({'a': false}), equals('a=false'));
    });

    test('encodes a number value', () {
      expect(QS.encode({'a': 0}), equals('a=0'));
      expect(QS.encode({'a': 1}), equals('a=1'));
      expect(QS.encode({'a': 1.1}), equals('a=1.1'));
    });

    test('encodes a buffer value', () {
      expect(
        QS.encode({'a': byteBufferFrom(utf8.encode('test'))}),
        equals('a=test'),
      );
    });

    test('encodes a buffer value without encoding', () {
      expect(
        QS.encode(
          {'a': byteBufferFrom(latin1.encode('ä'))},
          const EncodeOptions(encode: false, charset: latin1),
        ),
        equals('a=ä'),
      );
    });

    test('encodes a date value', () {
      final DateTime now = DateTime.now();
      final String str = 'a=${Uri.encodeComponent(now.toIso8601String())}';
      expect(QS.encode({'a': now}), equals(str));
    });

    test('encodes a Duration', () {
      final Duration duration = const Duration(
          days: 1,
          hours: 2,
          minutes: 3,
          seconds: 4,
          milliseconds: 5,
          microseconds: 6);
      final String str = 'a=${Uri.encodeComponent(duration.toString())}';
      expect(QS.encode({'a': duration}), equals(str));
    });

    test(
      'encodes a BigInt',
      () {
        final BigInt bigInt = BigInt.from(1234567890123456);
        final String str = 'a=${Uri.encodeComponent(bigInt.toString())}';
        expect(QS.encode({'a': bigInt}), equals(str));
      },
    );

    test('encodes a list value', () {
      expect(
          QS.encode({
            'a': [1, 2, 3]
          }),
          equals('a%5B0%5D=1&a%5B1%5D=2&a%5B2%5D=3'));
    });

    test('encodes a map value', () {
      expect(
          QS.encode({
            'a': {'b': 'c'}
          }),
          equals('a%5Bb%5D=c'));
    });

    test('encodes a Uri', () {
      expect(
        QS.encode({'a': Uri.parse('https://example.com?foo=bar&baz=qux')}),
        equals('a=https%3A%2F%2Fexample.com%3Ffoo%3Dbar%26baz%3Dqux'),
      );
    });

    test('encodes a map with a null map as a child', () {
      final Map<String, dynamic> obj = {
        'a': {},
      };
      obj['a']['b'] = 'c';
      expect(QS.encode(obj), equals('a%5Bb%5D=c'));
    });

    test('encodes a map with an enum as a child', () {
      final Map<String, dynamic> obj = {
        'a': DummyEnum.lorem,
        'b': 'foo',
        'c': 1,
        'd': 1.234,
        'e': true,
      };
      expect(
        QS.encode(obj),
        equals('a=lorem&b=foo&c=1&d=1.234&e=true'),
      );
    });

    // does not encode
    // Symbol
    test('does not encode a Symbol', () {
      expect(QS.encode({'a': #a}), equals(''));
    });

    // Record
    test('does not encode a Record', () {
      expect(QS.encode({'a': ('b', 'c')}), equals(''));

      ({int a, String b}) rec = (a: 1, b: 'a');
      expect(QS.encode({'a': rec}), equals(''));
    });

    // Future
    test('does not encode a Future', () {
      expect(QS.encode({'a': Future.value('b')}), equals(''));
    });

    // Undefined
    test('does not encode a Undefined', () {
      expect(QS.encode({'a': const Undefined()}), equals(''));
    });
  });
}
