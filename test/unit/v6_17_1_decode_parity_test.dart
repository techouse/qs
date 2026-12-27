import 'dart:convert';

import 'package:qs_dart/src/enums/decode_kind.dart';
import 'package:qs_dart/src/enums/duplicates.dart';
import 'package:qs_dart/src/models/decode_options.dart';
import 'package:qs_dart/src/qs.dart';
import 'package:qs_dart/src/utils.dart';
import 'package:test/test.dart';

void main() {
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
