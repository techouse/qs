import 'package:qs_dart/src/models/decode_options.dart';
import 'package:qs_dart/src/qs.dart';
import 'package:qs_dart/src/utils.dart';
import 'package:test/test.dart';

void main() {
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
}
