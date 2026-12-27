import 'dart:convert';

import 'package:qs_dart/src/enums/decode_kind.dart';
import 'package:qs_dart/src/models/decode_options.dart';
import 'package:qs_dart/src/qs.dart';
import 'package:qs_dart/src/utils.dart';
import 'package:test/test.dart';

void main() {
  group('parameter limit', () {
    test('does not throw error when within parameter limit', () {
      expect(
        QS.decode('a=1&b=2&c=3',
            const DecodeOptions(parameterLimit: 5, throwOnLimitExceeded: true)),
        equals({'a': '1', 'b': '2', 'c': '3'}),
      );
    });

    test('throws error when parameter limit exceeded', () {
      expect(
        () => QS.decode(
          'a=1&b=2&c=3&d=4&e=5&f=6',
          const DecodeOptions(parameterLimit: 3, throwOnLimitExceeded: true),
        ),
        throwsA(isA<RangeError>()),
      );
    });

    test('silently truncates when throwOnLimitExceeded is not given', () {
      expect(
        QS.decode(
          'a=1&b=2&c=3&d=4&e=5',
          const DecodeOptions(parameterLimit: 3),
        ),
        equals({'a': '1', 'b': '2', 'c': '3'}),
      );
    });

    test('silently truncates when parameter limit exceeded without error', () {
      expect(
        QS.decode(
          'a=1&b=2&c=3&d=4&e=5',
          const DecodeOptions(parameterLimit: 3, throwOnLimitExceeded: false),
        ),
        equals({'a': '1', 'b': '2', 'c': '3'}),
      );
    });

    test('allows unlimited parameters when parameterLimit set to Infinity', () {
      expect(
        QS.decode(
          'a=1&b=2&c=3&d=4&e=5&f=6',
          const DecodeOptions(parameterLimit: double.infinity),
        ),
        equals({'a': '1', 'b': '2', 'c': '3', 'd': '4', 'e': '5', 'f': '6'}),
      );
    });

    test('allows unlimited parameters with strict limit handling', () {
      expect(
        QS.decode(
          'a=1&b=2&c=3&d=4&e=5&f=6',
          const DecodeOptions(
            parameterLimit: double.infinity,
            throwOnLimitExceeded: true,
          ),
        ),
        equals({'a': '1', 'b': '2', 'c': '3', 'd': '4', 'e': '5', 'f': '6'}),
      );
    });
  });

  group('list limit tests', () {
    test('map input root [] enforces strict list limit checks', () {
      expect(
        () => QS.decode(
          {'[]': 'a'},
          const DecodeOptions(listLimit: 0, throwOnLimitExceeded: true),
        ),
        throwsA(
          isA<RangeError>().having(
            (e) => e.message,
            'message',
            contains('List limit exceeded'),
          ),
        ),
      );
    });

    test('map input root [] enforces negative listLimit strict mode', () {
      expect(
        () => QS.decode(
          {'[]': 'a'},
          const DecodeOptions(listLimit: -1, throwOnLimitExceeded: true),
        ),
        throwsA(
          isA<RangeError>().having(
            (e) => e.message,
            'message',
            contains('List parsing is disabled'),
          ),
        ),
      );
    });

    test('duplicate scalar overflow throws in strict mode', () {
      expect(
        () => QS.decode(
          'a=1&a=2',
          const DecodeOptions(listLimit: 1, throwOnLimitExceeded: true),
        ),
        throwsRangeError,
      );
    });

    test(
      'strict list limit applies when duplicate scalar grows into a comma list',
      () {
        expect(
          () => QS.decode(
            'a=1&a=2,3',
            const DecodeOptions(
              comma: true,
              listLimit: 1,
              throwOnLimitExceeded: true,
            ),
          ),
          throwsA(isA<RangeError>()),
        );
      },
    );

    test('negative list limit does not throw for scalar values', () {
      expect(
        QS.decode(
          'a=1',
          const DecodeOptions(listLimit: -1, throwOnLimitExceeded: true),
        ),
        equals({'a': '1'}),
      );
    });

    test('negative list limit throws on first [] push in strict mode', () {
      expect(
        () => QS.decode(
          'a[]=1',
          const DecodeOptions(listLimit: -1, throwOnLimitExceeded: true),
        ),
        throwsA(isA<RangeError>()),
      );
    });

    test('does not throw error when list is within limit', () {
      expect(
        QS.decode(
          'a[]=1&a[]=2&a[]=3',
          const DecodeOptions(listLimit: 5, throwOnLimitExceeded: true),
        ),
        equals({
          'a': ['1', '2', '3']
        }),
      );
    });

    test('throws error when list limit exceeded', () {
      expect(
        () => QS.decode(
          'a[]=1&a[]=2&a[]=3&a[]=4',
          const DecodeOptions(listLimit: 3, throwOnLimitExceeded: true),
        ),
        throwsA(isA<RangeError>()),
      );
    });

    test('converts list to map if length is greater than limit', () {
      expect(
        QS.decode(
          'a[1]=1&a[2]=2&a[3]=3&a[4]=4&a[5]=5&a[6]=6',
          const DecodeOptions(listLimit: 5),
        ),
        equals({
          'a': {'1': '1', '2': '2', '3': '3', '4': '4', '5': '5', '6': '6'}
        }),
      );
    });

    test('handles list limit of zero correctly', () {
      expect(
        QS.decode(
          'a[]=1&a[]=2',
          const DecodeOptions(listLimit: 0),
        ),
        equals({
          'a': {'0': '1', '1': '2'}
        }),
      );
    });

    test('handles negative list limit correctly', () {
      expect(
        () => QS.decode(
          'a[]=1&a[]=2',
          const DecodeOptions(listLimit: -1, throwOnLimitExceeded: true),
        ),
        throwsA(isA<RangeError>()),
      );
    });

    test('applies list limit to nested lists', () {
      expect(
        () => QS.decode(
          'a[0][]=1&a[0][]=2&a[0][]=3&a[0][]=4',
          const DecodeOptions(listLimit: 3, throwOnLimitExceeded: true),
        ),
        throwsA(isA<RangeError>()),
      );
    });
  });

  group('qs 6.15.3 list limit parity', () {
    const strictOne = DecodeOptions(
      listLimit: 1,
      throwOnLimitExceeded: true,
    );

    test('throws when cumulative comma groups exceed listLimit', () {
      expect(
        () => QS.decode(
          'a=1,2,3&a=4,5,6',
          const DecodeOptions(
            comma: true,
            listLimit: 5,
            throwOnLimitExceeded: true,
          ),
        ),
        throwsRangeError,
      );
      expect(
        () => QS.decode(
          'a=v,v,v,v,v&a=v,v,v,v,v&a=v,v,v,v,v',
          const DecodeOptions(
            comma: true,
            listLimit: 5,
            throwOnLimitExceeded: true,
          ),
        ),
        throwsRangeError,
      );
    });

    test('throws when duplicate keys grow past the boundary', () {
      expect(() => QS.decode('a=x&a=y', strictOne), throwsRangeError);
      expect(() => QS.decode('a[]=x&a[]=y', strictOne), throwsRangeError);
    });

    test('throws when mixed notation grows past the boundary', () {
      expect(() => QS.decode('a=x&a[0]=y', strictOne), throwsRangeError);
      expect(() => QS.decode('a[0]=x&a=y', strictOne), throwsRangeError);
      expect(() => QS.decode('a[0]=x&a[]=y', strictOne), throwsRangeError);
    });

    test('mixed notation becomes an overflow map in non-strict mode', () {
      const options = DecodeOptions(listLimit: 1);
      const expected = {
        'a': {'0': 'x', '1': 'y'}
      };

      expect(QS.decode('a=x&a[0]=y', options), expected);
      expect(QS.decode('a[0]=x&a=y', options), expected);
      expect(QS.decode('a[0]=x&a[]=y', options), expected);
      expect(Utils.isOverflow(QS.decode('a[0]=x&a=y', options)['a']), isTrue);
    });

    test('cumulative comma groups become an overflow map in non-strict mode',
        () {
      final result = QS.decode(
        'a=1,2,3&a=4,5,6',
        const DecodeOptions(comma: true, listLimit: 5),
      );

      expect(result, {
        'a': {'0': '1', '1': '2', '2': '3', '3': '4', '4': '5', '5': '6'}
      });
      expect(Utils.isOverflow(result['a']), isTrue);
    });

    test('throws before decoding an oversized flat comma value', () {
      int decodedValues = 0;
      final options = DecodeOptions(
        comma: true,
        listLimit: 1,
        throwOnLimitExceeded: true,
        decoder: (
          String? value, {
          Encoding? charset,
          DecodeKind? kind,
        }) {
          if (kind == DecodeKind.value) decodedValues++;
          return Utils.decode(value, charset: charset);
        },
      );

      expect(() => QS.decode('a=1,2', options), throwsRangeError);
      expect(decodedValues, 0);
    });

    test('throws for oversized nested flat comma values', () {
      expect(
        () => QS.decode(
          'a[b]=1,2,3,4,5,6',
          const DecodeOptions(
            comma: true,
            listLimit: 5,
            throwOnLimitExceeded: true,
          ),
        ),
        throwsRangeError,
      );
    });

    test('keeps comma values at or below listLimit', () {
      expect(
        QS.decode(
          'a=1,2,3&a=4',
          const DecodeOptions(
            comma: true,
            listLimit: 5,
            throwOnLimitExceeded: true,
          ),
        ),
        {
          'a': ['1', '2', '3', '4']
        },
      );
      expect(
        QS.decode(
          'a=1,2,3,4,5',
          const DecodeOptions(
            comma: true,
            listLimit: 5,
            throwOnLimitExceeded: true,
          ),
        ),
        {
          'a': ['1', '2', '3', '4', '5']
        },
      );
    });

    test('counts bracketed comma groups as nested elements', () {
      expect(
        QS.decode(
          'a[]=1,2,3&a[]=4,5,6',
          const DecodeOptions(
            comma: true,
            listLimit: 5,
            throwOnLimitExceeded: true,
          ),
        ),
        {
          'a': [
            ['1', '2', '3'],
            ['4', '5', '6'],
          ]
        },
      );
      expect(
        () => QS.decode(
          'a[]=1,2,3',
          const DecodeOptions(
            comma: true,
            listLimit: 0,
            throwOnLimitExceeded: true,
          ),
        ),
        throwsRangeError,
      );
    });
  });

  group('qs 6.16.0 strict comma group limits', () {
    const strict = DecodeOptions(
      comma: true,
      listLimit: 3,
      throwOnLimitExceeded: true,
    );

    test('rejects oversized bracket-push groups before value decoding', () {
      int decodedValues = 0;
      final options = DecodeOptions(
        comma: true,
        listLimit: 3,
        throwOnLimitExceeded: true,
        decoder: (
          String? value, {
          Encoding? charset,
          DecodeKind? kind,
        }) {
          if (kind == DecodeKind.value) decodedValues++;
          return Utils.decode(value, charset: charset);
        },
      );

      expect(
        () => QS.decode('a[]=1,2,3,4', options),
        throwsA(
          isA<RangeError>().having(
            (e) => e.message,
            'message',
            'List limit exceeded. Only 3 elements allowed in a list.',
          ),
        ),
      );
      expect(decodedValues, 0);
    });

    test('checks nested bracket-push and map input', () {
      expect(() => QS.decode('a[b][]=1,2,3,4', strict), throwsRangeError);
      expect(() => QS.decode({'a': '1,2,3,4'}, strict), throwsRangeError);
    });

    test('enforces list limits on values expanded by a custom decoder', () {
      final options = DecodeOptions(
        comma: true,
        listLimit: 1,
        throwOnLimitExceeded: true,
        decoder: (value, {charset, kind}) =>
            kind == DecodeKind.value ? [value, 'expanded'] : value,
      );

      expect(() => QS.decode('a=x', options), throwsRangeError);
    });

    test('keeps in-limit groups nested and preserves lenient oversized groups',
        () {
      expect(
        QS.decode('a[]=1,2,3', strict),
        {
          'a': [
            ['1', '2', '3']
          ]
        },
      );
      expect(
        QS.decode(
          'a[]=1,2,3,4',
          const DecodeOptions(comma: true, listLimit: 3),
        ),
        {
          'a': [
            ['1', '2', '3', '4']
          ]
        },
      );
    });
  });

  group('array limit parity', () {
    test('prevents list DOS with [] notation', () {
      final List<String> values = List.filled(105, 'x');
      final String attack = 'a[]=${values.join('&a[]=')}';
      final result = QS.decode(attack, const DecodeOptions(listLimit: 100));
      final aValue = result['a'];
      expect(aValue, isA<Map<String, dynamic>>());
      expect((aValue as Map<String, dynamic>).length, 105);
      expect(Utils.isOverflow(aValue), isTrue);
    });

    test('listLimit boundary conditions', () {
      final resultAtLimit =
          QS.decode('a[]=1&a[]=2&a[]=3', const DecodeOptions(listLimit: 3));
      expect(resultAtLimit['a'], isA<List>());
      expect(resultAtLimit['a'], ['1', '2', '3']);

      final resultOverLimit = QS.decode(
        'a[]=1&a[]=2&a[]=3&a[]=4',
        const DecodeOptions(listLimit: 3),
      );
      expect(resultOverLimit['a'], isA<Map<String, dynamic>>());
      expect(resultOverLimit['a'], {
        '0': '1',
        '1': '2',
        '2': '3',
        '3': '4',
      });
      expect(Utils.isOverflow(resultOverLimit['a']), isTrue);

      final resultLimitOne =
          QS.decode('a[]=1&a[]=2', const DecodeOptions(listLimit: 1));
      expect(resultLimitOne['a'], {'0': '1', '1': '2'});
      expect(Utils.isOverflow(resultLimitOne['a']), isTrue);
    });

    test('indexed listLimit boundary conditions', () {
      expect(
        QS.decode('a[19]=a', const DecodeOptions(listLimit: 20)),
        equals({
          'a': ['a']
        }),
      );
      expect(
        QS.decode('a[20]=a', const DecodeOptions(listLimit: 20)),
        equals({
          'a': {'20': 'a'}
        }),
      );
      expect(
        QS.decode('a[0]=b', const DecodeOptions(listLimit: 0)),
        equals({
          'a': {'0': 'b'}
        }),
      );
      expect(
        QS.decode('a[0]=b', const DecodeOptions(listLimit: -1)),
        equals({
          'a': {'0': 'b'}
        }),
      );
    });

    test('indexed listLimit strict overflow throws', () {
      expect(
        () => QS.decode(
          'a[20]=a',
          const DecodeOptions(
            listLimit: 20,
            throwOnLimitExceeded: true,
          ),
        ),
        throwsA(isA<RangeError>()),
      );
      expect(
        () => QS.decode(
          'a[0]=b',
          const DecodeOptions(
            listLimit: 0,
            throwOnLimitExceeded: true,
          ),
        ),
        throwsA(isA<RangeError>()),
      );
    });

    test('comma listLimit boundary conditions', () {
      expect(
        QS.decode(
          'a=1,2,3',
          const DecodeOptions(comma: true, listLimit: 5),
        ),
        equals({
          'a': ['1', '2', '3']
        }),
      );
      expect(
        QS.decode(
          'a=1,2,3',
          const DecodeOptions(comma: true, listLimit: 3),
        ),
        equals({
          'a': ['1', '2', '3']
        }),
      );

      final result = QS.decode(
        'a=1,2,3,4',
        const DecodeOptions(comma: true, listLimit: 3),
      );
      expect(result['a'], {
        '0': '1',
        '1': '2',
        '2': '3',
        '3': '4',
      });
      expect(Utils.isOverflow(result['a']), isTrue);

      expect(
        () => QS.decode(
          'a=1,2,3,4',
          const DecodeOptions(
            comma: true,
            listLimit: 3,
            throwOnLimitExceeded: true,
          ),
        ),
        throwsA(isA<RangeError>()),
      );

      expect(
        () => QS.decode(
          'a=1,2&a=3',
          const DecodeOptions(
            comma: true,
            listLimit: 2,
            throwOnLimitExceeded: true,
          ),
        ),
        throwsA(isA<RangeError>()),
      );
    });

    test('mixed array and object notation', () {
      expect(
        QS.decode('a[]=b&a[c]=d'),
        equals({
          'a': {'0': 'b', 'c': 'd'}
        }),
      );

      expect(
        QS.decode('a[0]=b&a[c]=d'),
        equals({
          'a': {'0': 'b', 'c': 'd'}
        }),
      );

      expect(
        QS.decode('a=b&a[]=c', const DecodeOptions(listLimit: 20)),
        equals({
          'a': ['b', 'c']
        }),
      );

      expect(
        QS.decode('a[]=b&a=c', const DecodeOptions(listLimit: 20)),
        equals({
          'a': ['b', 'c']
        }),
      );

      expect(
        QS.decode('a=b&a[0]=c', const DecodeOptions(listLimit: 20)),
        equals({
          'a': ['b', 'c']
        }),
      );

      expect(
        QS.decode('a=b&a=c&a=d', const DecodeOptions(listLimit: 20)),
        equals({
          'a': ['b', 'c', 'd']
        }),
      );

      expect(
        QS.decode('a=b&a=c&a=d', const DecodeOptions(listLimit: 2)),
        equals({
          'a': {'0': 'b', '1': 'c', '2': 'd'}
        }),
      );
    });

    test('mixed [] and [0] under tight listLimit', () {
      // Note: overflow tagging is order-dependent in Node qs; we mirror that.
      final resultZero =
          QS.decode('a[]=b&a[0]=c', const DecodeOptions(listLimit: 0));
      expect(resultZero['a'], isA<Map<String, dynamic>>());
      expect(resultZero['a'], {'0': 'b', '1': 'c'});
      expect(Utils.isOverflow(resultZero['a']), isTrue);

      final resultOne =
          QS.decode('a[]=b&a[0]=c', const DecodeOptions(listLimit: 1));
      expect(resultOne['a'], {'0': 'b', '1': 'c'});
      expect(Utils.isOverflow(resultOne['a']), isTrue);
    });

    test('mixed [0] and [] under tight listLimit', () {
      final resultZero =
          QS.decode('a[0]=b&a[]=c', const DecodeOptions(listLimit: 0));
      expect(resultZero['a'], isA<Map<String, dynamic>>());
      expect(resultZero['a'], {'0': 'b', '1': 'c'});
      expect(Utils.isOverflow(resultZero['a']), isTrue);

      final resultOne =
          QS.decode('a[0]=b&a[]=c', const DecodeOptions(listLimit: 1));
      expect(resultOne['a'], {'0': 'b', '1': 'c'});
      expect(Utils.isOverflow(resultOne['a']), isTrue);
    });

    test('mixed notation produces consistent overflow results', () {
      const expected = {
        'a': {'0': 'b', '1': 'c', '2': 'd'}
      };

      expect(
        QS.decode('a[]=b&a[1]=c&a=d', const DecodeOptions(listLimit: -1)),
        equals(expected),
      );
      expect(
        QS.decode('a[]=b&a[1]=c&a=d', const DecodeOptions(listLimit: 0)),
        equals(expected),
      );
      expect(
        QS.decode('a[]=b&a[1]=c&a=d', const DecodeOptions(listLimit: 1)),
        equals(expected),
      );
    });
  });
}
