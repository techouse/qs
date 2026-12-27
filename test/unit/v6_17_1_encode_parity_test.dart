import 'dart:convert' show Encoding, latin1, utf8;

import 'package:qs_dart/qs_dart.dart';
import 'package:qs_dart/src/utils.dart';
import 'package:test/test.dart';

void main() {
  group('qs v6.17.1 encode parity', () {
    test('U8: encodes literal + as %2B in latin1 keys and values', () {
      expect(
        QS.encode({'a+b': 'c+d'}, const EncodeOptions(charset: latin1)),
        equals('a%2Bb=c%2Bd'),
      );
      expect(
        QS.decode(
          QS.encode({'a+b': 'c+d'}, const EncodeOptions(charset: latin1)),
          const DecodeOptions(charset: latin1),
        ),
        equals({'a+b': 'c+d'}),
      );
    });

    test(
        'U9: comma + encodeValuesOnly forwards charset/format and skips null elements',
        () {
      final calls = <(dynamic, Encoding?, Format?)>[];
      final encoded = QS.encode(
        {
          'a': ['b c', null, 'd+e'],
        },
        EncodeOptions(
          listFormat: ListFormat.comma,
          encodeValuesOnly: true,
          charset: latin1,
          format: Format.whatwg,
          encoder: (value, {charset, format}) {
            calls.add((value, charset, format));
            return Utils.encode(value,
                charset: charset ?? utf8, format: format);
          },
        ),
      );
      expect(encoded, equals('a=b+c,,d%2Be'));
      expect(
          calls,
          equals([
            ('b c', latin1, Format.whatwg),
            ('d+e', latin1, Format.whatwg),
          ]));

      expect(
        QS.encode(
          {
            'a': ['b c', 'd+e', '*~()'],
          },
          const EncodeOptions(
            listFormat: ListFormat.comma,
            encodeValuesOnly: true,
            format: Format.whatwg,
          ),
        ),
        equals('a=b+c,d%2Be,*%7E%28%29'),
      );
      expect(
        QS.encode(
          {
            'a': ['b c', 'd+e', null, 'é'],
          },
          const EncodeOptions(
            listFormat: ListFormat.comma,
            encodeValuesOnly: true,
            charset: latin1,
          ),
        ),
        equals('a=b%20c,d%2Be,,%E9'),
      );
      expect(
        QS.encode(
          {
            'a': ['b', 'c'],
          },
          const EncodeOptions(listFormat: ListFormat.comma),
        ),
        equals('a=b,c'),
      );
    });

    test(
        'U10: encodeDotInKeys does not re-encode structural separator dots at depth >= 3',
        () {
      final deep = {
        'a.b': {
          'c.d': {'e.f': 'x'},
        },
      };
      expect(
        QS.encode(
          deep,
          const EncodeOptions(encodeDotInKeys: true, allowDots: true),
        ),
        equals('a%252Eb.c%252Ed.e%252Ef=x'),
      );
      expect(
        QS.encode(
          deep,
          const EncodeOptions(encodeDotInKeys: true, allowDots: false),
        ),
        equals('a%252Eb%5Bc.d%5D%5Be.f%5D=x'),
      );
      expect(
        QS.decode(
          QS.encode(
            deep,
            const EncodeOptions(encodeDotInKeys: true, allowDots: true),
          ),
          const DecodeOptions(decodeDotInKeys: true),
        ),
        equals(deep),
      );

      final seenPrefixes = <String>[];
      expect(
        QS.encode(
          {
            'a': {
              'b': {'c': 'd'},
            },
          },
          EncodeOptions(
            encodeDotInKeys: true,
            allowDots: true,
            filter: (String prefix, dynamic value) {
              seenPrefixes.add(prefix);
              return value;
            },
          ),
        ),
        equals('a.b.c=d'),
      );
      expect(seenPrefixes, equals(['', 'a', 'a.b', 'a.b.c']));
    });

    test(
        'U13: allowEmptyLists encodes and formats prefix while keeping trailing [] literal',
        () {
      expect(
        QS.encode({'a b': []}, const EncodeOptions(allowEmptyLists: true)),
        equals('a%20b[]'),
      );
      expect(
        QS.encode(
          {'a&b=c': []},
          const EncodeOptions(allowEmptyLists: true),
        ),
        equals('a%26b%3Dc[]'),
      );
      expect(
        QS.encode(
          {'a b': []},
          const EncodeOptions(allowEmptyLists: true, format: Format.whatwg),
        ),
        equals('a+b[]'),
      );
      expect(
        QS.encode(
          {'a%20b': []},
          const EncodeOptions(
            allowEmptyLists: true,
            encode: false,
            format: Format.rfc1738,
          ),
        ),
        equals('a+b[]'),
      );
      expect(
        QS.encode(
          {'a%20b': []},
          const EncodeOptions(
            allowEmptyLists: true,
            encodeValuesOnly: true,
            format: Format.rfc1738,
          ),
        ),
        equals('a+b[]'),
      );
      expect(
        QS.encode(
          {'a%20b': []},
          const EncodeOptions(
            allowEmptyLists: true,
            encodeValuesOnly: true,
            format: Format.whatwg,
          ),
        ),
        equals('a+b[]'),
      );
      expect(
        QS.encode(
          {
            'a': {'b c': []},
          },
          const EncodeOptions(allowEmptyLists: true, format: Format.rfc1738),
        ),
        equals('a%5Bb+c%5D[]'),
      );
      expect(
        QS.encode(
          {
            'a': {'b c': []},
          },
          const EncodeOptions(allowEmptyLists: true, encodeValuesOnly: true),
        ),
        equals('a[b c][]'),
      );
    });

    test(
        'U15: Format.whatwg matches URLSearchParams in UTF-8 and Node v6.17.1 in latin1',
        () {
      expect(
        QS.encode(
          {'a': '*~()@/_ +é😀'},
          const EncodeOptions(format: Format.whatwg),
        ),
        equals('a=*%7E%28%29%40%2F_+%2B%C3%A9%F0%9F%98%80'),
      );
      expect(
        QS.encode(
          {'a': '*~()@/_ +é😀'},
          const EncodeOptions(format: Format.whatwg, charset: latin1),
        ),
        equals('a=*%7E%28%29@/_+%2B%E9%26%23128512%3B'),
      );
      // Pin ~, *, () across RFC3986, RFC1738, WHATWG in UTF-8.
      expect(
        QS.encode({'a': '~*() '}, const EncodeOptions(format: Format.rfc3986)),
        equals('a=~%2A%28%29%20'),
      );
      expect(
        QS.encode({'a': '~*() '}, const EncodeOptions(format: Format.rfc1738)),
        equals('a=~%2A()+'),
      );
      expect(
        QS.encode({'a': '~*() '}, const EncodeOptions(format: Format.whatwg)),
        equals('a=%7E*%28%29+'),
      );

      // Verify full ASCII 0x00..0x7F UTF-8 WHATWG unencoded set: A-Za-z0-9-._* + space -> '+'
      for (int cp = 0; cp < 0x80; cp++) {
        final ch = String.fromCharCode(cp);
        final out =
            QS.encode({'k': ch}, const EncodeOptions(format: Format.whatwg));
        final bool unencoded = (cp >= 0x30 && cp <= 0x39) ||
            (cp >= 0x41 && cp <= 0x5A) ||
            (cp >= 0x61 && cp <= 0x7A) ||
            cp == 0x2D ||
            cp == 0x2E ||
            cp == 0x5F ||
            cp == 0x2A;
        final String expectedVal = cp == 0x20
            ? '+'
            : (unencoded
                ? ch
                : '%${cp.toRadixString(16).padLeft(2, '0').toUpperCase()}');
        expect(out, equals('k=$expectedVal'),
            reason: 'ASCII 0x${cp.toRadixString(16)}');
      }
    });

    test(
        'U19: iterable filter is not mutated and applies sort to nested objects and lists',
        () {
      final filter = ['b', 'a', 'd', 'c'];
      final encoded = QS.encode(
        {
          'b': {'d': 1, 'c': 2},
          'a': {'d': 3, 'c': 4},
        },
        EncodeOptions(
          filter: filter,
          sort: (a, b) => a.toString().compareTo(b.toString()),
        ),
      );
      expect(encoded, equals('a%5Bc%5D=4&a%5Bd%5D=3&b%5Bc%5D=2&b%5Bd%5D=1'));
      expect(filter, equals(['b', 'a', 'd', 'c']));

      final listFilter = <dynamic>['a', 1, 0];
      expect(
        QS.encode(
          {
            'a': ['x', 'y'],
          },
          EncodeOptions(
            filter: listFilter,
            sort: (a, b) => a.toString().compareTo(b.toString()),
          ),
        ),
        equals('a%5B0%5D=x&a%5B1%5D=y'),
      );
      expect(listFilter, equals(['a', 1, 0]));
    });
  });
}
