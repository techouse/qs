import 'dart:convert';

import 'package:qs_dart/src/enums/decode_kind.dart';
import 'package:qs_dart/src/models/decode_options.dart';
import 'package:qs_dart/src/qs.dart';
import 'package:test/test.dart';

import '../fixtures/data/empty_test_cases.dart';

void main() {
  test('drops an empty key of a Map input', () {
    expect(QS.decode(<String, dynamic>{'': '1'}), <String, dynamic>{});
    expect(
      QS.decode(<String, dynamic>{
        'a': '1',
        '': <String>['2'],
      }),
      {'a': '1'},
    );
  });

  group('decode', () {
    test('throws ArgumentError when parameter limit is not positive', () {
      expect(
        () => QS.decode(
          'a=b&c=d',
          DecodeOptions(parameterLimit: 0),
        ),
        throwsA(anyOf(
          isA<ArgumentError>(),
          isA<AssertionError>(),
        )),
      );
    });

    test('Nested list handling preserves nested lists and compaction behaviour',
        () {
      // Exercise the _parseObject branch that handles nested lists and parent indices.
      // Create scenarios where `val` is a List and verify index-based insertion/compaction.

      // First, create a list with a nested list at index 0
      final list = [
        ['nested']
      ];

      // Convert to a query string
      final queryString = QS.encode({'a': list});

      // Now decode it back, which should exercise the code path we're targeting
      final result = QS.decode(queryString);

      // Verify the result
      expect(result, {
        'a': [
          ['nested']
        ]
      });

      // Try another approach with a more complex structure
      // This creates a query string like 'a[0][0]=value'
      final result2 = QS.decode(
        'a[0][0]=value',
        const DecodeOptions(depth: 5),
      );

      // This should create a nested list structure
      expect(result2, {
        'a': [
          ['value']
        ]
      });

      // Try a more complex approach that should trigger the specific code path
      // First, create a query string that will create a list with a specific index
      final queryString3 = 'a[0][]=first&a[0][]=second';

      // Now decode it, which should create a list with a nested list
      final result3 = QS.decode(queryString3);

      // Verify the result
      expect(result3, {
        'a': [
          ['first', 'second']
        ]
      });

      // Now try to add to the existing list
      final queryString4 = 'a[0][2]=third';

      // Decode it separately; ensure compaction yields only the provided element
      final result4 = QS.decode(queryString4);

      // Verify the result
      expect(result4, {
        'a': [
          ['third']
        ]
      });
    });
    test('throws an ArgumentError if the input is not a String or a Map', () {
      expect(() => QS.decode(123), throwsArgumentError);
    });

    test('parses a simple string', () {
      expect(QS.decode('0=foo'), equals({'0': 'foo'}));
      expect(QS.decode('foo=c++'), equals({'foo': 'c  '}));
      expect(
        QS.decode('a[>=]=23'),
        equals({
          'a': {'>=': '23'}
        }),
      );
      expect(
        QS.decode('a[<=>]==23'),
        equals({
          'a': {'<=>': '=23'}
        }),
      );
      expect(
        QS.decode('a[==]=23'),
        equals({
          'a': {'==': '23'}
        }),
      );
      expect(
        QS.decode(
          'foo',
          const DecodeOptions(strictNullHandling: true),
        ),
        equals({'foo': null}),
      );
      expect(QS.decode('foo'), equals({'foo': ''}));
      expect(QS.decode('foo='), equals({'foo': ''}));
      expect(QS.decode('foo=bar'), equals({'foo': 'bar'}));
      expect(QS.decode(' foo = bar = baz '), equals({' foo ': ' bar = baz '}));
      expect(QS.decode('foo=bar=baz'), equals({'foo': 'bar=baz'}));
      expect(
        QS.decode('foo=bar&bar=baz'),
        equals({'foo': 'bar', 'bar': 'baz'}),
      );
      expect(
        QS.decode('foo2=bar2&baz2='),
        equals({'foo2': 'bar2', 'baz2': ''}),
      );
      expect(
        QS.decode('foo=bar&baz', const DecodeOptions(strictNullHandling: true)),
        equals({'foo': 'bar', 'baz': null}),
      );
      expect(
        QS.decode('foo=bar&baz'),
        equals({'foo': 'bar', 'baz': ''}),
      );
      expect(
        QS.decode('cht=p3&chd=t:60,40&chs=250x100&chl=Hello|World'),
        equals({
          'cht': 'p3',
          'chd': 't:60,40',
          'chs': '250x100',
          'chl': 'Hello|World'
        }),
      );
    });

    test('preserves flat query behavior for non-structured keys', () {
      expect(
        QS.decode('k0=v0&k1=v1&k2=v2'),
        equals({'k0': 'v0', 'k1': 'v1', 'k2': 'v2'}),
      );
    });

    test('preserves flat query behavior with comma and duplicate keys', () {
      expect(
        QS.decode('a=1,2&a=3', const DecodeOptions(comma: true)),
        equals({
          'a': ['1', '2', '3']
        }),
      );
    });

    test('preserves flat query behavior with charset sentinel enabled', () {
      expect(
        QS.decode(
          'utf8=%E2%9C%93&k0=v0&k1=v1',
          const DecodeOptions(charsetSentinel: true, charset: latin1),
        ),
        equals({'k0': 'v0', 'k1': 'v1'}),
      );
    });

    test('preserves mixed flat and structured key merge behavior', () {
      expect(
        QS.decode('a=1&a[b]=2'),
        equals({
          'a': [
            '1',
            {'b': '2'}
          ]
        }),
      );
      expect(
        QS.decode('a[b]=2&a=1'),
        equals({
          'a': [
            {'b': '2'},
            '1',
          ]
        }),
      );
    });

    test('ignores empty segments and preserves empty key behavior', () {
      expect(QS.decode('a=b&&c=d'), equals({'a': 'b', 'c': 'd'}));
      expect(QS.decode('a=b&'), equals({'a': 'b'}));
      expect(QS.decode('=a'), equals(<String, dynamic>{}));
      expect(QS.decode('a=b&=c&d=e'), equals({'a': 'b', 'd': 'e'}));
    });

    test('throws when delimiter is an empty string', () {
      expect(
        () => QS.decode('a=b&c=d', const DecodeOptions(delimiter: '')),
        throwsArgumentError,
      );
    });

    test('parameter limit counts only non-empty segments', () {
      expect(
        QS.decode(
          'a=1&&b=2',
          const DecodeOptions(parameterLimit: 2, throwOnLimitExceeded: true),
        ),
        equals({'a': '1', 'b': '2'}),
      );
      expect(
        () => QS.decode(
          'a=1&&b=2&&c=3',
          const DecodeOptions(parameterLimit: 2, throwOnLimitExceeded: true),
        ),
        throwsA(isA<RangeError>()),
      );
    });

    test('comma strict mode with negative listLimit throws disabled message',
        () {
      expect(
        () => QS.decode(
          'a=1,2',
          const DecodeOptions(
            comma: true,
            listLimit: -1,
            throwOnLimitExceeded: true,
          ),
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

    test('structured root detection handles mixed-case encoded dots in one key',
        () {
      expect(
        QS.decode(
          'a%2Eb%2ec=1',
          const DecodeOptions(allowDots: true, decodeDotInKeys: false),
        ),
        equals({
          'a': {
            'b': {'c': '1'}
          }
        }),
      );
    });

    test(
      'structured root detection scans both %2E and %2e when keys stay encoded',
      () {
        final options = DecodeOptions(
          allowDots: true,
          decoder: (String? value, {Encoding? charset, DecodeKind? kind}) =>
              value,
        );

        expect(
          QS.decode('a%2Eb%2ec=1&a=2', options),
          equals({
            'a%2Eb%2ec': '1',
            'a': '2',
          }),
        );
      },
    );

    test('comma: false', () {
      expect(
        QS.decode('a[]=b&a[]=c'),
        equals({
          'a': ['b', 'c']
        }),
      );
      expect(
        QS.decode('a[0]=b&a[1]=c'),
        equals({
          'a': ['b', 'c']
        }),
      );
      expect(QS.decode('a=b,c'), equals({'a': 'b,c'}));
      expect(
        QS.decode('a=b&a=c'),
        equals({
          'a': ['b', 'c']
        }),
      );
    });

    test('comma: true', () {
      expect(
        QS.decode('a[]=b&a[]=c', const DecodeOptions(comma: true)),
        equals({
          'a': ['b', 'c']
        }),
      );
      expect(
        QS.decode('a[0]=b&a[1]=c', const DecodeOptions(comma: true)),
        equals({
          'a': ['b', 'c']
        }),
      );
      expect(
        QS.decode('a=b,c', const DecodeOptions(comma: true)),
        equals({
          'a': ['b', 'c']
        }),
      );
      expect(
        QS.decode('a=b&a=c', const DecodeOptions(comma: true)),
        equals({
          'a': ['b', 'c']
        }),
      );
    });

    test('comma: true with list limit exceeded throws error', () {
      expect(
        () => QS.decode(
          'a=b,c,d,e,f',
          const DecodeOptions(
            comma: true,
            throwOnLimitExceeded: true,
            listLimit: 3,
          ),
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

    test('allows enabling dot notation', () {
      expect(QS.decode('a.b=c'), equals({'a.b': 'c'}));
      expect(
        QS.decode('a.b=c', const DecodeOptions(allowDots: true)),
        equals({
          'a': {'b': 'c'}
        }),
      );
    });

    test('decode dot keys correctly', () {
      expect(
        QS.decode(
          'name%252Eobj.first=John&name%252Eobj.last=Doe',
          const DecodeOptions(allowDots: false, decodeDotInKeys: false),
        ),
        equals({'name%2Eobj.first': 'John', 'name%2Eobj.last': 'Doe'}),
      );
      expect(
        QS.decode(
          'name.obj.first=John&name.obj.last=Doe',
          const DecodeOptions(allowDots: true, decodeDotInKeys: false),
        ),
        equals({
          'name': {
            'obj': {'first': 'John', 'last': 'Doe'}
          }
        }),
      );
      expect(
        QS.decode(
          'name%252Eobj.first=John&name%252Eobj.last=Doe',
          const DecodeOptions(allowDots: true, decodeDotInKeys: false),
        ),
        equals({
          'name%2Eobj': {'first': 'John', 'last': 'Doe'}
        }),
      );
      expect(
        QS.decode(
          'name%252Eobj.first=John&name%252Eobj.last=Doe',
          const DecodeOptions(allowDots: true, decodeDotInKeys: true),
        ),
        equals({
          'name.obj': {'first': 'John', 'last': 'Doe'}
        }),
      );

      expect(
        QS.decode(
          'name%252Eobj%252Esubobject.first%252Egodly%252Ename=John&name%252Eobj%252Esubobject.last=Doe',
          const DecodeOptions(allowDots: false, decodeDotInKeys: false),
        ),
        equals({
          'name%2Eobj%2Esubobject.first%2Egodly%2Ename': 'John',
          'name%2Eobj%2Esubobject.last': 'Doe'
        }),
      );
      expect(
        QS.decode(
          'name.obj.subobject.first.godly.name=John&name.obj.subobject.last=Doe',
          const DecodeOptions(allowDots: true, decodeDotInKeys: false),
        ),
        equals({
          'name': {
            'obj': {
              'subobject': {
                'first': {
                  'godly': {'name': 'John'}
                },
                'last': 'Doe'
              }
            }
          }
        }),
      );
      expect(
        QS.decode(
          'name%252Eobj%252Esubobject.first%252Egodly%252Ename=John&name%252Eobj%252Esubobject.last=Doe',
          const DecodeOptions(allowDots: true, decodeDotInKeys: true),
        ),
        equals({
          'name.obj.subobject': {'first.godly.name': 'John', 'last': 'Doe'}
        }),
      );
      expect(
        QS.decode('name%252Eobj.first=John&name%252Eobj.last=Doe'),
        equals({'name%2Eobj.first': 'John', 'name%2Eobj.last': 'Doe'}),
      );
      expect(
        QS.decode(
          'name%252Eobj.first=John&name%252Eobj.last=Doe',
          const DecodeOptions(decodeDotInKeys: false),
        ),
        equals({'name%2Eobj.first': 'John', 'name%2Eobj.last': 'Doe'}),
      );
      expect(
        QS.decode(
          'name%252Eobj.first=John&name%252Eobj.last=Doe',
          const DecodeOptions(decodeDotInKeys: true),
        ),
        equals({
          'name.obj': {'first': 'John', 'last': 'Doe'}
        }),
      );
    });

    test(
        'should decode dot in key of map, and allow enabling dot notation when decodeDotInKeys is set to true and allowDots is undefined',
        () {
      expect(
        QS.decode(
          'name%252Eobj%252Esubobject.first%252Egodly%252Ename=John&name%252Eobj%252Esubobject.last=Doe',
          const DecodeOptions(decodeDotInKeys: true),
        ),
        equals({
          'name.obj.subobject': {'first.godly.name': 'John', 'last': 'Doe'}
        }),
      );
    });

    test('allows empty lists in obj values', () {
      expect(
        QS.decode('foo[]&bar=baz', const DecodeOptions(allowEmptyLists: true)),
        equals({'foo': [], 'bar': 'baz'}),
      );
      expect(
        QS.decode('foo[]&bar=baz', const DecodeOptions(allowEmptyLists: false)),
        equals({
          'foo': [''],
          'bar': 'baz'
        }),
      );
    });

    test(
      'allowEmptyLists + strictNullHandling',
      () {
        expect(
          QS.decode(
            'testEmptyList[]',
            const DecodeOptions(
              strictNullHandling: true,
              allowEmptyLists: true,
            ),
          ),
          equals({'testEmptyList': []}),
        );
      },
    );

    test('parses a single nested string', () {
      expect(
        QS.decode('a[b]=c'),
        equals({
          'a': {'b': 'c'}
        }),
      );
    });

    test('parses a double nested string', () {
      expect(
        QS.decode('a[b][c]=d'),
        equals({
          'a': {
            'b': {'c': 'd'}
          }
        }),
      );
    });

    test('defaults to a depth of 5', () {
      expect(
        QS.decode('a[b][c][d][e][f][g][h]=i'),
        equals({
          'a': {
            'b': {
              'c': {
                'd': {
                  'e': {
                    'f': {'[g][h]': 'i'}
                  }
                }
              }
            }
          }
        }),
      );
    });

    test('only parses one level when depth = 1', () {
      expect(
        QS.decode('a[b][c]=d', const DecodeOptions(depth: 1)),
        equals({
          'a': {
            'b': {'[c]': 'd'}
          }
        }),
      );
      expect(
        QS.decode('a[b][c][d]=e', const DecodeOptions(depth: 1)),
        equals({
          'a': {
            'b': {'[c][d]': 'e'}
          }
        }),
      );
    });

    test('uses original key when depth = 0', () {
      expect(
        QS.decode('a[0]=b&a[1]=c', const DecodeOptions(depth: 0)),
        equals({'a[0]': 'b', 'a[1]': 'c'}),
      );
      expect(
        QS.decode(
          'a[0][0]=b&a[0][1]=c&a[1]=d&e=2',
          const DecodeOptions(depth: 0),
        ),
        equals({
          'a[0][0]': 'b',
          'a[0][1]': 'c',
          'a[1]': 'd',
          'e': '2',
        }),
      );
    });

    group('unbalanced bracket keys', () {
      final cases = <(String, DecodeOptions, Map<String, dynamic>)>[
        (
          'a[bc=v',
          const DecodeOptions(),
          {
            'a': {'[bc': 'v'}
          }
        ),
        (
          'a[=v',
          const DecodeOptions(),
          {
            'a': {'[': 'v'}
          }
        ),
        (
          'a[b][c=v',
          const DecodeOptions(),
          {
            'a': {
              'b': {'[c': 'v'}
            }
          },
        ),
        (
          'a[b]c[d=v',
          const DecodeOptions(),
          {
            'a': {
              'b': {'[d': 'v'}
            }
          },
        ),
        (
          'filters[customtags:Env: Prod=v',
          const DecodeOptions(),
          {
            'filters': {'[customtags:Env: Prod': 'v'}
          },
        ),
        (
          '][a=v',
          const DecodeOptions(),
          {
            ']': {'[a': 'v'}
          }
        ),
        (
          'a][b=v',
          const DecodeOptions(),
          {
            'a]': {'[b': 'v'}
          }
        ),
        (
          'a[b[c=v',
          const DecodeOptions(),
          {
            'a': {'[b[c': 'v'}
          }
        ),
        (
          'a[b[c]=v',
          const DecodeOptions(),
          {
            'a': {'[b[c]': 'v'}
          }
        ),
        (
          'a[b][c[d=v',
          const DecodeOptions(),
          {
            'a': {
              'b': {'[c[d': 'v'}
            }
          },
        ),
        ('[abc=v', const DecodeOptions(), {'[abc': 'v'}),
        ('[[]b=v', const DecodeOptions(), {'[[]b': 'v'}),
        (
          'a[b]c[d]e[f=v',
          const DecodeOptions(depth: 5),
          {
            'a': {
              'b': {
                'd': {'[f': 'v'}
              }
            }
          },
        ),
        (
          'a[b]c[d]e[f=v',
          const DecodeOptions(depth: 1),
          {
            'a': {
              'b': {'[d]e[f': 'v'}
            }
          },
        ),
        ('a[bc=v', const DecodeOptions(depth: 0), {'a[bc': 'v'}),
        (
          'a.b[c=v',
          const DecodeOptions(allowDots: true),
          {
            'a': {
              'b': {'[c': 'v'}
            }
          },
        ),
        ('a]b=v', const DecodeOptions(), {'a]b': 'v'}),
        (
          'a[b]extra=v',
          const DecodeOptions(),
          {
            'a': {'b': 'v'}
          },
        ),
      ];

      for (final (input, options, expected) in cases) {
        test('$input at depth ${options.depth}', () {
          expect(() => QS.decode(input, options), returnsNormally);
          expect(QS.decode(input, options), expected);
        });
      }
    });
  });

  group('parses empty keys', () {
    for (Map<String, dynamic> element in emptyTestCases) {
      test('skips empty string key with ${element['input']}', () {
        expect(
          QS.decode(element['input']),
          equals(element['noEmptyKeys']),
        );
      });
    }
  });
}
