// Regression tests for the Node qs v6.17.2 behaviours (expected values were
// recorded from npm qs@6.17.2). Grouped by the area they exercise.
import 'dart:convert' show Encoding, latin1;

import 'package:qs_dart/qs_dart.dart';
import 'package:qs_dart/src/utils.dart';
import 'package:test/test.dart';

const DecodeOptions _iso = DecodeOptions(
  charset: latin1,
  interpretNumericEntities: true,
);

void main() {
  group('decode: numeric entities (Decision A)', () {
    test('a lone surrogate-half entity decodes to U+FFFD', () {
      for (final String code in <String>[
        '55296', // D800
        '56319', // DBFF
        '56320', // DC00
        '57343', // DFFF
      ]) {
        expect(QS.decode('x=%26%23$code%3B', _iso), <String, dynamic>{
          'x': '�',
        });
      }
      expect(QS.decode('x=a%26%2355357%3Bz', _iso), {'x': 'a�z'});
      expect(QS.decode('x=%26%2356832%3B%26%2355357%3B', _iso), {
        'x': '��',
      });
      expect(QS.decode('x=%26%2355357%3B%26%2365%3B', _iso), {'x': '�A'});
    });

    test('surrogate-pair entities decode wherever they appear', () {
      // high + low written as two entities combine into one code point
      expect(QS.decode('foo=%26%2355357%3B%26%2356832%3B', _iso), {
        'foo': '\u{1F600}',
      });
      // a lone high half before a real pair does not swallow the pair
      expect(QS.decode('x=%26%2355357%3B%26%2355357%3B%26%2356832%3B', _iso), {
        'x': '�\u{1F600}',
      });
      // a pair followed by a stray low half
      expect(QS.decode('x=%26%2355357%3B%26%2356832%3B%26%2356832%3B', _iso), {
        'x': '\u{1F600}�',
      });
      // within a comma-split value each element is decoded on its own
      expect(
        QS.decode(
          'x=%26%2355357%3B,%26%2356832%3B',
          const DecodeOptions(
            charset: latin1,
            comma: true,
            interpretNumericEntities: true,
          ),
        ),
        {
          'x': <String>['�', '�'],
        },
      );
      // an entity-encoded astral character is a single code point
      expect(QS.decode('a=%26%23128512%3B', _iso), {'a': '\u{1F600}'});
    });

    test('a value above U+10FFFF decodes to U+FFFD', () {
      for (final String code in <String>[
        '1114112',
        '1114172',
        '4294967356',
        '99999999999999999999',
      ]) {
        expect(QS.decode('foo=%26%23$code%3B', _iso), {'foo': '�'});
      }
      expect(Utils.interpretNumericEntities('&#1114111;'), '\u{10FFFF}');
    });

    test('a 5,000-digit entity is U+FFFD, quickly and without big numbers', () {
      final Stopwatch sw = Stopwatch()..start();
      final String digits = '9' * 5000;
      expect(Utils.interpretNumericEntities('x&#$digits;y'), 'x�y');
      expect(Utils.interpretNumericEntities('&#${'0' * 5000}65;'), 'A');
      expect(sw.elapsedMilliseconds, lessThan(2000));
    });

    test('the sentinel switches entity decoding on for utf8 ones too', () {
      expect(
        QS.decode(
          'utf8=%26%2310003%3B&x=%26%2355296%3B',
          const DecodeOptions(
            charsetSentinel: true,
            interpretNumericEntities: true,
          ),
        ),
        {'x': '�'},
      );
    });
  });

  group('decode: charset sentinel hex case', () {
    test('recognizes the utf8 sentinel in either hex case', () {
      const DecodeOptions opts = DecodeOptions(
        charsetSentinel: true,
        charset: latin1,
      );
      expect(QS.decode('utf8=%e2%9c%93&a=%C3%B8', opts), {'a': 'ø'});
      expect(QS.decode('utf8=%E2%9c%93&a=%C3%B8', opts), {'a': 'ø'});
      expect(QS.decode('utf8=%E2%9C%93&a=%C3%B8', opts), {'a': 'ø'});
    });

    test('recognizes the iso-8859-1 sentinel in lowercase hex', () {
      expect(
        QS.decode(
          'utf8=%26%2310003%3b&a=%F8',
          const DecodeOptions(charsetSentinel: true),
        ),
        {'a': 'ø'},
      );
    });
  });

  group('decode: key/value split', () {
    test('splits on the first = when encoded brackets come after it', () {
      expect(QS.decode('q=%5B1%5D=2'), {'q': '[1]=2'});
      expect(QS.decode('role=guest%5Bx%5Dy%5D=z'), {'role': 'guest[x]y]=z'});
      expect(QS.decode('role=guest%5D=admin'), {'role': 'guest]=admin'});
      expect(QS.decode('q=x%5B%5D=1'), {'q': 'x[]=1'});
      expect(QS.decode('next=/search?filter%5Bname%5D=x'), {
        'next': '/search?filter[name]=x',
      });
      expect(QS.decode('a=%5Bx%5D=1&b=%5By%5D=2'), {
        'a': '[x]=1',
        'b': '[y]=2',
      });
    });

    test('a group that opens before the first = still ends the key at ]=', () {
      expect(QS.decode('a[>=]=23'), {
        'a': {'>=': '23'},
      });
      expect(QS.decode('a%5B>%5D=23'), {
        'a': {'>': '23'},
      });
      expect(QS.decode('a=b[c]=d'), {
        'a=b': {'c': 'd'},
      });
    });
  });

  group('decode: [] key without =', () {
    test('always combines, regardless of duplicates', () {
      for (final Duplicates dup in Duplicates.values) {
        expect(QS.decode('b[]=1&b[]', DecodeOptions(duplicates: dup)), {
          'b': ['1', ''],
        });
      }
      expect(
        QS.decode(
          'b[]=1&b[]',
          const DecodeOptions(
            duplicates: Duplicates.first,
            strictNullHandling: true,
          ),
        ),
        {
          'b': ['1', null],
        },
      );
      expect(
        QS.decode('[]=1&[]', const DecodeOptions(duplicates: Duplicates.first)),
        {'0': '1', '1': ''},
      );
    });
  });

  group('decode: decodeDotInKeys escape case', () {
    test('keys differing only in the hex case of %2e are the same key', () {
      for (final (Duplicates dup, dynamic expected) in <(Duplicates, dynamic)>[
        (Duplicates.last, 'y'),
        (Duplicates.first, 'x'),
        (Duplicates.combine, <String>['x', 'y']),
      ]) {
        expect(
          QS.decode(
            'a%252eb=x&a%252Eb=y',
            DecodeOptions(decodeDotInKeys: true, duplicates: dup),
          ),
          {'a.b': expected},
        );
      }
      expect(
        QS.decode(
          'a%252eb&a%252Eb=y',
          const DecodeOptions(
            decodeDotInKeys: true,
            duplicates: Duplicates.last,
          ),
        ),
        {'a.b': 'y'},
      );
      expect(
        QS.decode(
          'a.b%252ec=x&a.b%252Ec=y',
          const DecodeOptions(
            allowDots: true,
            decodeDotInKeys: true,
            duplicates: Duplicates.last,
          ),
        ),
        {
          'a': {'b.c': 'y'},
        },
      );
    });
  });

  group('decode: custom decoder returning null for a key', () {
    test('does not reuse the previous key or value', () {
      final Map<String, dynamic> result = QS.decode(
        'a=1&b=2&c=3',
        DecodeOptions(
          decoder: (String? value, {Encoding? charset, DecodeKind? kind}) {
            if (kind == DecodeKind.key && value == 'b') return null;
            return value;
          },
        ),
      );
      expect(result, {'a': '1', 'c': '3'});
    });
  });
}
