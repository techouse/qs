// Literal non-ASCII characters next to percent escapes: decoded as by
// JavaScript's `decodeURIComponent`. Expected values are from Node qs 6.17.2.

import 'dart:convert' show latin1;

import 'package:qs_dart/qs_dart.dart';
import 'package:qs_dart/src/utils.dart';
import 'package:test/test.dart';

void main() {
  group('decode: literal non-ASCII characters next to percent escapes', () {
    test('decodes the escapes and keeps the characters', () {
      const Map<String, String> cases = {
        'é%20x': 'é x',
        '%20é': ' é',
        'é%C3%A9é': 'ééé',
        'é+%2B+x': 'é + x',
        '中%F0%9F%98%80中': '中😀中',
        '😀%20😀': '😀 😀',
        'é%00': 'é\u0000',
        'é%25': 'é%',
        'é%2520': 'é%20',
      };

      cases.forEach((final String input, final String expected) {
        expect(Utils.decode(input), equals(expected), reason: input);
      });
    });

    test('keeps an escaped U+FEFF, also at the start of a run', () {
      expect(Utils.decode('%EF%BB%BFé'), equals('\uFEFFé'));
      expect(Utils.decode('é%EF%BB%BF'), equals('é\uFEFF'));
      expect(Utils.decode('é%ef%bb%bfx'), equals('é\uFEFFx'));
    });

    test('keeps lone surrogates', () {
      expect(Utils.decode('\uD800%20'), equals('\uD800 '));
      expect(Utils.decode('%20\uDC00'), equals(' \uDC00'));
    });

    test('leaves the whole text undecoded if any escape is malformed', () {
      for (final String input in [
        'é%',
        'é%2',
        'é%zz',
        'é%4é',
        'é%é1',
        'é%C3',
        'é%C3é%A9',
        '%C3é%A9',
        '%C3%A9é%FF',
        'é%20%FF',
        'é%ED%A0%80',
        'é%C0%AF',
      ]) {
        expect(Utils.decode(input), equals(input), reason: input);
      }
      // "+" is still a space.
      expect(Utils.decode('é+%zz'), equals('é %zz'));
    });

    test('latin1 decodes such text too', () {
      expect(Utils.decode('é%20x', charset: latin1), equals('é x'));
      expect(Utils.decode('é%E9', charset: latin1), equals('éé'));
      expect(Utils.decode('é%', charset: latin1), equals('é%'));
      expect(Utils.decode('中%FF+', charset: latin1), equals('中ÿ '));
      expect(Utils.decode('\uD800%41', charset: latin1), equals('\uD800A'));
    });

    test('applies to keys and values', () {
      expect(
        QS.decode('a=é%20x&é%40=1'),
        equals({'a': 'é x', 'é@': '1'}),
      );
      expect(
        QS.decode('é%20[é%20]=é%20'),
        equals({
          'é ': {'é ': 'é '}
        }),
      );
      expect(
        QS.decode('é%5Ba%20%5D=%C3%A9é'),
        equals({
          'é': {'a ': 'éé'}
        }),
      );
      expect(
        QS.decode('é%20.ü%20=1', const DecodeOptions(allowDots: true)),
        equals({
          'é ': {'ü ': '1'}
        }),
      );
      expect(
        QS.decode('é%252E%40.b=1', const DecodeOptions(decodeDotInKeys: true)),
        equals({
          'é.@': {'b': '1'}
        }),
      );
    });

    test('applies to comma lists and without parseLists', () {
      expect(
        QS.decode('a=é%20,b%20é,%20,é%', const DecodeOptions(comma: true)),
        equals({
          'a': ['é ', 'b é', ' ', 'é%']
        }),
      );
      expect(
        QS.decode('é%20=1', const DecodeOptions(parseLists: false)),
        equals({'é ': '1'}),
      );
      expect(
        QS.decode(
          'a[]=é%20&a[]=%20é',
          const DecodeOptions(parseLists: false),
        ),
        equals({
          'a': {
            '0': ['é ', ' é']
          }
        }),
      );
    });
  });
}
