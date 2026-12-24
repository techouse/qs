// ignore_for_file: deprecated_member_use_from_same_package
import 'dart:convert';
import 'dart:typed_data';

import 'package:euc/jis.dart';
import 'package:qs_dart/src/enums/decode_kind.dart';
import 'package:qs_dart/src/enums/duplicates.dart';
import 'package:qs_dart/src/models/decode_options.dart';
import 'package:qs_dart/src/qs.dart';
import 'package:qs_dart/src/utils.dart';
import 'package:test/test.dart';

import '../fixtures/data/empty_test_cases.dart';

final class _CustomDelimiter implements Pattern {
  const _CustomDelimiter(this.value);

  final String value;

  @override
  Iterable<Match> allMatches(String string, [int start = 0]) =>
      RegExp(RegExp.escape(value)).allMatches(string, start);

  @override
  Match? matchAsPrefix(String string, [int start = 0]) =>
      RegExp(RegExp.escape(value)).matchAsPrefix(string, start);
}

// Ensure Dart 3.0.0 compatibility
ByteBuffer _byteBufferFrom(List<int> bytes) => Uint8List.fromList(bytes).buffer;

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

    test('parses a simple list', () {
      expect(
        QS.decode('a=b&a=c'),
        equals({
          'a': ['b', 'c']
        }),
      );
    });

    test('parses an explicit list', () {
      expect(
        QS.decode('a[]=b'),
        equals({
          'a': ['b']
        }),
      );
      expect(
        QS.decode('a[]=b&a[]=c'),
        equals({
          'a': ['b', 'c']
        }),
      );
      expect(
        QS.decode('a[]=b&a[]=c&a[]=d'),
        equals({
          'a': ['b', 'c', 'd']
        }),
      );
    });

    test('parses a mix of simple and explicit lists', () {
      expect(
        QS.decode('a=b&a[]=c'),
        equals({
          'a': ['b', 'c']
        }),
      );
      expect(
        QS.decode('a[]=b&a=c'),
        equals({
          'a': ['b', 'c']
        }),
      );
      expect(
        QS.decode('a[0]=b&a=c'),
        equals({
          'a': ['b', 'c']
        }),
      );
      expect(
        QS.decode('a=b&a[0]=c'),
        equals({
          'a': ['b', 'c']
        }),
      );

      expect(
        QS.decode('a[1]=b&a=c', const DecodeOptions(listLimit: 20)),
        equals({
          'a': ['b', 'c']
        }),
      );
      expect(
        QS.decode('a[]=b&a=c', const DecodeOptions(listLimit: 0)),
        equals({
          'a': {'0': 'b', '1': 'c'}
        }),
      );
      expect(
        QS.decode('a[]=b&a=c'),
        equals({
          'a': ['b', 'c']
        }),
      );

      expect(
        QS.decode('a=b&a[1]=c', const DecodeOptions(listLimit: 20)),
        equals({
          'a': ['b', 'c']
        }),
      );
      expect(
        QS.decode('a=b&a[]=c', const DecodeOptions(listLimit: 0)),
        equals({
          'a': {'0': 'b', '1': 'c'}
        }),
      );
      expect(
        QS.decode('a=b&a[]=c'),
        equals({
          'a': ['b', 'c']
        }),
      );
    });

    test('parses a nested list', () {
      expect(
        QS.decode('a[b][]=c&a[b][]=d'),
        equals({
          'a': {
            'b': ['c', 'd']
          }
        }),
      );
      expect(
        QS.decode('a[>=]=25'),
        equals({
          'a': {'>=': '25'}
        }),
      );
    });

    test('decodes nested lists with parentKey not null', () {
      expect(
        QS.decode('a[0][]=b'),
        equals({
          'a': [
            ['b']
          ]
        }),
      );
    });

    test('allows to specify list indices', () {
      expect(
        QS.decode('a[1]=c&a[0]=b&a[2]=d'),
        equals({
          'a': ['b', 'c', 'd']
        }),
      );
      expect(
        QS.decode('a[1]=c&a[0]=b'),
        equals({
          'a': ['b', 'c']
        }),
      );
      expect(
        QS.decode('a[1]=c', const DecodeOptions(listLimit: 20)),
        equals({
          'a': ['c']
        }),
      );
      expect(
        QS.decode('a[1]=c', const DecodeOptions(listLimit: 0)),
        equals({
          'a': {'1': 'c'}
        }),
      );
      expect(
        QS.decode('a[1]=c'),
        equals({
          'a': ['c']
        }),
      );
      expect(
        QS.decode('a[0]=b&a[2]=c', const DecodeOptions(parseLists: false)),
        equals({
          'a': {'0': 'b', '2': 'c'}
        }),
      );
      expect(
        QS.decode('a[0]=b&a[2]=c', const DecodeOptions(parseLists: true)),
        equals({
          'a': ['b', 'c'],
        }),
      );
      expect(
        QS.decode('a[1]=b&a[15]=c', const DecodeOptions(parseLists: false)),
        equals({
          'a': {'1': 'b', '15': 'c'}
        }),
      );
      expect(
        QS.decode('a[1]=b&a[15]=c', const DecodeOptions(parseLists: true)),
        equals({
          'a': ['b', 'c']
        }),
      );
    });

    test('limits specific list indices to listLimit', () {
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
        QS.decode('a[19]=a'),
        equals({
          'a': ['a']
        }),
      );
      expect(
        QS.decode('a[20]=a'),
        equals({
          'a': {'20': 'a'}
        }),
      );
    });

    test('supports keys that begin with a number', () {
      expect(
        QS.decode('a[12b]=c'),
        equals({
          'a': {'12b': 'c'}
        }),
      );
    });

    test('supports encoded = signs', () {
      expect(
        QS.decode('he%3Dllo=th%3Dere'),
        equals({'he=llo': 'th=ere'}),
      );
    });

    test('is ok with url encoded strings', () {
      expect(
        QS.decode('a[b%20c]=d'),
        equals({
          'a': {'b c': 'd'}
        }),
      );
      expect(
        QS.decode('a[b]=c%20d'),
        equals({
          'a': {'b': 'c d'}
        }),
      );
    });

    test('allows brackets in the value', () {
      expect(
        QS.decode('pets=["tobi"]'),
        equals({'pets': '["tobi"]'}),
      );
      expect(
        QS.decode('operators=[">=", "<="]'),
        equals({'operators': '[">=", "<="]'}),
      );
    });

    test('does not treat []= inside values as list-growth syntax', () {
      const expected = {
        'a': {'b': 'x[]=y'}
      };
      expect(
        QS.decode('a[b]=x[]=y'),
        equals(expected),
      );
      expect(
        QS.decode(
          'a[b]=x[]=y',
          const DecodeOptions(
            listLimit: 0,
            throwOnLimitExceeded: true,
          ),
        ),
        equals(expected),
      );
    });

    test('allows empty values', () {
      expect(QS.decode(''), equals({}));
      expect(QS.decode(null), equals({}));
    });

    test('transforms lists to maps', () {
      expect(
        QS.decode('foo[0]=bar&foo[bad]=baz'),
        equals({
          'foo': {'0': 'bar', 'bad': 'baz'}
        }),
      );
      expect(
        QS.decode('foo[bad]=baz&foo[0]=bar'),
        equals({
          'foo': {'bad': 'baz', '0': 'bar'}
        }),
      );
      expect(
        QS.decode('foo[bad]=baz&foo[]=bar'),
        equals({
          'foo': {'bad': 'baz', '0': 'bar'}
        }),
      );
      expect(
        QS.decode('foo[]=bar&foo[bad]=baz'),
        equals({
          'foo': {'0': 'bar', 'bad': 'baz'}
        }),
      );
      expect(
        QS.decode('foo[bad]=baz&foo[]=bar&foo[]=foo'),
        equals({
          'foo': {'bad': 'baz', '0': 'bar', '1': 'foo'}
        }),
      );
      expect(
        QS.decode(
          'foo[0][a]=a&foo[0][b]=b&foo[1][a]=aa&foo[1][b]=bb',
        ),
        equals({
          'foo': [
            {'a': 'a', 'b': 'b'},
            {'a': 'aa', 'b': 'bb'}
          ]
        }),
      );
    });

    test('transforms lists to maps (dot notation)', () {
      expect(
        QS.decode('foo[0].baz=bar&fool.bad=baz',
            const DecodeOptions(allowDots: true)),
        equals({
          'foo': [
            {'baz': 'bar'}
          ],
          'fool': {'bad': 'baz'}
        }),
      );
      expect(
        QS.decode('foo[0].baz=bar&fool.bad.boo=baz',
            const DecodeOptions(allowDots: true)),
        equals({
          'foo': [
            {'baz': 'bar'}
          ],
          'fool': {
            'bad': {'boo': 'baz'}
          }
        }),
      );
      expect(
        QS.decode('foo[0][0].baz=bar&fool.bad=baz',
            const DecodeOptions(allowDots: true)),
        equals({
          'foo': [
            [
              {'baz': 'bar'}
            ]
          ],
          'fool': {'bad': 'baz'}
        }),
      );
      expect(
        QS.decode('foo[0].baz[0]=15&foo[0].bar=2',
            const DecodeOptions(allowDots: true)),
        equals({
          'foo': [
            {
              'baz': ['15'],
              'bar': '2'
            }
          ]
        }),
      );
      expect(
        QS.decode('foo[0].baz[0]=15&foo[0].baz[1]=16&foo[0].bar=2',
            const DecodeOptions(allowDots: true)),
        equals({
          'foo': [
            {
              'baz': ['15', '16'],
              'bar': '2'
            }
          ]
        }),
      );
      expect(
        QS.decode(
            'foo.bad=baz&foo[0]=bar', const DecodeOptions(allowDots: true)),
        equals({
          'foo': {'bad': 'baz', '0': 'bar'}
        }),
      );
      expect(
        QS.decode(
            'foo.bad=baz&foo[]=bar', const DecodeOptions(allowDots: true)),
        equals({
          'foo': {'bad': 'baz', '0': 'bar'}
        }),
      );
      expect(
        QS.decode(
            'foo[]=bar&foo.bad=baz', const DecodeOptions(allowDots: true)),
        equals({
          'foo': {'0': 'bar', 'bad': 'baz'}
        }),
      );
      expect(
        QS.decode('foo.bad=baz&foo[]=bar&foo[]=foo',
            const DecodeOptions(allowDots: true)),
        equals({
          'foo': {'bad': 'baz', '0': 'bar', '1': 'foo'}
        }),
      );
      expect(
        QS.decode('foo[0].a=a&foo[0].b=b&foo[1].a=aa&foo[1].b=bb',
            const DecodeOptions(allowDots: true)),
        equals({
          'foo': [
            {'a': 'a', 'b': 'b'},
            {'a': 'aa', 'b': 'bb'}
          ]
        }),
      );
    });

    test('correctly prunes undefined values when converting a list to a map',
        () {
      expect(
        QS.decode('a[2]=b&a[99999999]=c'),
        equals({
          'a': {'2': 'b', '99999999': 'c'}
        }),
      );
    });

    test('supports malformed uri characters', () {
      expect(
        QS.decode('{%:%}', const DecodeOptions(strictNullHandling: true)),
        equals({'{%:%}': null}),
      );
      expect(QS.decode('{%:%}='), equals({'{%:%}': ''}));
      expect(QS.decode('foo=%:%}'), equals({'foo': '%:%}'}));
    });

    test('does not produce empty keys', () {
      expect(QS.decode('_r=1&'), equals({'_r': '1'}));
    });

    test('parses lists of maps', () {
      expect(
        QS.decode('a[][b]=c'),
        equals({
          'a': [
            {'b': 'c'}
          ]
        }),
      );
      expect(
        QS.decode('a[0][b]=c'),
        equals({
          'a': [
            {'b': 'c'}
          ]
        }),
      );
    });

    test('allows for empty strings in lists', () {
      expect(
        QS.decode('a[]=b&a[]=&a[]=c'),
        equals({
          'a': ['b', '', 'c']
        }),
      );

      expect(
        QS.decode(
          'a[0]=b&a[1]&a[2]=c&a[19]=',
          const DecodeOptions(strictNullHandling: true, listLimit: 20),
        ),
        equals({
          'a': ['b', null, 'c', '']
        }),
      );

      expect(
        QS.decode(
          'a[]=b&a[]&a[]=c&a[]=',
          const DecodeOptions(strictNullHandling: true, listLimit: 0),
        ),
        equals({
          'a': {'0': 'b', '1': null, '2': 'c', '3': ''}
        }),
      );

      expect(
        QS.decode(
          'a[0]=b&a[1]=&a[2]=c&a[19]',
          const DecodeOptions(strictNullHandling: true, listLimit: 20),
        ),
        equals({
          'a': ['b', '', 'c', null]
        }),
      );

      expect(
        QS.decode(
          'a[]=b&a[]=&a[]=c&a[]',
          const DecodeOptions(strictNullHandling: true, listLimit: 0),
        ),
        equals({
          'a': {'0': 'b', '1': '', '2': 'c', '3': null}
        }),
      );

      expect(
        QS.decode('a[]=&a[]=b&a[]=c'),
        equals({
          'a': ['', 'b', 'c']
        }),
      );
    });

    test('compacts sparse lists', () {
      expect(
        QS.decode('a[10]=1&a[2]=2', const DecodeOptions(listLimit: 20)),
        equals({
          'a': ['2', '1']
        }),
      );
      expect(
        QS.decode(
          'a[1][b][2][c]=1',
          const DecodeOptions(listLimit: 20),
        ),
        equals({
          'a': [
            {
              'b': [
                {'c': '1'}
              ]
            }
          ]
        }),
      );
      expect(
        QS.decode(
          'a[1][2][3][c]=1',
          const DecodeOptions(listLimit: 20),
        ),
        equals({
          'a': [
            [
              [
                {'c': '1'}
              ]
            ]
          ]
        }),
      );
      expect(
        QS.decode(
          'a[1][2][3][c][1]=1',
          const DecodeOptions(listLimit: 20),
        ),
        equals({
          'a': [
            [
              [
                {
                  'c': ['1']
                }
              ]
            ]
          ]
        }),
      );
    });

    test('parses semi-parsed strings', () {
      expect(
        QS.decode('a[b]=c'),
        equals({
          'a': {'b': 'c'}
        }),
      );
      expect(
        QS.decode('a[b]=c&a[d]=e'),
        equals({
          'a': {'b': 'c', 'd': 'e'}
        }),
      );
    });

    test('parses buffers correctly', () {
      final ByteBuffer b = _byteBufferFrom(utf8.encode('test'));
      expect(QS.decode({'a': b}), equals({'a': b}));
    });

    test('parses jquery-param strings', () {
      // final String readable = 'filter[0][]=int1&filter[0][]==&filter[0][]=77&filter[]=and&filter[2][]=int2&filter[2][]==&filter[2][]=8';
      final String encoded =
          'filter%5B0%5D%5B%5D=int1&filter%5B0%5D%5B%5D=%3D&filter%5B0%5D%5B%5D=77&filter%5B%5D=and&filter%5B2%5D%5B%5D=int2&filter%5B2%5D%5B%5D=%3D&filter%5B2%5D%5B%5D=8';
      final Map<String, dynamic> expected = {
        'filter': [
          ['int1', '=', '77'],
          'and',
          ['int2', '=', '8']
        ]
      };
      expect(QS.decode(encoded), equals(expected));
    });

    test('continues parsing when no parent is found', () {
      expect(QS.decode('[]=&a=b'), equals({'0': '', 'a': 'b'}));
      expect(
        QS.decode(
          '[]&a=b',
          const DecodeOptions(strictNullHandling: true),
        ),
        equals({'0': null, 'a': 'b'}),
      );
      expect(QS.decode('[foo]=bar'), equals({'foo': 'bar'}));
    });

    test('does not error when parsing a very long list', () {
      String s = 'a[]=a';
      while (utf8.encode(s).length < 128 * 1024) {
        s = '$s&$s';
      }
      expect(() => QS.decode(s), returnsNormally);
    });

    test('parses a string with an alternative string delimiter', () {
      expect(
        QS.decode('a=b;c=d', const DecodeOptions(delimiter: ';')),
        equals({'a': 'b', 'c': 'd'}),
      );
    });

    test('parses a string with an alternative RegExp delimiter', () {
      expect(
        QS.decode('a=b; c=d', DecodeOptions(delimiter: RegExp(r'[;,] *'))),
        equals({'a': 'b', 'c': 'd'}),
      );
    });

    test('zero-width RegExp delimiters progress at query boundaries', () {
      expect(
        QS.decode('&a=b', DecodeOptions(delimiter: RegExp(r'(?=&)'))),
        equals({'a': 'b'}),
      );
      expect(
        QS.decode('a=b&', DecodeOptions(delimiter: RegExp(r'&|(?=$)'))),
        equals({'a': 'b'}),
      );
    });

    test('parses a string with a custom Pattern delimiter', () {
      expect(
        QS.decode(
          'a=b;c=d',
          const DecodeOptions(delimiter: _CustomDelimiter(';')),
        ),
        equals({'a': 'b', 'c': 'd'}),
      );
    });

    test('enforces parameter limit with RegExp delimiter', () {
      expect(
        () => QS.decode(
          'a=1;;b=2;;c=3',
          DecodeOptions(
            delimiter: RegExp(r';+'),
            parameterLimit: 2,
            throwOnLimitExceeded: true,
          ),
        ),
        throwsA(isA<RangeError>()),
      );

      expect(
        QS.decode(
          'a=1;;b=2;;c=3',
          DecodeOptions(
            delimiter: RegExp(r';+'),
            parameterLimit: 2,
          ),
        ),
        equals({'a': '1', 'b': '2'}),
      );
    });

    test('enforces parameter limit with custom Pattern delimiter', () {
      expect(
        () => QS.decode(
          'a=1;b=2;c=3',
          const DecodeOptions(
            delimiter: _CustomDelimiter(';'),
            parameterLimit: 2,
            throwOnLimitExceeded: true,
          ),
        ),
        throwsA(isA<RangeError>()),
      );

      expect(
        QS.decode(
          'a=1;b=2;c=3',
          const DecodeOptions(
            delimiter: _CustomDelimiter(';'),
            parameterLimit: 2,
          ),
        ),
        equals({'a': '1', 'b': '2'}),
      );
    });

    test('allows overriding parameter limit', () {
      expect(
        QS.decode('a=b&c=d', const DecodeOptions(parameterLimit: 1)),
        equals({'a': 'b'}),
      );
    });

    test('allows setting the parameter limit to Infinity', () {
      expect(
        QS.decode(
          'a=b&c=d',
          const DecodeOptions(parameterLimit: double.infinity),
        ),
        equals({'a': 'b', 'c': 'd'}),
      );
    });

    test('allows overriding list limit', () {
      expect(
        QS.decode('a[0]=b', const DecodeOptions(listLimit: -1)),
        equals({
          'a': {'0': 'b'}
        }),
      );
      expect(
        QS.decode('a[0]=b', const DecodeOptions(listLimit: 0)),
        equals({
          'a': {'0': 'b'}
        }),
      );

      expect(
        QS.decode('a[-1]=b', const DecodeOptions(listLimit: -1)),
        equals({
          'a': {'-1': 'b'}
        }),
      );
      expect(
        QS.decode('a[-1]=b', const DecodeOptions(listLimit: 0)),
        equals({
          'a': {'-1': 'b'}
        }),
      );

      expect(
        QS.decode('a[0]=b&a[1]=c', const DecodeOptions(listLimit: -1)),
        equals({
          'a': {'0': 'b', '1': 'c'}
        }),
      );
      expect(
        QS.decode('a[0]=b&a[1]=c', const DecodeOptions(listLimit: 0)),
        equals({
          'a': {'0': 'b', '1': 'c'}
        }),
      );
    });

    test('allows disabling list parsing', () {
      expect(
        QS.decode(
          'a[0]=b&a[1]=c',
          const DecodeOptions(parseLists: false),
        ),
        equals({
          'a': {'0': 'b', '1': 'c'}
        }),
      );
      expect(
        QS.decode(
          'a[]=b',
          const DecodeOptions(parseLists: false),
        ),
        equals({
          'a': {'0': 'b'}
        }),
      );
      expect(
        QS.decode(
          'a[]=',
          const DecodeOptions(
            parseLists: false,
            listLimit: 0,
            throwOnLimitExceeded: true,
          ),
        ),
        equals({
          'a': {'0': ''}
        }),
      );
    });

    test('allows for query string prefix', () {
      expect(
        QS.decode('?foo=bar', const DecodeOptions(ignoreQueryPrefix: true)),
        equals({'foo': 'bar'}),
      );
      expect(
        QS.decode('foo=bar', const DecodeOptions(ignoreQueryPrefix: true)),
        equals({'foo': 'bar'}),
      );
      expect(
        QS.decode('?foo=bar', const DecodeOptions(ignoreQueryPrefix: false)),
        equals({'?foo': 'bar'}),
      );
    });

    test('parses a map', () {
      final Map<String, dynamic> input = {
        'user[name]': {'pop[bob]': 3},
        'user[email]': null
      };

      final Map<String, dynamic> expected = {
        'user': {
          'name': {'pop[bob]': 3},
          'email': null
        }
      };

      expect(QS.decode(input), equals(expected));
    });

    test('parses string with comma as list divider', () {
      expect(
        QS.decode('foo=bar,tee', const DecodeOptions(comma: true)),
        equals({
          'foo': ['bar', 'tee']
        }),
      );
      expect(
        QS.decode('foo[bar]=coffee,tee', const DecodeOptions(comma: true)),
        equals({
          'foo': {
            'bar': ['coffee', 'tee']
          }
        }),
      );
      expect(
        QS.decode('foo=', const DecodeOptions(comma: true)),
        equals({'foo': ''}),
      );
      expect(
        QS.decode('foo', const DecodeOptions(comma: true)),
        equals({'foo': ''}),
      );
      expect(
        QS.decode(
            'foo', const DecodeOptions(comma: true, strictNullHandling: true)),
        equals({'foo': null}),
      );

      expect(
        QS.decode('a[0]=c'),
        equals({
          'a': ['c']
        }),
      );
      expect(
        QS.decode('a[]=c'),
        equals({
          'a': ['c']
        }),
      );
      expect(
        QS.decode('a[]=c', const DecodeOptions(comma: true)),
        equals({
          'a': ['c']
        }),
      );

      expect(
        QS.decode('a[0]=c&a[1]=d'),
        equals({
          'a': ['c', 'd']
        }),
      );
      expect(
        QS.decode('a[]=c&a[]=d'),
        equals({
          'a': ['c', 'd']
        }),
      );
      expect(
        QS.decode('a=c,d', const DecodeOptions(comma: true)),
        equals({
          'a': ['c', 'd']
        }),
      );
    });

    test('parses values with comma as list divider', () {
      expect(
        QS.decode({'foo': 'bar,tee'}, const DecodeOptions(comma: false)),
        equals({'foo': 'bar,tee'}),
      );
      expect(
        QS.decode({'foo': 'bar,tee'}, const DecodeOptions(comma: true)),
        equals({
          'foo': ['bar', 'tee']
        }),
      );
    });

    test(
      'use number decoder, parses string that has one number with comma option enabled',
      () {
        dynamic decoder(String? str, {Encoding? charset, DecodeKind? kind}) =>
            num.tryParse(str ?? '') ?? Utils.decode(str, charset: charset);

        expect(
          QS.decode('foo=1', DecodeOptions(comma: true, decoder: decoder)),
          equals({'foo': 1}),
        );
        expect(
          QS.decode('foo=0', DecodeOptions(comma: true, decoder: decoder)),
          equals({'foo': 0}),
        );
      },
    );

    test(
        'parses brackets holds list of lists when having two parts of strings with comma as list divider',
        () {
      expect(
        QS.decode('foo[]=1,2,3&foo[]=4,5,6', const DecodeOptions(comma: true)),
        equals({
          'foo': [
            ['1', '2', '3'],
            ['4', '5', '6']
          ]
        }),
      );
      expect(
        QS.decode('foo[]=1,2,3&foo[]=', const DecodeOptions(comma: true)),
        equals({
          'foo': [
            ['1', '2', '3'],
            ''
          ]
        }),
      );
      expect(
        QS.decode('foo[]=1,2,3&foo[]=,', const DecodeOptions(comma: true)),
        equals({
          'foo': [
            ['1', '2', '3'],
            ['', '']
          ]
        }),
      );
      expect(
        QS.decode('foo[]=1,2,3&foo[]=a', const DecodeOptions(comma: true)),
        equals({
          'foo': [
            ['1', '2', '3'],
            'a'
          ]
        }),
      );
    });

    test(
        'parses comma delimited list while having percent-encoded comma treated as normal text',
        () {
      expect(
        QS.decode('foo=a%2Cb', const DecodeOptions(comma: true)),
        equals({'foo': 'a,b'}),
      );
      expect(
        QS.decode('foo=a%2C%20b,d', const DecodeOptions(comma: true)),
        equals({
          'foo': ['a, b', 'd']
        }),
      );
      expect(
        QS.decode('foo=a%2C%20b,c%2C%20d', const DecodeOptions(comma: true)),
        equals({
          'foo': ['a, b', 'c, d']
        }),
      );
    });

    test('parses a map in dot notation', () {
      expect(
        QS.decode({
          'user.name': {'pop[bob]': 3},
          'user.email.': null
        }, const DecodeOptions(allowDots: true)),
        equals(
          {
            'user': {
              'name': {'pop[bob]': 3},
              'email': null
            }
          },
        ),
      );
    });

    test('parses a map and not child values', () {
      expect(
        QS.decode({
          'user[name]': {
            'pop[bob]': {'test': 3}
          },
          'user[email]': null
        }),
        equals(
          {
            'user': {
              'name': {
                'pop[bob]': {'test': 3}
              },
              'email': null
            }
          },
        ),
      );
    });

    test('does not crash when parsing circular references', () {
      final Map<String, dynamic> a = {};
      a['b'] = a;

      late final Map parsed;

      expect(() {
        parsed = QS.decode({'foo[bar]': 'baz', 'foo[baz]': a});
      }, returnsNormally);

      expect(parsed.containsKey('foo'), isTrue);
      expect(parsed['foo']!.containsKey('bar'), isTrue);
      expect(parsed['foo']!.containsKey('baz'), isTrue);
      expect(parsed['foo']!['bar'], 'baz');
      final copied = parsed['foo']!['baz'] as Map;
      expect(copied, isNot(same(a)));
      expect(copied['b'], same(copied));
      expect(a['b'], same(a));
    });

    test('does not crash when parsing deep maps', () {
      const int depth = 5000;

      final StringBuffer str = StringBuffer('foo');
      for (int i = 0; i < depth; i++) {
        str.write('[p]');
      }
      str.write('=bar');

      late final Map parsed;

      expect(
        () {
          parsed = QS.decode(str.toString(), const DecodeOptions(depth: depth));
        },
        returnsNormally,
      );

      expect(parsed.containsKey('foo'), isTrue);

      int actualDepth = 0;
      dynamic ref = parsed['foo'];
      while (ref != null && ref is Map && ref.containsKey('p')) {
        ref = ref['p'];
        actualDepth++;
      }

      expect(actualDepth, depth);
    });

    test('parses null maps correctly', () {
      final Map<String, dynamic> a = {'b': 'c'};
      expect(QS.decode(a), equals({'b': 'c'}));
      expect(QS.decode({'a': a}), equals({'a': a}));
    });

    test('parses dates correctly', () {
      final DateTime now = DateTime.now();
      expect(QS.decode({'a': now}), equals({'a': now}));
    });

    test('parses regular expressions correctly', () {
      final RegExp re = RegExp(r'^test$');
      expect(QS.decode({'a': re}), equals({'a': re}));
    });

    test('params starting with a closing bracket', () {
      expect(QS.decode(']=toString'), equals({']': 'toString'}));
      expect(QS.decode(']]=toString'), equals({']]': 'toString'}));
      expect(QS.decode(']hello]=toString'), equals({']hello]': 'toString'}));
    });

    test('params starting with a starting bracket', () {
      expect(QS.decode('[=toString'), equals({'[': 'toString'}));
      expect(QS.decode('[[=toString'), equals({'[[': 'toString'}));
      expect(QS.decode('[hello[=toString'), equals({'[hello[': 'toString'}));
    });

    test('add keys to maps', () {
      expect(
        QS.decode('a[b]=c'),
        equals({
          'a': {'b': 'c'}
        }),
      );
    });

    test('can return null maps', () {
      final Map<String, dynamic> expected = {};
      expected['a'] = {};
      expected['a']['b'] = 'c';
      expected['a']['hasOwnProperty'] = 'd';
      expect(
        QS.decode('a[b]=c&a[hasOwnProperty]=d'),
        equals(expected),
      );

      expect(QS.decode(null), equals({}));

      final Map<String, dynamic> expectedlist = {};
      expectedlist['a'] = {};
      expectedlist['a']['0'] = 'b';
      expectedlist['a']['c'] = 'd';
      expect(
        QS.decode('a[]=b&a[c]=d'),
        equals(expectedlist),
      );
    });

    test('can parse with custom encoding', () {
      final Map<String, dynamic> expected = {'県': '大阪府'};

      String? decode(String? s, {Encoding? charset, DecodeKind? kind}) {
        if (s == null) return null;
        final bytes = <int>[];
        for (int i = 0; i < s.length;) {
          final c = s.codeUnitAt(i);
          if (c == 0x25 /* '%' */ && i + 2 < s.length) {
            final h1 = s.codeUnitAt(i + 1), h2 = s.codeUnitAt(i + 2);
            int d(int u) => switch (u) {
                  >= 0x30 && <= 0x39 => u - 0x30,
                  >= 0x61 && <= 0x66 => u - 0x61 + 10,
                  >= 0x41 && <= 0x46 => u - 0x41 + 10,
                  _ => -1,
                };
            final int hi = d(h1), lo = d(h2);
            if (hi >= 0 && lo >= 0) {
              bytes.add((hi << 4) | lo);
              i += 3;
              continue;
            }
          }
          if (c == 0x2B /* '+' */) {
            bytes.add(0x20); // space
            i++;
            continue;
          }
          bytes.add(c);
          i++;
        }
        return ShiftJIS().decode(Uint8List.fromList(bytes));
      }

      expect(
        QS.decode(
          '%8c%a7=%91%e5%8d%e3%95%7b',
          DecodeOptions(decoder: decode),
        ),
        equals(expected),
      );
    });

    test('parses an iso-8859-1 string if asked to', () {
      final Map<String, dynamic> expected = {'¢': '½'};

      expect(
        QS.decode('%A2=%BD', const DecodeOptions(charset: latin1)),
        equals(expected),
      );
    });

    group('charset', () {
      test('throws when given an unknown charset', () {
        expect(
          () => QS.decode('a=b', DecodeOptions(charset: ShiftJIS())),
          throwsA(anyOf(
            isA<ArgumentError>(),
            isA<AssertionError>(),
          )),
        );
      });

      const String urlEncodedCheckmarkInUtf8 = '%E2%9C%93';
      const String urlEncodedOSlashInUtf8 = '%C3%B8';
      const String urlEncodedNumCheckmark = '%26%2310003%3B';
      const String urlEncodedNumSmiley = '%26%239786%3B';

      test(
        'prefers an utf-8 charset specified by the utf8 sentinel to a default charset of iso-8859-1',
        () {
          expect(
            QS.decode(
              'utf8=$urlEncodedCheckmarkInUtf8&$urlEncodedOSlashInUtf8=$urlEncodedOSlashInUtf8',
              const DecodeOptions(charsetSentinel: true, charset: latin1),
            ),
            equals({'ø': 'ø'}),
          );
        },
      );

      test(
        'prefers an iso-8859-1 charset specified by the utf8 sentinel to a default charset of utf-8',
        () {
          expect(
            QS.decode(
              'utf8=$urlEncodedNumCheckmark&$urlEncodedOSlashInUtf8=$urlEncodedOSlashInUtf8',
              const DecodeOptions(charsetSentinel: true, charset: utf8),
            ),
            equals({'Ã¸': 'Ã¸'}),
          );
        },
      );

      test(
        'does not require the utf8 sentinel to be defined before the parameters whose decoding it affects',
        () {
          expect(
            QS.decode(
              'a=$urlEncodedOSlashInUtf8&utf8=$urlEncodedNumCheckmark',
              const DecodeOptions(charsetSentinel: true, charset: utf8),
            ),
            equals({'a': 'Ã¸'}),
          );
        },
      );

      test(
        'should ignore an utf8 sentinel with an unknown value',
        () {
          expect(
            QS.decode(
              'utf8=foo&$urlEncodedOSlashInUtf8=$urlEncodedOSlashInUtf8',
              const DecodeOptions(charsetSentinel: true, charset: utf8),
            ),
            equals({'ø': 'ø'}),
          );
        },
      );

      test(
        'uses the utf8 sentinel to switch to utf-8 when no default charset is given',
        () {
          expect(
            QS.decode(
              'utf8=$urlEncodedCheckmarkInUtf8&$urlEncodedOSlashInUtf8=$urlEncodedOSlashInUtf8',
              const DecodeOptions(charsetSentinel: true),
            ),
            equals({'ø': 'ø'}),
          );
        },
      );

      test(
        'uses the utf8 sentinel to switch to iso-8859-1 when no default charset is given',
        () {
          expect(
            QS.decode(
              'utf8=$urlEncodedNumCheckmark&$urlEncodedOSlashInUtf8=$urlEncodedOSlashInUtf8',
              const DecodeOptions(charsetSentinel: true),
            ),
            equals({'Ã¸': 'Ã¸'}),
          );
        },
      );

      test(
        'interprets numeric entities in iso-8859-1 when `interpretNumericEntities`',
        () {
          expect(
            QS.decode(
              'foo=$urlEncodedNumSmiley',
              const DecodeOptions(
                  charset: latin1, interpretNumericEntities: true),
            ),
            equals({'foo': '☺'}),
          );
        },
      );

      test(
        'handles a custom decoder returning `null`, in the `iso-8859-1` charset, when `interpretNumericEntities`',
        () {
          expect(
            QS.decode(
              'foo=&bar=$urlEncodedNumSmiley',
              DecodeOptions(
                charset: latin1,
                decoder: (String? str, {Encoding? charset, DecodeKind? kind}) =>
                    str?.isNotEmpty ?? false
                        ? Utils.decode(str!, charset: charset)
                        : null,
                interpretNumericEntities: true,
              ),
            ),
            equals({'foo': null, 'bar': '☺'}),
          );
        },
      );

      test(
        'does not interpret numeric entities in iso-8859-1 when `interpretNumericEntities` is absent',
        () {
          expect(
            QS.decode(
              'foo=$urlEncodedNumSmiley',
              const DecodeOptions(charset: latin1),
            ),
            equals({'foo': '&#9786;'}),
          );
        },
      );

      test(
        '`interpretNumericEntities` with comma:true and iso-8859-1 charset preserves comma lists',
        () {
          expect(
            QS.decode(
              'b&a[]=1,$urlEncodedNumSmiley',
              const DecodeOptions(
                comma: true,
                charset: latin1,
                interpretNumericEntities: true,
              ),
            ),
            equals({
              'b': '',
              'a': [
                ['1', '☺']
              ]
            }),
          );
        },
      );

      test(
        'does not interpret numeric entities when the charset is utf-8, even when `interpretNumericEntities`',
        () {
          expect(
            QS.decode(
              'foo=$urlEncodedNumSmiley',
              const DecodeOptions(
                  charset: utf8, interpretNumericEntities: true),
            ),
            equals({'foo': '&#9786;'}),
          );
        },
      );

      test('does not interpret %uXXXX syntax in iso-8859-1 mode', () {
        expect(
          QS.decode('%u263A=%u263A', const DecodeOptions(charset: latin1)),
          equals({'%u263A': '%u263A'}),
        );
      });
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

  group('`duplicates` option', () {
    test(
      'duplicates: default, combine',
      () {
        expect(
          QS.decode('foo=bar&foo=baz'),
          equals({
            'foo': ['bar', 'baz']
          }),
        );
      },
    );

    test(
      'duplicates: combine',
      () {
        expect(
          QS.decode('foo=bar&foo=baz',
              const DecodeOptions(duplicates: Duplicates.combine)),
          equals({
            'foo': ['bar', 'baz']
          }),
        );
      },
    );

    test(
      'duplicates: first',
      () {
        expect(
          QS.decode('foo=bar&foo=baz',
              const DecodeOptions(duplicates: Duplicates.first)),
          equals({'foo': 'bar'}),
        );
      },
    );

    test(
      'duplicates: last',
      () {
        expect(
          QS.decode(
            'foo=bar&foo=baz',
            const DecodeOptions(duplicates: Duplicates.last),
          ),
          equals({'foo': 'baz'}),
        );
      },
    );

    test('bracket notation always combines with duplicates: first', () {
      expect(
        QS.decode(
          'a=1&a=2&b[]=1&b[]=2',
          const DecodeOptions(duplicates: Duplicates.first),
        ),
        equals({
          'a': '1',
          'b': ['1', '2'],
        }),
      );
    });

    test('encoded bracket notation always combines with duplicates: last', () {
      expect(
        QS.decode(
          'a=1&a=2&b%5B%5D=1&b%5B%5D=2',
          const DecodeOptions(duplicates: Duplicates.last),
        ),
        equals({
          'a': '2',
          'b': ['1', '2'],
        }),
      );
    });
  });

  group('strictMerge option', () {
    test('wraps object then scalar conflicts by default', () {
      expect(
        QS.decode('a[b]=c&a=d'),
        equals({
          'a': [
            {'b': 'c'},
            'd',
          ]
        }),
      );
    });

    test('wraps scalar then object conflicts by default', () {
      expect(
        QS.decode('a=d&a[b]=c'),
        equals({
          'a': [
            'd',
            {'b': 'c'},
          ]
        }),
      );
    });

    test('legacy mode adds scalar string keys', () {
      expect(
        QS.decode(
          'a[b]=c&a=d',
          const DecodeOptions(strictMerge: false),
        ),
        equals({
          'a': {'b': 'c', 'd': true}
        }),
      );
    });

    test('legacy mode ignores empty assigned and missing-value scalars', () {
      expect(
        QS.decode(
          'a[b]=c&a=',
          const DecodeOptions(strictMerge: false),
        ),
        equals({
          'a': {'b': 'c'}
        }),
      );
      expect(
        QS.decode(
          'a[b]=c&a',
          const DecodeOptions(strictMerge: false),
        ),
        equals({
          'a': {'b': 'c'}
        }),
      );
    });

    test('legacy mode keeps prototype keys protected', () {
      expect(
        QS.decode(
          'a[b]=c&a=toString',
          const DecodeOptions(strictMerge: false),
        ),
        equals({
          'a': {'b': 'c'}
        }),
      );
    });
  });

  group('strictDepth option - throw cases', () {
    test(
      'throws an exception for multiple nested objects with strictDepth: true',
      () {
        expect(
          () => QS.decode(
            'a[b][c][d][e][f][g][h][i]=j',
            const DecodeOptions(depth: 1, strictDepth: true),
          ),
          throwsA(isA<RangeError>()),
        );
      },
    );

    test(
      'throws an exception for multiple nested lists with strictDepth: true',
      () {
        expect(
          () => QS.decode(
            'a[0][1][2][3][4]=b',
            const DecodeOptions(depth: 3, strictDepth: true),
          ),
          throwsA(isA<RangeError>()),
        );
      },
    );

    test(
      'throws an exception for nested maps and lists with strictDepth: true',
      () {
        expect(
          () => QS.decode(
            'a[b][c][0][d][e]=f',
            const DecodeOptions(depth: 3, strictDepth: true),
          ),
          throwsA(isA<RangeError>()),
        );
      },
    );

    test(
      'throws an exception for different types of values with strictDepth: true',
      () {
        expect(
          () => QS.decode(
            'a[b][c][d][e]=true&a[b][c][d][f]=42',
            const DecodeOptions(depth: 3, strictDepth: true),
          ),
          throwsA(isA<RangeError>()),
        );
      },
    );
  });

  group('strictDepth option - non-throw cases', () {
    test('when depth is 0 and strictDepth true, do not throw', () {
      expect(
        () => QS.decode(
          'a[b][c][d][e]=true&a[b][c][d][f]=42',
          const DecodeOptions(depth: 0, strictDepth: true),
        ),
        returnsNormally,
      );
    });

    test(
      'parses successfully when depth is within the limit with strictDepth: true',
      () {
        expect(
          QS.decode(
            'a[b]=c',
            const DecodeOptions(depth: 1, strictDepth: true),
          ),
          equals({
            'a': {'b': 'c'}
          }),
        );
      },
    );

    test(
      'does not throw an exception when depth exceeds the limit with strictDepth: false',
      () {
        expect(
          QS.decode(
              'a[b][c][d][e][f][g][h][i]=j', const DecodeOptions(depth: 1)),
          equals({
            'a': {
              'b': {'[c][d][e][f][g][h][i]': 'j'}
            }
          }),
        );
      },
    );

    test(
      'parses successfully when depth is within the limit with strictDepth: false',
      () {
        expect(
          QS.decode('a[b]=c', const DecodeOptions(depth: 1)),
          equals({
            'a': {'b': 'c'}
          }),
        );
      },
    );

    test(
      'does not throw when depth is exactly at the limit with strictDepth: true',
      () {
        expect(
          QS.decode(
            'a[b][c]=d',
            const DecodeOptions(depth: 2, strictDepth: true),
          ),
          equals({
            'a': {
              'b': {'c': 'd'}
            }
          }),
        );
      },
    );
  });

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

  group('key-aware decoder + options isolation', () {
    test('custom decoder receives kind for keys and values', () {
      final kinds = <DecodeKind>[];
      dynamic dec(String? v, {Encoding? charset, DecodeKind? kind}) {
        kinds.add(kind ?? DecodeKind.value);
        return Utils.decode(v, charset: charset);
      }

      expect(QS.decode('a=b&c=d', DecodeOptions(decoder: dec)), {
        'a': 'b',
        'c': 'd',
      });

      expect(kinds, [
        DecodeKind.key, DecodeKind.value, // a=b
        DecodeKind.key, DecodeKind.value, // c=d
      ]);
    });

    test('legacy 2-arg decoder still works', () {
      String? dec(String? v, {Encoding? charset}) => v?.toUpperCase();
      expect(QS.decode('a=b', DecodeOptions(legacyDecoder: dec)), {'A': 'B'});
    });

    test('3-arg decoder is now the default decoder', () {
      dynamic dec(String? v, {Encoding? charset, DecodeKind? kind}) =>
          kind == DecodeKind.key ? v?.toUpperCase() : v;

      expect(QS.decode('aa=bb', DecodeOptions(decoder: dec)), {'AA': 'bb'});
    });

    test('parseLists toggle does not leak across calls (string input)', () {
      // Build a query with many top-level params to trigger the internal guardrail
      final bigQuery = List.generate(25, (i) => 'k$i=v$i').join('&');
      final opts = const DecodeOptions(listLimit: 20);

      final res1 = QS.decode(bigQuery, opts);
      expect(res1.length, 25);

      // The same options instance should still parse lists on the next call
      final res2 = QS.decode('a[]=1&a[]=2', opts);
      expect(res2, {
        'a': ['1', '2']
      });
    });
  });

  group('DecodeKind scenarios', () {
    test('uses KEY for bare key without = (strictNullHandling true)', () {
      final kinds = <DecodeKind>[];
      dynamic dec(String? v, {Encoding? charset, DecodeKind? kind}) {
        kinds.add(kind ?? DecodeKind.value);
        return Utils.decode(v, charset: charset);
      }

      final res = QS.decode(
          'foo', DecodeOptions(strictNullHandling: true, decoder: dec));
      expect(res, {'foo': null});
      expect(kinds, [DecodeKind.key]);
    });

    test('comma-split invokes VALUE for each segment', () {
      final kinds = <DecodeKind>[];
      dynamic dec(String? v, {Encoding? charset, DecodeKind? kind}) {
        kinds.add(kind ?? DecodeKind.value);
        return Utils.decode(v, charset: charset);
      }

      final res = QS.decode('a=b,c', DecodeOptions(comma: true, decoder: dec));
      expect(res, {
        'a': ['b', 'c']
      });
      // Order: key, value(b), value(c)
      expect(kinds, [DecodeKind.key, DecodeKind.value, DecodeKind.value]);
    });

    test('custom decoder can mutate keys only (KEY) without touching values',
        () {
      dynamic dec(String? v, {Encoding? charset, DecodeKind? kind}) {
        if (kind == DecodeKind.key) return v?.toUpperCase();
        return v;
      }

      expect(QS.decode('a=b&c=d', DecodeOptions(decoder: dec)), {
        'A': 'b',
        'C': 'd',
      });
    });

    test('custom decoder returning null for VALUE preserves null in result',
        () {
      dynamic dec(String? v, {Encoding? charset, DecodeKind? kind}) {
        if (kind == DecodeKind.value) return null;
        return v;
      }

      expect(QS.decode('a=b', DecodeOptions(decoder: dec)), {'a': null});
    });

    test('decoder is not invoked for Map input', () {
      dynamic dec(String? v, {Encoding? charset, DecodeKind? kind}) {
        throw StateError('decoder should not be called for Map input');
      }

      final input = {'a': 'b'};
      expect(QS.decode(input, DecodeOptions(decoder: dec)), equals(input));
    });

    test('duplicates=combine yields KEY,VALUE per pair', () {
      final kinds = <DecodeKind>[];
      dynamic dec(String? v, {Encoding? charset, DecodeKind? kind}) {
        kinds.add(kind ?? DecodeKind.value);
        return v;
      }

      final res = QS.decode('foo=bar&foo=baz', DecodeOptions(decoder: dec));
      expect(res, {
        'foo': ['bar', 'baz']
      });
      expect(kinds, [
        DecodeKind.key, DecodeKind.value, // first
        DecodeKind.key, DecodeKind.value, // second
      ]);
    });

    test('charset sentinel switches charset observed by decoder', () {
      final seen = <Encoding?>[];
      dynamic dec(String? v, {Encoding? charset, DecodeKind? kind}) {
        seen.add(charset);
        return v; // pass through
      }

      // Numeric entity sentinel implies latin1
      final res = QS.decode(
        'utf8=%26%2310003%3B&x=%C3%B8',
        DecodeOptions(charsetSentinel: true, charset: utf8, decoder: dec),
      );
      expect(res, contains('x'));
      // We expect at least one latin1 observation (for the x pair after sentinel)
      expect(seen.any((e) => e == latin1), isTrue);
    });

    test('parseLists=false still passes KEY for keys and VALUE for values', () {
      final kinds = <DecodeKind>[];
      dynamic dec(String? v, {Encoding? charset, DecodeKind? kind}) {
        kinds.add(kind ?? DecodeKind.value);
        return v;
      }

      final res =
          QS.decode('a[0]=b', DecodeOptions(parseLists: false, decoder: dec));
      expect(res, {
        'a': {'0': 'b'}
      });
      expect(kinds, [DecodeKind.key, DecodeKind.value]);
    });
  });

  group('C# parity: encoded dot behavior in keys (%2E / %2e)', () {
    test(
      'top-level: allowDots=true, decodeDotInKeys=true → plain dot splits; encoded dot also splits (upper/lower)',
      () {
        const opt = DecodeOptions(allowDots: true, decodeDotInKeys: true);
        expect(
            QS.decode('a.b=c', opt),
            equals({
              'a': {'b': 'c'}
            }));
        expect(
            QS.decode('a%2Eb=c', opt),
            equals({
              'a': {'b': 'c'}
            }));
        expect(
            QS.decode('a%2eb=c', opt),
            equals({
              'a': {'b': 'c'}
            }));
      },
    );

    test(
      'top-level: allowDots=true, decodeDotInKeys=false → encoded dot also splits (upper/lower)',
      () {
        const opt = DecodeOptions(allowDots: true, decodeDotInKeys: false);
        expect(
            QS.decode('a%2Eb=c', opt),
            equals({
              'a': {'b': 'c'}
            }));
        expect(
            QS.decode('a%2eb=c', opt),
            equals({
              'a': {'b': 'c'}
            }));
      },
    );

    test('allowDots=false, decodeDotInKeys=true is invalid', () {
      expect(
        () => QS.decode(
            'a%2Eb=c', DecodeOptions(allowDots: false, decodeDotInKeys: true)),
        throwsA(anyOf(
          isA<ArgumentError>(),
          isA<AssertionError>(),
        )),
      );
    });

    test(
        'bracket segment: maps to \'.\' when decodeDotInKeys=true (case-insensitive)',
        () {
      const opt = DecodeOptions(allowDots: true, decodeDotInKeys: true);
      expect(
          QS.decode('a[%2E]=x', opt),
          equals({
            'a': {'.': 'x'}
          }));
      expect(
          QS.decode('a[%2e]=x', opt),
          equals({
            'a': {'.': 'x'}
          }));
    });

    test(
      'bracket segment: when decodeDotInKeys=false, percent-decoding inside brackets yields \'.\' (case-insensitive)',
      () {
        const opt = DecodeOptions(allowDots: true, decodeDotInKeys: false);
        expect(
            QS.decode('a[%2E]=x', opt),
            equals({
              'a': {'.': 'x'}
            }));
        expect(
            QS.decode('a[%2e]=x', opt),
            equals({
              'a': {'.': 'x'}
            }));
      },
    );

    test('value tokens always decode %2E → \'.\'', () {
      expect(QS.decode('x=%2E'), equals({'x': '.'}));
    });

    test(
      'latin1: allowDots=true, decodeDotInKeys=true behaves like UTF-8 for top-level & bracket segment',
      () {
        const opt = DecodeOptions(
            allowDots: true, decodeDotInKeys: true, charset: latin1);
        expect(
            QS.decode('a%2Eb=c', opt),
            equals({
              'a': {'b': 'c'}
            }));
        expect(
            QS.decode('a[%2E]=x', opt),
            equals({
              'a': {'.': 'x'}
            }));
      },
    );

    test(
      'latin1: allowDots=true, decodeDotInKeys=false also splits top-level and decodes inside brackets',
      () {
        const opt = DecodeOptions(
            allowDots: true, decodeDotInKeys: false, charset: latin1);
        expect(
            QS.decode('a%2Eb=c', opt),
            equals({
              'a': {'b': 'c'}
            }));
        expect(
            QS.decode('a[%2E]=x', opt),
            equals({
              'a': {'.': 'x'}
            }));
      },
    );

    test('percent-decoding applies inside brackets for keys', () {
      // Equivalent of Kotlin's DecodeOptions.decode(KEY) assertions using QS.decode
      const o1 = DecodeOptions(allowDots: false, decodeDotInKeys: false);
      const o2 = DecodeOptions(allowDots: true, decodeDotInKeys: false);

      expect(
          QS.decode('a[%2Eb]=v', o1),
          equals({
            'a': {'.b': 'v'}
          }));
      expect(
          QS.decode('a[b%2Ec]=v', o1),
          equals({
            'a': {'b.c': 'v'}
          }));

      expect(
          QS.decode('a[%2Eb]=v', o2),
          equals({
            'a': {'.b': 'v'}
          }));
      expect(
          QS.decode('a[b%2Ec]=v', o2),
          equals({
            'a': {'b.c': 'v'}
          }));
    });

    test(
      'mixed-case encoded brackets + encoded dot after brackets (allowDots=true, decodeDotInKeys=true)',
      () {
        const opt = DecodeOptions(allowDots: true, decodeDotInKeys: true);
        expect(
          QS.decode('a%5Bb%5D%5Bc%5D%2Ed=x', opt),
          equals({
            'a': {
              'b': {
                'c': {'d': 'x'}
              }
            }
          }),
        );
        expect(
          QS.decode('a%5bb%5d%5bc%5d%2ed=x', opt),
          equals({
            'a': {
              'b': {
                'c': {'d': 'x'}
              }
            }
          }),
        );
      },
    );

    test('nested brackets inside a bracket segment (balanced as one segment)',
        () {
      const opt = DecodeOptions(allowDots: true, decodeDotInKeys: true);
      // "a[b%5Bc%5D].e=x" → key "b[c]" stays a single segment; then ".e" splits
      expect(
        QS.decode('a[b%5Bc%5D].e=x', opt),
        equals({
          'a': {
            'b[c]': {'e': 'x'}
          }
        }),
      );
    });

    test('parses literal empty brackets inside bracket groups', () {
      expect(
        QS.decode('search[withbracket[]]=foobar'),
        equals({
          'search': {'withbracket[]': 'foobar'}
        }),
      );

      expect(
        QS.decode('a[b[]]=c'),
        equals({
          'a': {'b[]': 'c'}
        }),
      );

      expect(
        QS.decode('list[][x[]]=y'),
        equals({
          'list': [
            {'x[]': 'y'}
          ]
        }),
      );

      expect(
        QS.decode('a[b[c[]]]=d'),
        equals({
          'a': {'b[c[]]': 'd'}
        }),
      );

      expect(
        QS.decode('a[b[c[]]][d]=e', const DecodeOptions(depth: 1)),
        equals({
          'a': {
            'b[c[]]': {'[d]': 'e'}
          }
        }),
      );

      expect(
        QS.decode('a[[]b=c'),
        equals({
          'a': {'[[]b': 'c'}
        }),
      );
    });

    test('parses percent-encoded bracket text without mangling', () {
      expect(
        QS.decode('a%25255Bb=c'),
        equals({'a%255Bb': 'c'}),
      );
      expect(
        QS.decode('a%25255Db=c'),
        equals({'a%255Db': 'c'}),
      );
      expect(
        QS.decode('a%5Bb%25255Bc%5D=d'),
        equals({
          'a': {'b%255Bc': 'd'}
        }),
      );
    });

    test(
      'mixed-case encoded brackets + encoded dot with allowDots=false & decodeDotInKeys=true throws',
      () {
        expect(
          () => QS.decode('a%5Bb%5D%5Bc%5D%2Ed=x',
              DecodeOptions(allowDots: false, decodeDotInKeys: true)),
          throwsA(anyOf(
            isA<ArgumentError>(),
            isA<AssertionError>(),
          )),
        );
      },
    );

    test(
        'top-level encoded dot splits when allowDots=true, decodeDotInKeys=true',
        () {
      const opt = DecodeOptions(allowDots: true, decodeDotInKeys: true);
      expect(
          QS.decode('a%2Eb=c', opt),
          equals({
            'a': {'b': 'c'}
          }));
    });

    test(
        'top-level encoded dot also splits when allowDots=true, decodeDotInKeys=false',
        () {
      const opt = DecodeOptions(allowDots: true, decodeDotInKeys: false);
      expect(
          QS.decode('a%2Eb=c', opt),
          equals({
            'a': {'b': 'c'}
          }));
    });

    test(
        'top-level encoded dot does not split when allowDots=false, decodeDotInKeys=false',
        () {
      const opt = DecodeOptions(allowDots: false, decodeDotInKeys: false);
      expect(QS.decode('a%2Eb=c', opt), equals({'a.b': 'c'}));
    });

    test('bracket then encoded dot to next segment with allowDots=true', () {
      const opt = DecodeOptions(allowDots: true, decodeDotInKeys: true);
      expect(
          QS.decode('a[b]%2Ec=x', opt),
          equals({
            'a': {
              'b': {'c': 'x'}
            }
          }));
      expect(
          QS.decode('a[b]%2ec=x', opt),
          equals({
            'a': {
              'b': {'c': 'x'}
            }
          }));
    });

    test('mixed-case: top-level encoded dot then bracket with allowDots=true',
        () {
      const opt = DecodeOptions(allowDots: true, decodeDotInKeys: true);
      expect(
          QS.decode('a%2E[b]=x', opt),
          equals({
            'a.': {'b': 'x'}
          }));
    });

    test(
        'top-level lowercase encoded dot splits when allowDots=true (decodeDotInKeys=false)',
        () {
      const opt = DecodeOptions(allowDots: true, decodeDotInKeys: false);
      expect(
          QS.decode('a%2eb=c', opt),
          equals({
            'a': {'b': 'c'}
          }));
    });

    test('dot before index with allowDots=true: index remains index', () {
      const opt = DecodeOptions(allowDots: true);
      expect(
        QS.decode('foo[0].baz[0]=15&foo[0].bar=2', opt),
        equals({
          'foo': [
            {
              'baz': ['15'],
              'bar': '2',
            }
          ]
        }),
      );
    });

    test('trailing dot ignored when allowDots=true', () {
      const opt = DecodeOptions(allowDots: true);
      expect(
          QS.decode('user.email.=x', opt),
          equals({
            'user': {'email': 'x'}
          }));
    });

    test('leading dot splits to a new segment when allowDots=true', () {
      const opt = DecodeOptions(allowDots: true);
      expect(
        QS.decode('.a=x', opt),
        equals({
          'a': 'x',
        }),
      );
    });

    test('double dot: first dot preserved as literal; second splits', () {
      const opt = DecodeOptions(allowDots: true);
      expect(
        QS.decode('a..b=x', opt),
        equals({
          'a.': {
            'b': 'x',
          }
        }),
      );
    });

    test(
        'bracket segment: encoded dot mapped to \'.\' (allowDots=true, decodeDotInKeys=true)',
        () {
      const opt = DecodeOptions(allowDots: true, decodeDotInKeys: true);
      expect(
          QS.decode('a[%2E]=x', opt),
          equals({
            'a': {'.': 'x'}
          }));
      expect(
          QS.decode('a[%2e]=x', opt),
          equals({
            'a': {'.': 'x'}
          }));
    });

    test('top-level encoded dot before bracket (lowercase) with allowDots=true',
        () {
      const opt = DecodeOptions(allowDots: true, decodeDotInKeys: true);
      expect(
          QS.decode('a%2e[b]=x', opt),
          equals({
            'a.': {'b': 'x'}
          }));
    });

    test('plain dot before bracket with allowDots=true stays literal', () {
      const opt = DecodeOptions(allowDots: true, decodeDotInKeys: true);
      expect(
          QS.decode('a.[b]=x', opt),
          equals({
            'a.': {'b': 'x'}
          }));
      expect(
          QS.decode('a.[b]=x', const DecodeOptions(allowDots: true)),
          equals({
            'a.': {'b': 'x'}
          }));
      expect(
          QS.decode('a.[b].c=x', const DecodeOptions(allowDots: true)),
          equals({
            'a.': {
              'b': {'c': 'x'}
            }
          }));
      expect(
          QS.decode('a..[b]=x', const DecodeOptions(allowDots: true)),
          equals({
            'a..': {'b': 'x'}
          }));
      expect(
          QS.decode('.[b]=x', const DecodeOptions(allowDots: true)),
          equals({
            '.': {'b': 'x'}
          }));
      expect(
          QS.decode('a[b].[c]=x', const DecodeOptions(allowDots: true)),
          equals({
            'a': {
              'b': {'c': 'x'}
            }
          }));
      expect(
          QS.decode('a.[b]=x', const DecodeOptions(allowDots: true, depth: 0)),
          equals({'a.[b]': 'x'}));
      expect(
          QS.decode('a.=1&a.[b]=2', const DecodeOptions(allowDots: true)),
          equals({
            'a.': [
              '1',
              {'b': '2'}
            ]
          }));
      expect(
          QS.decode('a=1&a.[b]=2', const DecodeOptions(allowDots: true)),
          equals({
            'a': '1',
            'a.': {'b': '2'}
          }));
      expect(
          QS.decode('a.[]=1', const DecodeOptions(allowDots: true)),
          equals({
            'a.': ['1']
          }));
      expect(
          QS.decode('a.%5Bb%5D=x', const DecodeOptions(allowDots: true)),
          equals({
            'a.': {'b': 'x'}
          }));
    });

    test('kind-aware decoder receives KEY for top-level and bracketed keys',
        () {
      final calls = <List<dynamic>>[]; // [String? s, DecodeKind kind]
      dynamic dec(String? s, {Encoding? charset, DecodeKind? kind}) {
        calls.add([s, kind ?? DecodeKind.value]);
        return s;
      }

      QS.decode('a%2Eb=c&a[b]=d',
          DecodeOptions(allowDots: true, decodeDotInKeys: true, decoder: dec));

      expect(
        calls.any((it) =>
            it[1] == DecodeKind.key && (it[0] == 'a%2Eb' || it[0] == 'a[b]')),
        isTrue,
      );
      expect(
        calls.any((it) =>
            it[1] == DecodeKind.value && (it[0] == 'c' || it[0] == 'd')),
        isTrue,
      );
    });
  });

  group('encoded dot behavior in keys (%2E / %2e)', () {
    test('leading dot before bracket: preserve literal dot (.[a]=x)', () {
      const opt = DecodeOptions(allowDots: true, decodeDotInKeys: true);
      expect(
          QS.decode('.[a]=x', opt),
          equals({
            '.': {'a': 'x'}
          }));
    });

    test('depth=0 with encoded dot: do not split key', () {
      expect(
        QS.decode('a%2Eb=c', const DecodeOptions(allowDots: true, depth: 0)),
        equals({'a[b]': 'c'}),
      );
    });

    test(
        "allowDots=false, decodeDotInKeys=false: encoded dots decode to literal '.'; no dot-splitting",
        () {
      const opt = DecodeOptions(allowDots: false, decodeDotInKeys: false);
      expect(QS.decode('a%2Eb=c', opt), equals({'a.b': 'c'}));
      expect(QS.decode('a%2eb=c', opt), equals({'a.b': 'c'}));
    });

    test(
        'allowDots=true, decodeDotInKeys=false: double-encoded dots are preserved inside segments; encoded and plain dots split',
        () {
      // Plain dot splits
      expect(
        QS.decode('a.b=c',
            const DecodeOptions(allowDots: true, decodeDotInKeys: false)),
        equals({
          'a': {'b': 'c'}
        }),
      );

      // Encoded dot stays encoded inside the first segment (no extra split)
      expect(
        QS.decode('name%252Eobj.first=John',
            const DecodeOptions(allowDots: true, decodeDotInKeys: false)),
        equals({
          'name%2Eobj': {'first': 'John'}
        }),
      );

      // Lowercase variant inside first segment
      expect(
        QS.decode('a%2eb.c=d',
            const DecodeOptions(allowDots: true, decodeDotInKeys: false)),
        equals({
          'a': {
            'b': {'c': 'd'}
          }
        }),
      );
    });

    test(
        "allowDots=true, decodeDotInKeys=true: encoded dots become literal '.' inside a segment (no extra split)",
        () {
      expect(
        QS.decode('name%252Eobj.first=John',
            const DecodeOptions(allowDots: true, decodeDotInKeys: true)),
        equals({
          'name.obj': {'first': 'John'}
        }),
      );

      // Double-encoded single segment becomes a literal dot after post-split mapping
      expect(
        QS.decode('a%252Eb=c',
            const DecodeOptions(allowDots: true, decodeDotInKeys: true)),
        equals({'a.b': 'c'}),
      );

      // Lowercase mapping as well (inside brackets)
      expect(
        QS.decode('a[%2e]=x',
            const DecodeOptions(allowDots: true, decodeDotInKeys: true)),
        equals({
          'a': {'.': 'x'}
        }),
      );
    });

    test(
        'bracket segment: %2E mapped based on decodeDotInKeys; case-insensitive',
        () {
      // When disabled, percent-decoding inside brackets yields '.' (no extra split)
      expect(
        QS.decode('a[%2E]=x',
            const DecodeOptions(allowDots: false, decodeDotInKeys: false)),
        equals({
          'a': {'.': 'x'}
        }),
      );
      expect(
        QS.decode('a[%2e]=x',
            const DecodeOptions(allowDots: true, decodeDotInKeys: false)),
        equals({
          'a': {'.': 'x'}
        }),
      );

      // When enabled, convert to '.' regardless of case
      expect(
        QS.decode('a[%2E]=x',
            const DecodeOptions(allowDots: true, decodeDotInKeys: true)),
        equals({
          'a': {'.': 'x'}
        }),
      );

      // Invalid combo: allowDots=false with decodeDotInKeys=true should throw
      expect(
        () => QS.decode(
            'a[%2e]=x', DecodeOptions(allowDots: false, decodeDotInKeys: true)),
        throwsA(anyOf(
          isA<ArgumentError>(),
          isA<AssertionError>(),
        )),
      );
    });

    test("bare-key (no '='): behavior matches key decoding path", () {
      // allowDots=false → %2E decodes to '.'; no splitting because allowDots=false
      expect(
        QS.decode(
          'a%2Eb',
          const DecodeOptions(
            allowDots: false,
            decodeDotInKeys: false,
            strictNullHandling: true,
          ),
        ),
        equals({'a.b': null}),
      );

      // allowDots=true & decodeDotInKeys=false → keep %2E inside key segment (split into a nested map)
      expect(
        QS.decode('a%2Eb',
            const DecodeOptions(allowDots: true, decodeDotInKeys: false)),
        equals({
          'a': {'b': ''}
        }),
      );
    });

    test('depth=0 with allowDots=true: do not split key', () {
      expect(
        QS.decode('a.b=c', const DecodeOptions(allowDots: true, depth: 0)),
        equals({'a[b]': 'c'}),
      );
    });

    test(
        'top-level dot→bracket conversion guardrails: leading/trailing/double dots',
        () {
      // Leading dot: ".a" should yield { "a": ... } when allowDots=true
      expect(
        QS.decode('.a=x',
            const DecodeOptions(allowDots: true, decodeDotInKeys: false)),
        equals({'a': 'x'}),
      );

      // Trailing dot: "a." should NOT create an empty bracket segment; remains literal
      expect(
        QS.decode('a.=x',
            const DecodeOptions(allowDots: true, decodeDotInKeys: false)),
        equals({'a.': 'x'}),
      );

      // Double dots: only the second dot causes a split; the empty middle segment is preserved as a literal dot
      expect(
        QS.decode('a..b=x',
            const DecodeOptions(allowDots: true, decodeDotInKeys: false)),
        equals({
          'a.': {'b': 'x'}
        }),
      );
    });
  });

  group('key splitting: depth remainder & strictDepth (dot + bracket parity)',
      () {
    test(
        'allowDots=true, depth=1: split once, stash remainder as literal bracket string',
        () {
      expect(
        QS.decode('a.b.c=d', const DecodeOptions(allowDots: true, depth: 1)),
        equals({
          'a': {
            'b': {'[c]': 'd'}
          }
        }),
      );
    });

    test(
        'allowDots=true, depth=1: two-segment remainder becomes "[c][d]" literal',
        () {
      expect(
        QS.decode('a.b.c.d=e', const DecodeOptions(allowDots: true, depth: 1)),
        equals({
          'a': {
            'b': {'[c][d]': 'e'}
          }
        }),
      );
    });

    test('strictDepth=true + allowDots=true: well-formed overflow throws', () {
      expect(
        () => QS.decode('a.b.c=d',
            const DecodeOptions(allowDots: true, depth: 1, strictDepth: true)),
        throwsA(isA<RangeError>()),
      );
    });

    test(
        'unterminated bracket group: do not throw even with strictDepth=true; wrap raw remainder',
        () {
      expect(
        QS.decode('a[b[c]=x', const DecodeOptions(depth: 5, strictDepth: true)),
        equals({
          'a': {'[b[c]': 'x'}
        }),
      );
    });
  });

  group('Targeted coverage additions', () {
    test('comma overflow promotes to an indexed map in non-strict mode', () {
      final result = QS.decode(
        'a=1,2,3',
        const DecodeOptions(comma: true, listLimit: 2),
      );

      expect(result['a'], {
        '0': '1',
        '1': '2',
        '2': '3',
      });
      expect(Utils.isOverflow(result['a']), isTrue);
    });

    test('comma splitting throws when limit exceeded in strict mode', () {
      expect(
        () => QS.decode(
          'a=1,2',
          const DecodeOptions(
            comma: true,
            listLimit: 1,
            throwOnLimitExceeded: true,
          ),
        ),
        throwsA(isA<RangeError>()),
      );
    });

    test('GHSA payload throws when list limit is exceeded in strict mode', () {
      final payload =
          'a=${','.padLeft(25, ',')}'; // 25 commas => 26 elements after split.

      expect(
        () => QS.decode(
          payload,
          const DecodeOptions(
            comma: true,
            listLimit: 5,
            throwOnLimitExceeded: true,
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

    test('GHSA payload remains bounded in non-strict mode', () {
      final payload =
          'a=${','.padLeft(25, ',')}'; // 25 commas => 26 elements after split.
      final result = QS.decode(
        payload,
        const DecodeOptions(
          comma: true,
          listLimit: 5,
        ),
      );

      final aValue = result['a'] as Map<String, dynamic>;
      expect(aValue.length, 26);
      expect(Utils.isOverflow(aValue), isTrue);
    });

    test('strict depth throws when additional bracket groups remain', () {
      expect(
        () => QS.decode(
          'a[b][c][d]=1',
          const DecodeOptions(depth: 2, strictDepth: true),
        ),
        throwsA(isA<RangeError>()),
      );
    });

    test('non-strict depth keeps remainder as literal bracket segment', () {
      final decoded = QS.decode(
        'a[b][c][d]=1',
        const DecodeOptions(depth: 2),
      );

      expect(
          decoded,
          equals({
            'a': {
              'b': {
                'c': {'[d]': '1'}
              }
            }
          }));
    });

    test('depth=0 keeps the original key intact (strictDepth ignored)', () {
      final decoded = QS.decode(
        'a[b]=1',
        const DecodeOptions(depth: 0, strictDepth: true),
      );

      expect(decoded, equals({'a[b]': '1'}));
    });

    test('depth=0 keeps the original key intact', () {
      final decoded = QS.decode(
        'a[b]=1',
        const DecodeOptions(depth: 0),
      );

      expect(decoded, equals({'a[b]': '1'}));
    });

    test('parameterLimit < 1 coerces to zero and triggers argument error', () {
      expect(
        () => QS.decode(
          'a=b',
          const DecodeOptions(parameterLimit: 0.5),
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('allowDots accepts hyphen-prefixed segments as identifiers', () {
      expect(
        QS.decode('a.-foo=1', const DecodeOptions(allowDots: true)),
        equals({
          'a': {'-foo': '1'}
        }),
      );
    });

    // Expected values in this block are from Node qs 6.17.2.
    test('allowDots splits before any character except "." and "["', () {
      const DecodeOptions options = DecodeOptions(allowDots: true);
      final Map<String, Map<String, dynamic>> cases = {
        'a.@foo=1': {
          'a': {'@foo': '1'}
        },
        'a.b.@c=1': {
          'a': {
            'b': {'@c': '1'}
          }
        },
        'a.b.@c.d=1': {
          'a': {
            'b': {
              '@c': {'d': '1'}
            }
          }
        },
        'a[b].@c=1': {
          'a': {
            'b': {'@c': '1'}
          }
        },
        'a. b=1': {
          'a': {' b': '1'}
        },
        'a.é=1': {
          'a': {'é': '1'}
        },
        'a.b.é=1': {
          'a': {
            'b': {'é': '1'}
          }
        },
        'a.😀=1': {
          'a': {'😀': '1'}
        },
        'a.%F0%9F%98%80x.y=1': {
          'a': {
            '😀x': {'y': '1'}
          }
        },
        'a.%252fx=1': {
          'a': {'%2fx': '1'}
        },
        'a.%40foo=1': {
          'a': {'@foo': '1'}
        },
        'a.%252Ex=1': {
          'a': {'%2Ex': '1'}
        },
        'a.b.@c=1&a.b.d=2': {
          'a': {
            'b': {'@c': '1', 'd': '2'}
          }
        },
        '.@a=1': {'@a': '1'},
        '[b].@c=1': {
          'b': {'@c': '1'}
        },
        'a.*=1': {
          'a': {'*': '1'}
        },
        'a.]b=1': {
          'a': ['1']
        },
        // A trailing dot and the first of two dots stay literal.
        'a.=1': {'a.': '1'},
        'a.@foo.=1': {
          'a': {'@foo': '1'}
        },
        'a...@b=1': {
          'a..': {'@b': '1'}
        },
      };

      cases.forEach((final String input, final Map<String, dynamic> expected) {
        expect(QS.decode(input, options), equals(expected), reason: input);
      });
    });

    test('decodeDotInKeys reads "%2E" in a segment that starts with "%"', () {
      expect(
        QS.decode('a.%252Ex=1', const DecodeOptions(decodeDotInKeys: true)),
        equals({
          'a': {'.x': '1'}
        }),
      );
    });

    test('allowDots counts such a segment towards depth', () {
      expect(
        QS.decode(
          'a.@b.@c.@d=1',
          const DecodeOptions(allowDots: true, depth: 1),
        ),
        equals({
          'a': {
            '@b': {'[@c][@d]': '1'}
          }
        }),
      );
      expect(
        QS.decode('a.@b.@c=1', const DecodeOptions(allowDots: true, depth: 0)),
        equals({'a[@b][@c]': '1'}),
      );
      expect(
        () => QS.decode(
          'a.@b.@c=1',
          const DecodeOptions(allowDots: true, depth: 1, strictDepth: true),
        ),
        throwsA(isA<RangeError>()),
      );
    });

    test('allowDots reads lists from dot segments', () {
      const DecodeOptions options = DecodeOptions(allowDots: true);

      expect(
        QS.decode('a.0=x&a.1=y', options),
        equals({
          'a': ['x', 'y']
        }),
      );
      expect(
        QS.decode('a.@0=1', options),
        equals({
          'a': {'@0': '1'}
        }),
      );
      expect(
        QS.decode('a.0.@b=x&a.0.c=y', options),
        equals({
          'a': [
            {'@b': 'x', 'c': 'y'}
          ]
        }),
      );
    });

    test('allowDots splits the keys of a map input the same way', () {
      expect(
        QS.decode(
          {'a.@foo': '1', 'a.b.é': '2', 'a.b.d': '3'},
          const DecodeOptions(allowDots: true),
        ),
        equals({
          'a': {
            '@foo': '1',
            'b': {'é': '2', 'd': '3'}
          }
        }),
      );
    });
  });

  group('decode depth remainder wrapping (coverage)', () {
    test(
        'wraps excess groups when strictDepth=false (value nested under grouped remainder)',
        () {
      final result = QS.decode(
          'a[b][c][d]=1', const DecodeOptions(depth: 2, strictDepth: false));
      // Structure: a -> b -> c -> [d] = 1 (where [d] literal becomes key '[d]').
      final a = result['a'] as Map;
      final b = a['b'] as Map;
      final c = b['c'] as Map; // remainder first group 'c'
      final dContainer = c['[d]'];
      expect(dContainer, '1');
    });

    test('trailing text after last group is ignored like node qs', () {
      final result = QS.decode(
          'a[b]tail=1', const DecodeOptions(depth: 1, strictDepth: false));
      final a = result['a'] as Map;
      expect(a['b'], '1');
    });
  });

  group('qs v6.17.1 decode parity (Rules B and D)', () {
    test(
        'U3: anchors []= strictly at key/value split and does not gate on parseLists',
        () {
      expect(
        QS.decode(
          'a[b]=1&a[b]=2[]=3',
          const DecodeOptions(duplicates: Duplicates.first),
        ),
        equals({
          'a': {'b': '1'},
        }),
      );
      expect(
        QS.decode(
          'a[b]=1,2[]=3',
          const DecodeOptions(comma: true),
        ),
        equals({
          'a': {
            'b': ['1', '2[]=3'],
          },
        }),
      );
      // Bare a[] (no '=') is still an empty-bracket key, so it combines
      // regardless of `duplicates` (Node qs 6.17.2).
      expect(
        QS.decode(
          'a[]&a[]',
          const DecodeOptions(duplicates: Duplicates.first),
        ),
        equals({
          'a': ['', ''],
        }),
      );
      // Mixed percent-encoded []= combines even when parseLists is false.
      expect(
        QS.decode(
          'a%5B]=1&a[%5d=2',
          const DecodeOptions(
            parseLists: false,
            duplicates: Duplicates.first,
          ),
        ),
        equals({
          'a': {
            '0': ['1', '2'],
          },
        }),
      );
      expect(
        QS.decode(
          'a%5b%5d=1&a%5B%5D=2',
          const DecodeOptions(
            parseLists: false,
            duplicates: Duplicates.last,
          ),
        ),
        equals({
          'a': {
            '0': ['1', '2'],
          },
        }),
      );
    });

    test('U6: allowDots only rewrites top-level dots and clamps stray ]', () {
      expect(
        QS.decode('outer[a.b]=1', const DecodeOptions(allowDots: true)),
        equals({
          'outer': {'a.b': '1'},
        }),
      );
      expect(
        QS.decode('a].b=c', const DecodeOptions(allowDots: true)),
        equals({
          'a]': {'b': 'c'},
        }),
      );
      expect(
        QS.decode('a]].b[c.d]=e', const DecodeOptions(allowDots: true)),
        equals({
          'a]]': {
            'b': {'c.d': 'e'},
          },
        }),
      );
    });

    test('U7: %-free decode fast path handles plain and + tokens', () {
      expect(Utils.decode('plain_text'), equals('plain_text'));
      expect(Utils.decode('hello+world'), equals('hello world'));
      expect(Utils.decode('plain_text', charset: latin1), equals('plain_text'));
      expect(
        Utils.decode('hello+world', charset: latin1),
        equals('hello world'),
      );
    });

    test('U12: ]= split precedence and bracket vs comma nesting cases', () {
      expect(
        QS.decode('a=b[c]=d'),
        equals({
          'a=b': {'c': 'd'},
        }),
      );
      expect(
        // An encoded bracket after the first `=` is data, not a key (6.17.2).
        QS.decode('q=%5B1%5D=2'),
        equals({'q': '[1]=2'}),
      );
      expect(
        QS.decode('role=guest%5Bx%5Dy%5D=z'),
        equals({'role': 'guest[x]y]=z'}),
      );
      expect(
        QS.decode('role=guest%5D=admin'),
        equals({'role': 'guest]=admin'}),
      );
      expect(
        QS.decode('a[]=b,c&a[]=d', const DecodeOptions(comma: true)),
        equals({
          'a': [
            ['b', 'c'],
            'd',
          ],
        }),
      );
      expect(
        QS.decode('a=b,c&a=d', const DecodeOptions(comma: true)),
        equals({
          'a': ['b', 'c', 'd'],
        }),
      );
    });

    test(
        'U16: allows scalars and allowEmptyLists at listLimit <= 0 while rejecting actual lists',
        () {
      for (final limit in [0, -1]) {
        final opts = DecodeOptions(
          listLimit: limit,
          throwOnLimitExceeded: true,
          allowEmptyLists: true,
          comma: true,
        );
        expect(QS.decode('a=b', opts), equals({'a': 'b'}));
        expect(QS.decode('a[]=', opts), equals({'a': []}));
        expect(
          () => QS.decode('a[]=b', opts),
          throwsA(isA<RangeError>()),
          reason: 'a[]=b must throw at listLimit=$limit',
        );
        expect(
          () => QS.decode('a[0]=b', opts),
          throwsA(isA<RangeError>()),
          reason: 'a[0]=b must throw at listLimit=$limit',
        );
        expect(
          () => QS.decode('a=b,c', opts),
          throwsA(isA<RangeError>()),
          reason: 'a=b,c must throw at listLimit=$limit',
        );
        expect(
          () => QS.decode('a[]=&a[]=', opts),
          throwsA(isA<RangeError>()),
          reason: 'a[]=&a[]= must throw at listLimit=$limit',
        );
        expect(
          () => QS.decode(
            'a[]=',
            DecodeOptions(
              listLimit: limit,
              throwOnLimitExceeded: true,
              allowEmptyLists: false,
            ),
          ),
          throwsA(isA<RangeError>()),
          reason: 'a[]= without allowEmptyLists must throw at listLimit=$limit',
        );
      }
    });

    test(
        'U16: duplicates first/last allows non-combining scalar after comma list while still rejecting oversized comma group',
        () {
      expect(
        QS.decode(
          'a=x,y&a=z',
          const DecodeOptions(
            comma: true,
            listLimit: 2,
            throwOnLimitExceeded: true,
            duplicates: Duplicates.first,
          ),
        ),
        equals({
          'a': ['x', 'y'],
        }),
      );
      expect(
        QS.decode(
          'a=x,y&a=z',
          const DecodeOptions(
            comma: true,
            listLimit: 2,
            throwOnLimitExceeded: true,
            duplicates: Duplicates.last,
          ),
        ),
        equals({'a': 'z'}),
      );
      expect(
        () => QS.decode(
          'a=1&a=2,3,4',
          const DecodeOptions(
            comma: true,
            listLimit: 2,
            throwOnLimitExceeded: true,
            duplicates: Duplicates.first,
          ),
        ),
        throwsA(isA<RangeError>()),
      );
      expect(
        () => QS.decode(
          'a[]=1&a[]=2&a[]=3',
          const DecodeOptions(
            listLimit: 2,
            throwOnLimitExceeded: true,
            duplicates: Duplicates.first,
          ),
        ),
        throwsA(isA<RangeError>()),
      );
    });

    test(
        'U17: interpretNumericEntities preserves comma lists, falsy custom decoder values, decoded commas, sentinel, and comma-overflow maps',
        () {
      expect(
        QS.decode(
          'a=%26%2344%3B,b',
          const DecodeOptions(
            comma: true,
            charset: latin1,
            interpretNumericEntities: true,
          ),
        ),
        equals({
          'a': [',', 'b'],
        }),
      );
      expect(
        QS.decode(
          'a=,%26%239786%3B',
          const DecodeOptions(
            comma: true,
            charset: latin1,
            interpretNumericEntities: true,
          ),
        ),
        equals({
          'a': ['', '☺'],
        }),
      );
      expect(
        QS.decode(
          'utf8=%26%2310003%3B&a=1,%26%239786%3B',
          const DecodeOptions(
            comma: true,
            charsetSentinel: true,
            interpretNumericEntities: true,
          ),
        ),
        equals({
          'a': ['1', '☺'],
        }),
      );
      expect(
        QS.decode(
          'a=b,c%20d,e%2Bf',
          const DecodeOptions(
            comma: true,
            listLimit: 2,
            charset: latin1,
            interpretNumericEntities: true,
          ),
        ),
        equals({
          'a': {'0': 'b', '1': 'c d', '2': 'e+f'},
        }),
      );
      expect(
        QS.decode(
          'a=null,zero,false,empty,%26%239786%3B&s=zero&f=false',
          DecodeOptions(
            comma: true,
            charset: latin1,
            interpretNumericEntities: true,
            decoder: (String? value, {Encoding? charset, DecodeKind? kind}) {
              if (kind == DecodeKind.key) {
                return Utils.decode(value, charset: charset);
              }
              return switch (value) {
                'null' => null,
                'zero' => 0,
                'false' => false,
                'empty' => '',
                _ => Utils.decode(value, charset: charset),
              };
            },
          ),
        ),
        equals({
          'a': [null, 0, false, '', '☺'],
          's': 0,
          'f': false,
        }),
      );
    });

    test('U18: decodeDotInKeys handles lowercase and uppercase %2e/%2E', () {
      expect(
        QS.decode(
          'a%252eb.c%252Ed=1&e%252Ef.g%252eh=2',
          const DecodeOptions(decodeDotInKeys: true),
        ),
        equals({
          'a.b': {'c.d': '1'},
          'e.f': {'g.h': '2'},
        }),
      );
      expect(
        QS.decode(
          'a[c%252ed]=1&b[e%252Ef]=2',
          const DecodeOptions(decodeDotInKeys: true),
        ),
        equals({
          'a': {'c.d': '1'},
          'b': {'e.f': '2'},
        }),
      );
    });

    test('U20: depth 0 strips only one wrapping bracket pair', () {
      const depthZero = DecodeOptions(depth: 0);
      expect(QS.decode('[a]=b', depthZero), equals({'a': 'b'}));
      expect(
        QS.decode('[[toString]]=foo', depthZero),
        equals({'[toString]': 'foo'}),
      );
      expect(
        QS.decode('x[toString]=foo', depthZero),
        equals({'x[toString]': 'foo'}),
      );
      expect(QS.decode('[abc=v', depthZero), equals({'[abc': 'v'}));
      expect(QS.decode('[a]b=foo', depthZero), equals({'[a]b': 'foo'}));
    });

    test('U23: parseLists false retains outer "0" wrapper on overflow', () {
      expect(
        QS.decode('a[]=b', const DecodeOptions(parseLists: false)),
        equals({
          'a': {'0': 'b'},
        }),
      );
      expect(
        QS.decode(
          'a[]=1&a[]=2&a[]=3',
          const DecodeOptions(parseLists: false, listLimit: 2),
        ),
        equals({
          'a': {
            '0': {'0': '1', '1': '2', '2': '3'},
          },
        }),
      );
    });

    test(
        'U24: interpretNumericEntities handles astral, leading zeros, and 20+ digit overflow safely',
        () {
      expect(
        QS.decode(
          'a=%26%23128512%3B',
          const DecodeOptions(charset: latin1, interpretNumericEntities: true),
        ),
        equals({'a': '😀'}),
      );
      expect(
        Utils.interpretNumericEntities('&#1114111;'),
        equals('\uDBFF\uDFFF'),
      );
      // Above U+10FFFF is not a code point: U+FFFD, as in Node qs 6.17.2
      // (Decision A; it used to stay literal).
      expect(
        Utils.interpretNumericEntities('&#1114112;'),
        equals('\uFFFD'),
      );
      // 20-digit entity that would wrap 64-bit signed int mod 2^64 to 65 ('A') without short-circuit.
      expect(
        Utils.interpretNumericEntities('&#18446744073709551681;'),
        equals('\uFFFD'),
      );
      // 5000-digit entity gives U+FFFD without overflow or big integers.
      final hugeEntity = '&#${'9' * 5000};';
      expect(Utils.interpretNumericEntities(hugeEntity), equals('\uFFFD'));
      // Leading zeros decode normally.
      expect(Utils.interpretNumericEntities('&#0000;'), equals('\x00'));
      expect(
        Utils.interpretNumericEntities('&#0000000000000000000065;'),
        equals('A'),
      );
    });

    test(
        'numeric-root currentListLength enforces list and UTF-16 string length independent of parseLists (D10)',
        () {
      const strict = DecodeOptions(listLimit: 1, throwOnLimitExceeded: true);
      const strictNoLists = DecodeOptions(
        listLimit: 1,
        throwOnLimitExceeded: true,
        parseLists: false,
      );

      for (final DecodeOptions opts in <DecodeOptions>[strict, strictNoLists]) {
        expect(
          () => QS.decode({
            '0[]': [
              ['a', 'b']
            ]
          }, opts),
          throwsRangeError,
        );
        expect(
          () => QS.decode({
            '0[]': ['ab']
          }, opts),
          throwsRangeError,
        );
        expect(
          () => QS.decode({
            '0[]': ['😀']
          }, opts),
          throwsRangeError,
        );
      }

      // Non-canonical, bracketed, non-numeric, or out-of-range parent keys do not trigger false positives
      expect(
        QS.decode({
          '[0][]': [
            ['a', 'b']
          ]
        }, strict),
        equals({
          '0': [
            ['a', 'b']
          ]
        }),
      );
      expect(
        QS.decode({
          'a[0][]': [
            ['a', 'b']
          ]
        }, strict),
        equals({
          'a': [
            [
              ['a', 'b']
            ]
          ]
        }),
      );
      expect(
        QS.decode({
          '00[]': [
            ['a', 'b']
          ]
        }, strict),
        equals({
          '00': [
            ['a', 'b']
          ]
        }),
      );
      expect(
        QS.decode({
          '+0[]': [
            ['a', 'b']
          ]
        }, strict),
        equals({
          '+0': [
            ['a', 'b']
          ]
        }),
      );
      expect(
        QS.decode({
          '9007199254740992[]': [
            ['a', 'b']
          ]
        }, strict),
        equals({
          '9007199254740992': [
            ['a', 'b']
          ]
        }),
      );

      // Non-list/non-string entries and Decision D10 (map "length" / "map[]") yield length 0
      expect(
          QS.decode({
            '0[]': [1]
          }, strict),
          equals({
            '0': [1]
          }));
      expect(
          QS.decode({
            '0[]': [null]
          }, strict),
          equals({
            '0': [null]
          }));
      expect(
          QS.decode({
            '0[]': [true]
          }, strict),
          equals({
            '0': [true]
          }));
      expect(
        QS.decode({
          '0[]': [
            {'a': 1, 'b': 2}
          ]
        }, strict),
        equals({
          '0': [
            {'a': 1, 'b': 2}
          ]
        }),
      );
      expect(
        QS.decode({
          '0[]': [
            {'length': 1}
          ]
        }, strict),
        equals({
          '0': [
            {'length': 1}
          ]
        }),
      );
      expect(
        QS.decode({
          'map[]': ['x']
        }, strict),
        equals({
          'map': ['x']
        }),
      );
    });
  });
}
