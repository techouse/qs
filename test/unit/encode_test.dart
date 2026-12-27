// ignore_for_file: deprecated_member_use_from_same_package

import 'dart:convert' show Encoding;

import 'package:qs_dart/qs_dart.dart';
import 'package:qs_dart/src/models/undefined.dart';
import 'package:qs_dart/src/utils.dart';
import 'package:test/test.dart';

// Custom class that is neither a Map nor an Iterable
class CustomObject {
  CustomObject(this.value);

  final String value;

  String operator [](String key) {
    if (key == 'prop') return value;
    throw UnsupportedError('Only prop supported');
  }
}

void main() {
  group('encode', () {
    test('Default parameter initializations in _encode method', () {
      // This test targets lines 30-32 in encode.dart
      // We need to call QS.encode with null values for the parameters that have default initializations
      final result = QS.encode(
        {'a': 'b'},
        const EncodeOptions(
          // Force the code to use the default initializations
          listFormat: null,
          commaRoundTrip: null,
          format: Format.rfc3986,
        ),
      );
      expect(result, 'a=b');

      // Try another approach with a list to trigger the generateArrayPrefix default
      final result2 = QS.encode(
        {
          'a': ['b', 'c']
        },
        const EncodeOptions(
          // Force the code to use the default initializations
          listFormat: null,
          commaRoundTrip: null,
        ),
      );
      expect(result2, 'a%5B0%5D=b&a%5B1%5D=c');

      // Try with comma format to trigger the commaRoundTrip default
      final result3 = QS.encode(
        {
          'a': ['b', 'c']
        },
        const EncodeOptions(
          listFormat: ListFormat.comma,
          commaRoundTrip: null,
        ),
      );
      expect(result3, 'a=b,c');
    });

    test('Default DateTime serialization', () {
      // Exercise default DateTime serialization in encode.dart and encode_comma.dart
      // when calling QS.encode with a DateTime and null serializeDate
      final dateTime = DateTime.utc(2023, 1, 1);
      final result = QS.encode(
        {'date': dateTime},
        const EncodeOptions(
          encode: false,
          serializeDate:
              null, // Force the code to use the default serialization
        ),
      );
      expect(result, 'date=2023-01-01T00:00:00.000Z');

      // Try another approach with a list of DateTimes
      final result2 = QS.encode(
        {
          'dates': [dateTime, dateTime]
        },
        const EncodeOptions(
          encode: false,
          serializeDate: null,
          listFormat: ListFormat.comma,
        ),
      );
      expect(
          result2, 'dates=2023-01-01T00:00:00.000Z,2023-01-01T00:00:00.000Z');
    });

    test('serializes dates returned by filters', () {
      final date = DateTime.utc(2023, 3, 7, 9, 2, 41, 260);
      const iso = '2023-03-07T09%3A02%3A41.260Z';
      dynamic identity(dynamic prefix, dynamic value) => value;

      expect(
        QS.encode(
          {
            'a': {'b': date}
          },
          EncodeOptions(filter: identity),
        ),
        'a%5Bb%5D=$iso',
      );
      expect(
        QS.encode(
          {'a': date},
          EncodeOptions(
            filter: identity,
            serializeDate: (value) => value.millisecondsSinceEpoch.toString(),
          ),
        ),
        'a=1678179761260',
      );
      expect(
        QS.encode(
          {'a': 'x'},
          EncodeOptions(
            filter: (prefix, value) => prefix == 'a' ? date : value,
          ),
        ),
        'a=$iso',
      );
      expect(
        QS.encode(
          {'a': date},
          EncodeOptions(
            filter: (prefix, value) => value is DateTime ? 'kept' : value,
          ),
        ),
        'a=kept',
      );
      expect(
        QS.encode(
          {'a': date, 'b': 1},
          const EncodeOptions(filter: ['a']),
        ),
        'a=$iso',
      );
      expect(
        QS.encode(
          {
            'a': [date, 'x']
          },
          EncodeOptions(filter: identity, listFormat: ListFormat.comma),
        ),
        'a=$iso,x',
      );
    });

    test('filter callback can expand custom objects into maps', () {
      final customObj = CustomObject('test');

      final result = QS.encode(
        {'obj': customObj},
        EncodeOptions(
          encode: false,
          filter: (prefix, value) =>
              value is CustomObject ? {'prop': value.value} : value,
        ),
      );

      expect(result, equals('obj[prop]=test'));
    });

    test('filter iterable exercises dynamic indexer path', () {
      final result = QS.encode(
        {'u': const Undefined()},
        const EncodeOptions(
          encode: false,
          filter: ['u'],
        ),
      );

      expect(result, isEmpty);
    });

    test('encodes a query string map', () {
      expect(QS.encode({'a': 'b'}), equals('a=b'));
      expect(QS.encode({'a': 1}), equals('a=1'));
      expect(QS.encode({'a': 1, 'b': 2}), equals('a=1&b=2'));
      expect(QS.encode({'a': 'A_Z'}), equals('a=A_Z'));
      expect(QS.encode({'a': '€'}), equals('a=%E2%82%AC'));
      expect(QS.encode({'a': ''}), equals('a=%EE%80%80'));
      expect(QS.encode({'a': 'א'}), equals('a=%D7%90'));
      expect(QS.encode({'a': '𐐷'}), equals('a=%F0%90%90%B7'));
    });

    test('encodes with default parameter values', () {
      // Test with ListFormat.comma but without setting commaRoundTrip
      // This should trigger the default initialization of commaRoundTrip
      const customOptions = EncodeOptions(
        listFormat: ListFormat.comma,
        encode: false,
      );

      // This should use the default commaRoundTrip value (false)
      expect(
        QS.encode({
          'a': ['b']
        }, customOptions),
        equals('a=b'),
      );

      // Test with explicitly set commaRoundTrip to true
      final customOptionsWithCommaRoundTrip = const EncodeOptions(
        listFormat: ListFormat.comma,
        commaRoundTrip: true,
        encode: false,
      );

      // This should append [] to single-item lists
      expect(
        QS.encode({
          'a': ['b']
        }, customOptionsWithCommaRoundTrip),
        equals('a[]=b'),
      );
    });

    test('encodes a list', () {
      expect(QS.encode([1234]), equals('0=1234'));
      expect(
        QS.encode(['lorem', 1234, 'ipsum']),
        equals('0=lorem&1=1234&2=ipsum'),
      );
    });

    test('encodes falsy values', () {
      expect(QS.encode({}), equals(''));
      expect(QS.encode(null), equals(''));
      expect(
        QS.encode(null, const EncodeOptions(strictNullHandling: true)),
        equals(''),
      );
      expect(QS.encode(false), equals(''));
      expect(QS.encode(0), equals(''));
    });

    test('encodes bigints', () {
      final BigInt three = BigInt.from(3);
      String encodeWithN(dynamic value, {Encoding? charset, Format? format}) {
        final String result = Utils.encode(value, format: format);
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
        QS.encode({'a': three}, EncodeOptions(encoder: encodeWithN)),
        equals('a=3n'),
      );
      expect(
        QS.encode(
            {
              'a': [three]
            },
            const EncodeOptions(
                encodeValuesOnly: true, listFormat: ListFormat.brackets)),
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

    test(
      'encodes dot in key of map when encodeDotInKeys and allowDots is provided',
      () {
        expect(
          QS.encode(
            {
              'name.obj': {'first': 'John', 'last': 'Doe'}
            },
            const EncodeOptions(allowDots: false, encodeDotInKeys: false),
          ),
          equals('name.obj%5Bfirst%5D=John&name.obj%5Blast%5D=Doe'),
          reason: 'with allowDots false and encodeDotInKeys false',
        );

        expect(
          QS.encode(
            {
              'name.obj': {'first': 'John', 'last': 'Doe'}
            },
            const EncodeOptions(allowDots: true, encodeDotInKeys: false),
          ),
          equals('name.obj.first=John&name.obj.last=Doe'),
          reason: 'with allowDots true and encodeDotInKeys false',
        );

        expect(
          QS.encode(
            {
              'name.obj': {'first': 'John', 'last': 'Doe'}
            },
            const EncodeOptions(allowDots: false, encodeDotInKeys: true),
          ),
          equals('name%252Eobj%5Bfirst%5D=John&name%252Eobj%5Blast%5D=Doe'),
          reason: 'with allowDots false and encodeDotInKeys true',
        );

        expect(
          QS.encode(
            {
              'name.obj': {'first': 'John', 'last': 'Doe'}
            },
            const EncodeOptions(allowDots: true, encodeDotInKeys: true),
          ),
          equals('name%252Eobj.first=John&name%252Eobj.last=Doe'),
          reason: 'with allowDots true and encodeDotInKeys true',
        );

        expect(
          QS.encode(
            {
              'name.obj.subobject': {'first.godly.name': 'John', 'last': 'Doe'}
            },
            const EncodeOptions(allowDots: true, encodeDotInKeys: false),
          ),
          equals(
            'name.obj.subobject.first.godly.name=John&name.obj.subobject.last=Doe',
          ),
          reason: 'with allowDots true and encodeDotInKeys false',
        );

        expect(
          QS.encode(
            {
              'name.obj.subobject': {'first.godly.name': 'John', 'last': 'Doe'}
            },
            const EncodeOptions(allowDots: false, encodeDotInKeys: true),
          ),
          equals(
            'name%252Eobj%252Esubobject%5Bfirst.godly.name%5D=John&name%252Eobj%252Esubobject%5Blast%5D=Doe',
          ),
          reason: 'with allowDots false and encodeDotInKeys true',
        );

        expect(
          QS.encode(
            {
              'name.obj.subobject': {'first.godly.name': 'John', 'last': 'Doe'}
            },
            const EncodeOptions(allowDots: true, encodeDotInKeys: true),
          ),
          equals(
            'name%252Eobj%252Esubobject.first%252Egodly%252Ename=John&name%252Eobj%252Esubobject.last=Doe',
          ),
          reason: 'with allowDots true and encodeDotInKeys true',
        );
      },
    );

    test('encodes literal dots in top-level primitive keys', () {
      const options = EncodeOptions(encodeDotInKeys: true);
      expect(
        QS.encode({'a.b': 'c', 'd.e': 'f'}, options),
        'a%252Eb=c&d%252Ee=f',
      );
      expect(QS.encode({'a.b.c': 'x'}, options), 'a%252Eb%252Ec=x');
      expect(
        QS.encode(
          {'a.b': null},
          const EncodeOptions(
            encodeDotInKeys: true,
            strictNullHandling: true,
          ),
        ),
        'a%252Eb',
      );
      expect(
        QS.encode(
          {'a.b': 'c'},
          const EncodeOptions(allowDots: false, encodeDotInKeys: true),
        ),
        'a%252Eb=c',
      );
      expect(
        QS.encode(
          {'a.b': 'c'},
          const EncodeOptions(encodeDotInKeys: true, encode: false),
        ),
        'a%2Eb=c',
      );
      expect(
        QS.encode(
          {'a.b': 'c'},
          const EncodeOptions(encodeDotInKeys: true, encodeValuesOnly: true),
        ),
        'a%2Eb=c',
      );
    });

    test('bounds encode nesting only when depth is supplied', () {
      expect(QS.encode({'a': 'b'}, const EncodeOptions(depth: 0)), 'a=b');
      expect(
        QS.encode(
          {
            'a': {
              'b': {'c': 'd'}
            }
          },
          const EncodeOptions(depth: 2),
        ),
        'a%5Bb%5D%5Bc%5D=d',
      );
      expect(
        () => QS.encode(
          {
            'a': {
              'b': {
                'c': {'d': 'e'}
              }
            }
          },
          const EncodeOptions(depth: 2),
        ),
        throwsA(
          isA<RangeError>().having(
            (e) => e.message,
            'message',
            'Input depth exceeded depth option of 2',
          ),
        ),
      );
      expect(
        () => QS.encode(
          {
            'a': {'b': 'c'}
          },
          const EncodeOptions(depth: 0),
        ),
        throwsA(isA<RangeError>()),
      );
      expect(
        () => QS.encode({'a': 'b'}, const EncodeOptions(depth: -1)),
        throwsA(isA<RangeError>()),
      );
      expect(QS.encode({'a': 'b'}, const EncodeOptions(depth: 0.5)), 'a=b');
      expect(
        () => QS.encode(
          {
            'a': {'b': 'c'}
          },
          const EncodeOptions(depth: 0.5),
        ),
        throwsA(isA<RangeError>()),
      );
    });

    test(
      'should encode dot in key of map, and automatically set allowDots to `true` when encodeDotInKeys is true and allowDots in undefined',
      () {
        expect(
          QS.encode(
            {
              'name.obj.subobject': {
                'first.godly.name': 'John',
                'last': 'Doe',
              },
            },
            const EncodeOptions(encodeDotInKeys: true),
          ),
          equals(
            'name%252Eobj%252Esubobject.first%252Egodly%252Ename=John&name%252Eobj%252Esubobject.last=Doe',
          ),
          reason: 'with allowDots undefined and encodeDotInKeys true',
        );
      },
    );

    test(
      'should encode dot in key of map when encodeDotInKeys and allowDots is provided, and nothing else when encodeValuesOnly is provided',
      () {
        expect(
          QS.encode(
            {
              'name.obj': {
                'first': 'John',
                'last': 'Doe',
              },
            },
            const EncodeOptions(
              encodeDotInKeys: true,
              allowDots: true,
              encodeValuesOnly: true,
            ),
          ),
          equals('name%2Eobj.first=John&name%2Eobj.last=Doe'),
        );

        expect(
          QS.encode(
            {
              'name.obj.subobject': {
                'first.godly.name': 'John',
                'last': 'Doe',
              },
            },
            const EncodeOptions(
              allowDots: true,
              encodeDotInKeys: true,
              encodeValuesOnly: true,
            ),
          ),
          equals(
            'name%2Eobj%2Esubobject.first%2Egodly%2Ename=John&name%2Eobj%2Esubobject.last=Doe',
          ),
        );
      },
    );

    test('adds query prefix', () {
      expect(
        QS.encode({'a': 'b'}, const EncodeOptions(addQueryPrefix: true)),
        equals('?a=b'),
      );
    });

    test(
      'with query prefix, outputs blank string given an empty map',
      () {
        expect(
          QS.encode({}, const EncodeOptions(addQueryPrefix: true)),
          equals(''),
        );
      },
    );

    test(
      'encodes nested falsy values',
      () {
        expect(
          QS.encode({
            'a': {
              'b': {'c': null}
            }
          }),
          equals('a%5Bb%5D%5Bc%5D='),
        );

        expect(
          QS.encode(
            {
              'a': {
                'b': {'c': null}
              }
            },
            const EncodeOptions(strictNullHandling: true),
          ),
          equals('a%5Bb%5D%5Bc%5D'),
        );

        expect(
          QS.encode({
            'a': {
              'b': {'c': false}
            }
          }),
          equals('a%5Bb%5D%5Bc%5D=false'),
        );
      },
    );

    test(
      'encodes a nested map',
      () {
        expect(
          QS.encode({
            'a': {'b': 'c'}
          }),
          equals('a%5Bb%5D=c'),
        );

        expect(
          QS.encode({
            'a': {
              'b': {
                'c': {'d': 'e'}
              }
            }
          }),
          equals('a%5Bb%5D%5Bc%5D%5Bd%5D=e'),
        );
      },
    );

    test(
      'encodes a nested map with dots notation',
      () {
        expect(
          QS.encode(
            {
              'a': {'b': 'c'}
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
                  'c': {'d': 'e'}
                }
              }
            },
            const EncodeOptions(allowDots: true),
          ),
          equals('a.b.c.d=e'),
        );
      },
    );

    test(
      'encodes a list value',
      () {
        expect(
          QS.encode(
            {
              'a': ['b', 'c', 'd']
            },
            const EncodeOptions(listFormat: ListFormat.indices),
          ),
          equals('a%5B0%5D=b&a%5B1%5D=c&a%5B2%5D=d'),
        );

        expect(
          QS.encode(
            {
              'a': ['b', 'c', 'd']
            },
            const EncodeOptions(listFormat: ListFormat.brackets),
          ),
          equals('a%5B%5D=b&a%5B%5D=c&a%5B%5D=d'),
        );

        expect(
          QS.encode(
            {
              'a': ['b', 'c', 'd']
            },
            const EncodeOptions(listFormat: ListFormat.comma),
          ),
          equals('a=b,c,d'),
        );

        expect(
          QS.encode(
            {
              'a': ['b', 'c', 'd']
            },
            const EncodeOptions(
                listFormat: ListFormat.comma, commaRoundTrip: true),
          ),
          equals('a=b,c,d'),
        );

        expect(
          QS.encode({
            'a': ['b', 'c', 'd']
          }),
          equals('a%5B0%5D=b&a%5B1%5D=c&a%5B2%5D=d'),
        );
      },
    );

    test(
      'omits nulls when asked',
      () {
        expect(
          QS.encode(
              {'a': 'b', 'c': null}, const EncodeOptions(skipNulls: true)),
          equals('a=b'),
        );

        expect(
          QS.encode(
            {
              'a': {'b': 'c', 'd': null}
            },
            const EncodeOptions(skipNulls: true),
          ),
          equals('a%5Bb%5D=c'),
        );
      },
    );

    test(
      'omits list indices when asked',
      () {
        expect(
          QS.encode(
            {
              'a': ['b', 'c', 'd']
            },
            const EncodeOptions(indices: false),
          ),
          equals('a=b&a=c&a=d'),
        );
      },
    );

    test(
      'omits map key/value pair when value is empty list',
      () {
        expect(
          QS.encode({'a': [], 'b': 'zz'}),
          equals('b=zz'),
        );
      },
    );

    test(
      'should not omit map key/value pair when value is empty list and when asked',
      () {
        expect(QS.encode({'a': [], 'b': 'zz'}), equals('b=zz'));

        expect(
          QS.encode({'a': [], 'b': 'zz'},
              const EncodeOptions(allowEmptyLists: false)),
          equals('b=zz'),
        );

        expect(
          QS.encode(
              {'a': [], 'b': 'zz'}, const EncodeOptions(allowEmptyLists: true)),
          equals('a[]&b=zz'),
        );
      },
    );

    test(
      'allowEmptyLists + strictNullHandling',
      () {
        expect(
          QS.encode(
            {'testEmptyList': []},
            const EncodeOptions(
              strictNullHandling: true,
              allowEmptyLists: true,
            ),
          ),
          equals('testEmptyList[]'),
        );
      },
    );
  });
}
