// Regression tests for Node qs v6.17.2 behaviours plus explicitly approved
// post-6.17.2 upstream corrections (such as 0ca5fa89 arrival-order folding) and
// documented Dart-native exceptions (`__proto__` is an ordinary key, `Set`s and
// other iterables are lists and are read once, and `Map` keys need not be
// `String`s). Grouped by the area they exercise.
import 'dart:convert' show Encoding, jsonDecode, latin1, utf8;

import 'package:qs_dart/qs_dart.dart';
import 'package:qs_dart/src/models/sparse_list.dart';
import 'package:qs_dart/src/models/undefined.dart';
import 'package:qs_dart/src/utils.dart';
import 'package:test/test.dart';

const DecodeOptions _iso = DecodeOptions(
  charset: latin1,
  interpretNumericEntities: true,
);

void main() {
  group('encode: comma format (Decision B)', () {
    String comma(final Object? value, [final EncodeOptions? opts]) => QS.encode(
          <String, dynamic>{'a': value},
          (opts ?? const EncodeOptions())
              .copyWith(listFormat: ListFormat.comma),
        );

    test('each item is encoded and the separator is a literal comma', () {
      expect(comma(<String>['b', 'c', 'd']), 'a=b,c,d');
      expect(comma(<String>['c,d', 'e']), 'a=c%2Cd,e');
      expect(comma(<String>[',', '', 'c,d%']), 'a=%2C,,c%2Cd%25');
      expect(
        QS.encode(
          {
            'a b': ['c,d', 'e'],
          },
          const EncodeOptions(listFormat: ListFormat.comma),
        ),
        'a%20b=c%2Cd,e',
      );
      expect(
        QS.encode(
          {
            'a': {
              'b': ['c', 'd'],
            },
          },
          const EncodeOptions(listFormat: ListFormat.comma),
        ),
        'a%5Bb%5D=c,d',
      );
    });

    test('works with RFC3986, RFC1738 and WHATWG', () {
      final List<String> v = <String>['b c', 'd,e'];
      expect(
        comma(v, const EncodeOptions(format: Format.rfc3986)),
        'a=b%20c,d%2Ce',
      );
      expect(
        comma(v, const EncodeOptions(format: Format.rfc1738)),
        'a=b+c,d%2Ce',
      );
      expect(
        comma(<String>['~ x', '*'], const EncodeOptions(format: Format.whatwg)),
        'a=%7E+x,*',
      );
      expect(
        comma(
          <String>['*', '~ x'],
          const EncodeOptions(format: Format.whatwg, encode: false),
        ),
        'a=*,~ x',
      );
    });

    test('works with ISO-8859-1', () {
      expect(
        comma(<String>['é', 'ü,'], const EncodeOptions(charset: latin1)),
        'a=%E9,%FC%2C',
      );
      expect(
        comma(
          <String>['(x)', 'y z'],
          const EncodeOptions(charset: latin1, format: Format.rfc3986),
        ),
        'a=%28x%29,y%20z',
      );
    });

    test('works with encodeValuesOnly, encode: false and custom encoders', () {
      expect(
        comma(
          <String>['b', 'c,d'],
          const EncodeOptions(encodeValuesOnly: true),
        ),
        'a=b,c%2Cd',
      );
      expect(
        QS.encode(
          {
            'a b': ['x y', 'z'],
          },
          const EncodeOptions(
            listFormat: ListFormat.comma,
            encodeValuesOnly: true,
          ),
        ),
        'a b=x%20y,z',
      );
      expect(
        comma(<String>['b', 'c,d'], const EncodeOptions(encode: false)),
        'a=b,c,d',
      );
      expect(
        comma(
          <String>['b', 'c'],
          EncodeOptions(
            encoder: (final dynamic v,
                    {final Encoding? charset, final Format? format}) =>
                'e($v)',
          ),
        ),
        'e(a)=e(b),e(c)',
      );
    });

    test('works with commaRoundTrip, strictNullHandling and skipNulls', () {
      expect(
        comma(<String>['b'], const EncodeOptions(commaRoundTrip: true)),
        'a%5B%5D=b',
      );
      expect(
        comma(
          <String>['x', 'y'],
          const EncodeOptions(commaRoundTrip: true),
        ),
        'a=x,y',
      );
      expect(
        comma(<String>['', 'x'], const EncodeOptions(strictNullHandling: true)),
        'a=,x',
      );
      expect(
        comma(
          <String?>[null, 'x'],
          const EncodeOptions(strictNullHandling: true),
        ),
        'a=,x',
      );
      expect(comma(<String?>[null, null]), 'a=,');
      expect(comma(<String?>['b', null, 'c']), 'a=b,,c');
      expect(
        comma(<String?>[null], const EncodeOptions(strictNullHandling: true)),
        'a',
      );
      expect(comma(<String?>[null]), 'a=');
    });

    test('an array of only an empty string is not treated as null', () {
      for (final EncodeOptions opts in const <EncodeOptions>[
        EncodeOptions(strictNullHandling: true),
        EncodeOptions(encodeValuesOnly: true, strictNullHandling: true),
        EncodeOptions(encode: false, strictNullHandling: true),
      ]) {
        expect(comma(<String>[''], opts), 'a=');
      }
      expect(
        comma(
          <String>[''],
          const EncodeOptions(commaRoundTrip: true, strictNullHandling: true),
        ),
        'a%5B%5D=',
      );
      expect(
        comma(<String>['', ''], const EncodeOptions(strictNullHandling: true)),
        'a=,',
      );
      expect(
        comma(<String>['', ''], const EncodeOptions(skipNulls: true)),
        'a=,',
      );
      // `[null]` is still the null value
      expect(comma(<String?>[null], const EncodeOptions(skipNulls: true)), '');
    });

    test('a nested list is joined into one item', () {
      expect(
        comma(<Object>[
          <int>[1, 2],
          3,
        ]),
        'a=1%2C2,3',
      );
      expect(
        comma(
          <Object>[
            <int>[1, 2],
            3,
          ],
          const EncodeOptions(encodeValuesOnly: true),
        ),
        'a=1%2C2,3',
      );
      expect(
        comma(
          <Object>[
            <int>[1, 2],
            3,
          ],
          const EncodeOptions(encode: false),
        ),
        'a=1,2,3',
      );
      expect(
        comma(<Object>[
          <Object?>[null],
        ]),
        'a=',
      );
      expect(comma(<Object>[<Object>[], <Object>[]]), 'a=,');
      expect(
        comma(
          <Object>[
            <String>['x', 'y'],
          ],
          const EncodeOptions(commaRoundTrip: true),
        ),
        'a%5B%5D=x%2Cy',
      );
    });

    test('a DateTime in a nested list is serialized with serializeDate', () {
      final DateTime d0 = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
      final DateTime d1 =
          DateTime.fromMillisecondsSinceEpoch(1000, isUtc: true);
      expect(
        comma(<Object>[
          d0,
          <Object>[d1],
        ]),
        'a=1970-01-01T00%3A00%3A00.000Z,1970-01-01T00%3A00%3A01.000Z',
      );
      expect(
        comma(
          <Object>[
            d0,
            <Object>[d1],
          ],
          EncodeOptions(
            serializeDate: (final DateTime d) => '${d.millisecondsSinceEpoch}',
          ),
        ),
        'a=0,1000',
      );
    });

    test('a nested Set with a date is prepared as a List copy', () {
      final DateTime may = DateTime.utc(2027, 5);
      final DateTime june = DateTime.utc(2027, 6);
      final Set<Object> dated = <Object>{may, june};
      final Set<Object> around = <Object>{
        <Object>[may],
      };
      final Set<Object> plain = <Object>{'x'};
      final List<Object?> given = <Object?>[];

      final String out = comma(
        <Object>[dated, around, plain],
        EncodeOptions(
          serializeDate: (final DateTime d) => '${d.year}',
          encoder: (final dynamic value, {charset, format}) {
            given.add(value);
            return '$value';
          },
        ),
      );

      // A Set would have merged the two equal texts.
      expect(out, endsWith('=[2027, 2027],[[2027]],{x}'));
      final List<Object?> containers = given.sublist(0, 3);
      expect(containers[0], isA<List<dynamic>>());
      expect(containers[1], isA<List<dynamic>>());
      expect(containers[2], same(plain));
      expect(dated, <Object>{may, june});
    });

    test('a list that contains itself renders the inner occurrence as empty',
        () {
      final List<Object?> cyclic = <Object?>['x'];
      cyclic.add(cyclic);
      // As in Node: each item is walked on its own, so the list appears once
      // more before the cycle ends.
      expect(comma(cyclic, const EncodeOptions(encode: false)), 'a=x,x,');
    });

    test('round-trips through decode(comma: true)', () {
      final String qs = comma(<String>['c,d', 'e']);
      expect(
        QS.decode(qs, const DecodeOptions(comma: true)),
        {
          'a': <String>['c,d', 'e'],
        },
      );
    });
  });

  group('encode: ISO-8859-1', () {
    test('writes one numeric entity per code point', () {
      const EncodeOptions iso = EncodeOptions(charset: latin1);
      expect(QS.encode({'a': '\u{1F600}'}, iso), 'a=%26%23128512%3B');
      expect(QS.encode({'a': 'x\uD83Dy'}, iso), 'a=x%26%2365533%3By');
      expect(QS.encode({'a': 'y\uDE00'}, iso), 'a=y%26%2365533%3B');
      expect(QS.encode({'a': 'ć'}, iso), 'a=%26%23263%3B');
      expect(QS.encode({'a': 'é +'}, iso), 'a=%E9%20%2B');
    });

    test('encodes parentheses in every format, matching Node qs 6.17.2', () {
      for (final Format f in <Format>[
        Format.rfc3986,
        Format.rfc1738,
        Format.whatwg,
      ]) {
        expect(
          QS.encode({'a': '(x)'}, EncodeOptions(charset: latin1, format: f)),
          'a=%28x%29',
        );
      }
      expect(
        QS.encode(
          {'a': '(x) y'},
          const EncodeOptions(charset: latin1, format: Format.rfc1738),
        ),
        'a=%28x%29+y',
      );
      // Adjacent Latin-1 and UTF-8 RFC1738 encoding parity checks
      expect(
        QS.encode(
          {'a': 'foo(bar) ~*+@/_-.!'},
          const EncodeOptions(charset: latin1, format: Format.rfc1738),
        ),
        'a=foo%28bar%29+%7E*%2B@/_-.%21',
      );
      expect(
        QS.encode(
          {'a': 'foo(bar) ~*+@/_-.!'},
          const EncodeOptions(charset: utf8, format: Format.rfc1738),
        ),
        'a=foo(bar)+~%2A%2B%40%2F_-.%21',
      );
    });

    test('surrogate-half entities from older output still round-trip', () {
      // older iso-8859-1 output wrote an astral character as two entities
      expect(
        QS.decode(
          'a=%26%2355357%3B%26%2356832%3B',
          const DecodeOptions(charset: latin1, interpretNumericEntities: true),
        ),
        {'a': '\u{1F600}'},
      );
    });
  });

  group('encode: nothing written', () {
    test('charsetSentinel and addQueryPrefix write nothing alone', () {
      expect(
        QS.encode(
          {'a': 'b'},
          const EncodeOptions(charsetSentinel: true, filter: <String>[]),
        ),
        '',
      );
      expect(
        QS.encode(
          {'a': 'b'},
          const EncodeOptions(
            charsetSentinel: true,
            addQueryPrefix: true,
            filter: <String>[],
          ),
        ),
        '',
      );
      expect(
        QS.encode(
          {'a': null},
          const EncodeOptions(addQueryPrefix: true, skipNulls: true),
        ),
        '',
      );
      expect(
        QS.encode(
          const <String, dynamic>{},
          const EncodeOptions(charsetSentinel: true),
        ),
        '',
      );
      expect(
        QS.encode(
          {'': null},
          const EncodeOptions(strictNullHandling: true, addQueryPrefix: true),
        ),
        '',
      );
      expect(
        QS.encode(
          {'': null},
          const EncodeOptions(strictNullHandling: true, charsetSentinel: true),
        ),
        '',
      );
      expect(
        QS.encode(
          {'': null},
          const EncodeOptions(
            strictNullHandling: true,
            addQueryPrefix: true,
            charsetSentinel: true,
          ),
        ),
        '',
      );
      expect(
        QS.encode(
          {'.a': <String, dynamic>{}, '': null},
          const EncodeOptions(
            strictNullHandling: true,
            charsetSentinel: true,
            charset: latin1,
            depth: 1,
          ),
        ),
        '',
      );
    });

    test('the sentinel leads the payload when something is written', () {
      expect(
        QS.encode(
          {'a': 'b'},
          const EncodeOptions(charsetSentinel: true, addQueryPrefix: true),
        ),
        '?utf8=%E2%9C%93&a=b',
      );
      expect(
        QS.encode(
          {'a': 'b'},
          const EncodeOptions(charsetSentinel: true, charset: latin1),
        ),
        'utf8=%26%2310003%3B&a=b',
      );
      expect(
        QS.encode(
          {'': null, 'b': 'c'},
          const EncodeOptions(strictNullHandling: true, addQueryPrefix: true),
        ),
        '?&b=c',
      );
      expect(
        QS.encode(
          {'': null, 'b': 'c'},
          const EncodeOptions(
            strictNullHandling: true,
            addQueryPrefix: true,
            charsetSentinel: true,
          ),
        ),
        '?utf8=%E2%9C%93&&b=c',
      );
      expect(
        QS.encode(
          {'b': 'c', '': null},
          const EncodeOptions(strictNullHandling: true, addQueryPrefix: true),
        ),
        '?b=c&',
      );
    });
  });

  group('encode: filter whitelist', () {
    test('a null entry names no key below the top level either', () {
      expect(
        QS.encode(
          {
            'a': {'b': 1, null: 'bad', 'c': 2},
          },
          const EncodeOptions(filter: <String?>['a', 'b', null, 'c']),
        ),
        'a%5Bb%5D=1&a%5Bc%5D=2',
      );
    });

    test('a null entry is skipped at the top level and below it', () {
      // Node: stringify({a: {b: 1, null: 2}}, {filter: ['a', 'b', null]})
      expect(
        QS.encode(
          {
            'a': {'b': 1, null: 2},
          },
          const EncodeOptions(filter: <String?>['a', 'b', null]),
        ),
        'a%5Bb%5D=1',
      );
      // Node: stringify({a: {null: 'x', b: 'y'}, null: 'z', b: 'w'},
      //   {filter: ['a', null, 'b']})
      expect(
        QS.encode(
          <String, dynamic>{
            'a': {null: 'x', 'b': 'y'},
            'null': 'z',
            'b': 'w',
          },
          const EncodeOptions(filter: <String?>['a', null, 'b']),
        ),
        'a%5Bb%5D=y&b=w',
      );
    });
  });

  // A null key of a nested Map is a real key, written as "null" (base 3.x
  // behaviour). Node expectations use the equivalent string key 'null'.
  group('encode: null keys of nested maps', () {
    test('a nested null key on its own', () {
      expect(
        QS.encode({
          'a': {null: 'x'},
        }),
        'a%5Bnull%5D=x',
      );
    });

    test('a nested null key next to string keys keeps its position', () {
      expect(
        QS.encode({
          'a': {null: 'x', 'b': 'y'},
        }),
        'a%5Bnull%5D=x&a%5Bb%5D=y',
      );
      expect(
        QS.encode({
          'a': {'b': 'y', null: 'x'},
        }),
        'a%5Bb%5D=y&a%5Bnull%5D=x',
      );
    });

    test('null keys at several depths', () {
      expect(
        QS.encode({
          'a': {
            null: {null: 'x'},
            'b': {
              'c': {null: 'y'},
            },
          },
        }),
        'a%5Bnull%5D%5Bnull%5D=x&a%5Bb%5D%5Bc%5D%5Bnull%5D=y',
      );
    });

    test('with allowDots, list values and comma lists', () {
      expect(
        QS.encode(
          {
            'a': {null: 'x'},
          },
          const EncodeOptions(allowDots: true),
        ),
        'a.null=x',
      );
      expect(
        QS.encode({
          'a': {
            null: ['x', 'y'],
          },
        }),
        'a%5Bnull%5D%5B0%5D=x&a%5Bnull%5D%5B1%5D=y',
      );
      expect(
        QS.encode(
          {
            'a': {
              null: ['x', 'y'],
            },
          },
          const EncodeOptions(listFormat: ListFormat.comma),
        ),
        'a%5Bnull%5D=x,y',
      );
    });

    test('with skipNulls, strictNullHandling and encodeValuesOnly', () {
      expect(
        QS.encode(
          {
            'a': {null: 'x'},
          },
          const EncodeOptions(skipNulls: true),
        ),
        'a%5Bnull%5D=x',
      );
      expect(
        QS.encode(
          {
            'a': {null: null},
          },
          const EncodeOptions(skipNulls: true),
        ),
        '',
      );
      expect(
        QS.encode(
          {
            'a': {null: null},
          },
          const EncodeOptions(strictNullHandling: true),
        ),
        'a%5Bnull%5D',
      );
      expect(
        QS.encode(
          {
            'a': {null: 'x'},
          },
          const EncodeOptions(encodeValuesOnly: true),
        ),
        'a[null]=x',
      );
    });

    test('a function filter and a custom encoder see the null key', () {
      final List<String> prefixes = [];
      expect(
        QS.encode(
          {
            'a': {null: 'x'},
          },
          EncodeOptions(
            filter: (prefix, value) {
              prefixes.add(prefix);
              return prefix == 'a[null]' ? 'z' : value;
            },
          ),
        ),
        'a%5Bnull%5D=z',
      );
      expect(prefixes, ['', 'a', 'a[null]']);
      expect(
        QS.encode(
          {
            'a': {null: 'x'},
          },
          EncodeOptions(encoder: (value, {charset, format}) => '<$value>'),
        ),
        '<a[null]>=<x>',
      );
    });

    test('a top-level map writes its null key too', () {
      expect(QS.encode({null: 'x'}), 'null=x');
      expect(QS.encode({null: 'x', 'a': 'b'}), 'null=x&a=b');
    });
  });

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

  group('decode: merge and overflow semantics (recorded from qs 6.17.2)', () {
    // (query, options, expected JSON or null when a RangeError is expected)
    const cases = <(String, DecodeOptions, String?)>[
      ('a=y&a[21]=x', DecodeOptions(), '{"a":{"0":"y","21":"x"}}'),
      ('a[21]=x&a=y', DecodeOptions(), '{"a":{"21":"x","22":"y"}}'),
      (
        'a=y&a[21]=x&a[22]=z',
        DecodeOptions(),
        '{"a":{"0":"y","21":"x","22":"z"}}'
      ),
      ('a=y&a[1]=x', DecodeOptions(listLimit: 2), '{"a":["y","x"]}'),
      (
        'a[]=x&a[]=y&a[]=z',
        DecodeOptions(listLimit: 1),
        '{"a":{"0":"x","1":"y","2":"z"}}'
      ),
      (
        'a[]=1&a[]=2&a[]=3&a[]=4',
        DecodeOptions(listLimit: 2),
        '{"a":{"0":"1","1":"2","2":"3","3":"4"}}'
      ),
      (
        'a[]=1&a[]=2&a[]=3&a[]=4&a=5',
        DecodeOptions(listLimit: 2),
        '{"a":{"0":"1","1":"2","2":"3","3":"4","4":"5"}}'
      ),
      (
        'a=1,2,3&a=4,5',
        DecodeOptions(comma: true, listLimit: 3),
        '{"a":{"0":"1","1":"2","2":"3","3":"4","4":"5"}}'
      ),
      (
        'a=1&a=2,3,4',
        DecodeOptions(comma: true, listLimit: 2),
        '{"a":{"0":"1","1":"2","2":"3","3":"4"}}'
      ),
      (
        'a=1,2,3,4&a=5',
        DecodeOptions(comma: true, listLimit: 2),
        '{"a":{"0":"1","1":"2","2":"3","3":"4","4":"5"}}'
      ),
      (
        'a[]=1,2,3',
        DecodeOptions(comma: true, listLimit: 2),
        '{"a":[["1","2","3"]]}'
      ),
      (
        'a=x&a[b]=1&a[c]=2&[a]=y',
        DecodeOptions(listLimit: 2),
        '{"a":{"0":"x","1":{"b":"1"},"2":"y","c":"2"}}'
      ),
      (
        'a=x&a[b]=1&a[c]=2&[a]=y',
        DecodeOptions(listLimit: 2, throwOnLimitExceeded: true),
        null
      ),
      ('a[b]=1&a=x&[a]=y', DecodeOptions(), '{"a":[{"b":"1"},"x","y"]}'),
      (
        'a[b]=1&a=x&a[c]=2&[a]=y',
        DecodeOptions(),
        '{"a":{"0":{"b":"1"},"1":"x","2":"y","c":"2"}}'
      ),
      (
        'a=x&a[b]=1&[a]=y&a[c]=2',
        DecodeOptions(),
        '{"a":{"0":"x","1":{"b":"1"},"2":"y","c":"2"}}'
      ),
      (
        'a=x&a[b]=1&[a]=y&a[c]=2',
        DecodeOptions(strictMerge: false),
        '{"a":{"0":"x","1":{"b":"1"},"2":"y","c":"2"}}'
      ),
      ('m[a]=1&m=', DecodeOptions(), '{"m":[{"a":"1"},""]}'),
      ('m=&m[a]=1', DecodeOptions(), '{"m":["",{"a":"1"}]}'),
      (
        'm[a]=1&m',
        DecodeOptions(strictNullHandling: true),
        '{"m":[{"a":"1"},null]}'
      ),
      (
        'm&m[a]=1',
        DecodeOptions(strictNullHandling: true),
        '{"m":[null,{"a":"1"}]}'
      ),
      ('m[a]=1&m=0', DecodeOptions(), '{"m":[{"a":"1"},"0"]}'),
      ('m[a]=1&m=false', DecodeOptions(), '{"m":[{"a":"1"},"false"]}'),
      ('a[1]=x&a=y&a[3]=z', DecodeOptions(), '{"a":["x","y","z"]}'),
      (
        'a=s&a[2]=x&a[4]=z',
        DecodeOptions(listLimit: 3),
        '{"a":{"0":"s","3":"x","4":"z"}}'
      ),
      ('a[]=x&a[]=y', DecodeOptions(listLimit: 0), '{"a":{"0":"x","1":"y"}}'),
      (
        'a[]=x&a[]=y&a=z',
        DecodeOptions(listLimit: 1),
        '{"a":{"0":"x","1":"y","2":"z"}}'
      ),
      ('a[21]=x&a[]=y', DecodeOptions(), '{"a":{"0":"y","21":"x"}}'),
      (
        'a[21]=x&[a]=y&a[]=z',
        DecodeOptions(),
        '{"a":{"0":"z","21":"x","22":"y"}}'
      ),
      ('a[]&a[]', DecodeOptions(), '{"a":["",""]}'),
      ('a[]&a[]', DecodeOptions(strictNullHandling: true), '{"a":[null,null]}'),
      ('a[]=&a[]', DecodeOptions(strictNullHandling: true), '{"a":["",null]}'),
      ('a[]=1&a[]&a[]=2', DecodeOptions(), '{"a":["1","","2"]}'),
      ('a=&a=', DecodeOptions(), '{"a":["",""]}'),
      ('a=1&a=&a=2', DecodeOptions(), '{"a":["1","","2"]}'),
      ('a[b]=1&a=&a[b]=2', DecodeOptions(), '{"a":[{"b":["1","2"]},""]}'),
      ('a=0&a[b]=1', DecodeOptions(), '{"a":["0",{"b":"1"}]}'),
      ('a=false&a[b]=1', DecodeOptions(), '{"a":["false",{"b":"1"}]}'),
      ('a[b]=1&a=false', DecodeOptions(), '{"a":[{"b":"1"},"false"]}'),
    ];
    for (final (query, options, expected) in cases) {
      test('$query ${options.listLimit}/${options.throwOnLimitExceeded}', () {
        if (expected == null) {
          expect(() => QS.decode(query, options), throwsA(isA<RangeError>()));
        } else {
          expect(QS.decode(query, options), equals(jsonDecode(expected)));
        }
      });
    }
  });

  // Upstream 33059e1 (after 6.17.2): a key sent both plain and with `[]`.
  // Expected values are Node qs 6.17.2's. Cases needing options added after
  // 6.17.2, Symbol keys or JavaScript prototype keys are not ported.
  group('decode: plain and [] spellings of one key (upstream 33059e1)', () {
    test('the spellings combine in order, as in Node', () {
      expect(QS.decode('a[]=x&a[]=z&a=y'), {
        'a': ['x', 'z', 'y'],
      });
      expect(
        QS.decode('a[]=x&a=y', const DecodeOptions(depth: 0)),
        {'a[]': 'x', 'a': 'y'},
      );
      expect(
        QS.decode('a[]&a=x', const DecodeOptions(allowEmptyLists: true)),
        {
          'a': ['x'],
        },
      );
      expect(QS.decode('a[0]=x&a[0][]=y'), {
        'a': [
          'x',
          ['y'],
        ],
      });
      expect(QS.decode('a[]=x&a[][]=y'), {
        'a': ['x', 'y'],
      });
      expect(QS.decode('a[][b]=x&a[][b][]=y'), {
        'a': [
          {
            'b': ['x', 'y'],
          },
        ],
      });
      expect(QS.decode('a[]x=v0&a[1]=v1&a[]x[]=v2'), {
        'a': ['v0', 'v1', 'v2'],
      });
    });

    test('a named sibling turns the list into a map', () {
      expect(QS.decode('a[]=x&a=y&a[b]=z'), {
        'a': {'0': 'x', '1': 'y', 'b': 'z'},
      });
      expect(
        QS.decode('a[]=x&a=y&a.b=z', const DecodeOptions(allowDots: true)),
        {
          'a': {'0': 'x', '1': 'y', 'b': 'z'},
        },
      );
    });

    test('a comma group past the limit, a duplicate and a [] value', () {
      expect(
        QS.decode(
          'a=x,y&a=z&a[]=w',
          const DecodeOptions(comma: true, listLimit: 1),
        ),
        {
          'a': {'0': 'x', '1': 'y', '2': 'z', '3': 'w'},
        },
      );
    });

    test('a key the decoder renames joins the other spellings', () {
      expect(
        QS.decode(
          'a[]=1&b=2&b[]=3',
          DecodeOptions(
            decoder: (value, {charset, kind}) {
              final dynamic decoded = Utils.decode(value, charset: charset);
              return kind == DecodeKind.key && decoded == 'a[]' ? 'b' : decoded;
            },
          ),
        ),
        {
          'b': ['1', '2', '3'],
        },
      );
    });

    test('strictDepth still throws for another key', () {
      expect(
        () => QS.decode(
          'a[]=x&a=y&b[c][d]=1',
          const DecodeOptions(depth: 1, strictDepth: true),
        ),
        throwsA(isA<RangeError>()),
      );
    });

    test('a list the decoder returns twice is not mutated', () {
      final List<String> shared = ['s'];
      // Updated from Node qs 6.17.2 (['s', 's', 'x']) to upstream 0ca5fa89 (['s', 'x', 's']).
      expect(
        QS.decode(
          'a=S&a[]=x&a=S',
          DecodeOptions(
            decoder: (value, {charset, kind}) =>
                kind == DecodeKind.value && value == 'S' ? shared : value,
          ),
        ),
        {
          'a': ['s', 'x', 's'],
        },
      );
      expect(shared, ['s']);
    });
  });

  group('decode: plain and [] values keep input order (upstream 0ca5fa89)', () {
    test('interleaved plain and [] spellings keep arrival order', () {
      expect(QS.decode('a[]=x&a=y&a[]=z'), {
        'a': ['x', 'y', 'z'],
      });
      expect(QS.decode('a=x&a[]=y&a=z'), {
        'a': ['x', 'y', 'z'],
      });
      expect(QS.decode('a[]=x&a=y&a[]=z&a[]=w'), {
        'a': ['x', 'y', 'z', 'w'],
      });
      expect(
        QS.decode('a[]=x&a=y&a[]=z', const DecodeOptions(listLimit: 1)),
        {
          'a': {'0': 'x', '1': 'y', '2': 'z'},
        },
      );
      expect(
        QS.decode('a=x&a[]=y&a=z&a=w', const DecodeOptions(listLimit: 1)),
        {
          'a': {'0': 'x', '1': 'y', '2': 'z', '3': 'w'},
        },
      );
      expect(QS.decode('a[b]=x&a[b][]=y&a[b]=z'), {
        'a': {
          'b': ['x', 'y', 'z'],
        },
      });
      expect(
        QS.decode(
          'a[x]&a[x][]&a[x]=',
          const DecodeOptions(strictNullHandling: true),
        ),
        {
          'a': {
            'x': [null, null, ''],
          },
        },
      );
      expect(
        QS.decode('a=v0&a[]=v1,v2&a=v3', const DecodeOptions(comma: true)),
        {
          'a': [
            'v0',
            ['v1', 'v2'],
            'v3',
          ],
        },
      );
      // Insulate log entries from in-place duplicate growth on comma/wrapped lists.
      expect(
        QS.decode('a=1,2&a[]=x&a=3', const DecodeOptions(comma: true)),
        {
          'a': ['1', '2', 'x', '3'],
        },
      );
      expect(
        QS.decode('a[]=1,2&a=x&a[]=3,4', const DecodeOptions(comma: true)),
        {
          'a': [
            ['1', '2'],
            'x',
            ['3', '4'],
          ],
        },
      );
      expect(
        QS.decode(
          'a=1,2,3&a[]=x&a=y',
          const DecodeOptions(comma: true, listLimit: 2),
        ),
        {
          'a': {'0': '1', '1': '2', '2': '3', '3': 'x', '4': 'y'},
        },
      );
      expect(QS.decode('b=x&b[]=y&b=z&=w'), {
        'b': ['x', 'y', 'z'],
      });
      expect(
        QS.decode('a.b=x&a.b[]=y&a.b=z', const DecodeOptions(allowDots: true)),
        {
          'a': {
            'b': ['x', 'y', 'z'],
          },
        },
      );
      expect(
        QS.decode(
          'a[b%252ec]=x&a[b%252Ec][]=y&a[b%252ec]=z',
          const DecodeOptions(decodeDotInKeys: true),
        ),
        {
          'a': {
            'b.c': ['x', 'y', 'z'],
          },
        },
      );
      expect(
        QS.decode('a[]&a=x&a[]=y', const DecodeOptions(allowEmptyLists: true)),
        {
          'a': ['', 'x', 'y'],
        },
      );
      expect(
        QS.decode(
          'a[]&a=x&a[]',
          const DecodeOptions(allowEmptyLists: true, strictNullHandling: true),
        ),
        {
          'a': [null, 'x', null],
        },
      );
      expect(
        QS.decode('a=x&a[]=y&a=z', const DecodeOptions(listLimit: 0)),
        {
          'a': {'0': 'x', '1': 'y', '2': 'z'},
        },
      );
      expect(QS.decode('5[]=x&b=1&5=y'), {
        '5': ['x', 'y'],
        'b': '1',
      });
      expect(QS.decode('a[\u0661]=x&a[\u0661][]=y&a[\u0661]=z'), {
        'a': {
          '\u0661': ['x', 'y', 'z'],
        },
      });
      // Dart treats prototype-named keys and substrings uniformly as ordinary keys.
      expect(QS.decode('__proto__[]=x&__proto__=y&__proto__[]=z'), {
        '__proto__': ['x', 'y', 'z'],
      });
      expect(QS.decode('x__proto__y=1&x__proto__y[]=2&x__proto__y=3'), {
        'x__proto__y': ['1', '2', '3'],
      });
    });

    test('preserves non-folding controls and survivor key insertion order', () {
      expect(
        QS.decode(
          'a[]=x&a=y&a[]=z',
          const DecodeOptions(duplicates: Duplicates.first),
        ),
        {
          'a': ['x', 'z', 'y'],
        },
      );
      expect(
        QS.decode(
          'a=x&a[]=y&a=z',
          const DecodeOptions(duplicates: Duplicates.last),
        ),
        {
          'a': ['z', 'y'],
        },
      );
      expect(
        QS.decode('a=x&a[]=y&a=z', const DecodeOptions(parseLists: false)),
        {
          'a': {
            '0': ['x', 'y'],
            '1': 'z',
          },
        },
      );
      expect(
        QS.decode(
          'a[]&a=x',
          const DecodeOptions(allowEmptyLists: true, strictNullHandling: true),
        ),
        {
          'a': ['x'],
        },
      );
      expect(QS.decode('a[0]=x&a[0][]=y&a[0]=z'), {
        'a': [
          ['x', 'z', 'y'],
        ],
      });
      expect(QS.decode('a[01]=x&a[01][]=y&a[01]=z'), {
        'a': {
          '01': ['x', 'z', 'y'],
        },
      });
      expect(QS.decode('a=w&a[b]=x&a[b][]=y&a[b]=z'), {
        'a': {
          '0': 'w',
          '1': {
            'b': ['x', 'z'],
          },
          'b': ['y'],
        },
      });
      expect(
        QS.decode('a[b]=x&a[b][]=y&a[b]=z', const DecodeOptions(depth: 1)),
        {
          'a': {
            'b': {'0': 'x', '1': 'z', '[]': 'y'},
          },
        },
      );
      expect(QS.decode('a[]=x&a=y&a[]=z&a[b]=w'), {
        'a': {'0': 'x', '1': 'z', '2': 'y', 'b': 'w'},
      });
      expect(QS.decode('a[][b]=x&a[][b][]=y&a[][b]=z'), {
        'a': [
          {
            'b': ['x', 'z', 'y'],
          },
        ],
      });

      final Map<String, dynamic> r1 = QS.decode('a[]=x&b=1&a=y&a[]=z&c=2');
      expect(r1.keys.toList(), ['a', 'b', 'c']);
      expect(r1, {
        'a': ['x', 'y', 'z'],
        'b': '1',
        'c': '2',
      });

      final Map<String, dynamic> r2 = QS.decode('b=1&a=x&c=2&a[]=y&a=z');
      expect(r2.keys.toList(), ['b', 'a', 'c']);
      expect(r2, {
        'b': '1',
        'a': ['x', 'y', 'z'],
        'c': '2',
      });

      final Map<String, dynamic> multi =
          QS.decode('p[]=1&q=a&p=2&r=ok&q[]=b&p[]=3&q=c');
      expect(multi.keys.toList(), ['p', 'q', 'r']);
      expect(multi, {
        'p': ['1', '2', '3'],
        'q': ['a', 'b', 'c'],
        'r': 'ok',
      });
    });

    test(
        'handles renaming and numeric decoders, strict errors, and borrowed containers',
        () {
      expect(
        QS.decode(
          'a[]=1&a=2&x=3',
          DecodeOptions(
            decoder: (value, {charset, kind}) {
              final dynamic decoded = Utils.decode(value, charset: charset);
              return kind == DecodeKind.key && decoded == 'x' ? 'a[]' : decoded;
            },
          ),
        ),
        {
          'a': ['1', '2', '3'],
        },
      );

      expect(
        QS.decode(
          '5[]=x&n=y&5[]=z',
          DecodeOptions(
            decoder: (value, {charset, kind}) {
              final dynamic decoded = Utils.decode(value, charset: charset);
              return kind == DecodeKind.key && decoded == 'n' ? 5 : decoded;
            },
          ),
        ),
        {
          '5': ['x', 'y', 'z'],
        },
      );

      expect(
        () => QS.decode(
          'a=x&a[]=y&a=z',
          const DecodeOptions(listLimit: 2, throwOnLimitExceeded: true),
        ),
        throwsA(isA<RangeError>()),
      );
      expect(
        () => QS.decode(
          'a[]=x&a=y&b[c][d]=1',
          const DecodeOptions(
            depth: 1,
            strictDepth: true,
            listLimit: 1,
            throwOnLimitExceeded: true,
          ),
        ),
        throwsA(
          isA<RangeError>().having(
            (e) => e.message.toString(),
            'message',
            contains('List limit exceeded'),
          ),
        ),
      );
      expect(
        () => QS.decode(
          'b[c][d]=1&a[]=x&a=y',
          const DecodeOptions(
            depth: 1,
            strictDepth: true,
            listLimit: 1,
            throwOnLimitExceeded: true,
          ),
        ),
        throwsA(
          isA<RangeError>().having(
            (e) => e.message.toString(),
            'message',
            contains('Input depth exceeded'),
          ),
        ),
      );

      final List<String> unmodifiable = List<String>.unmodifiable(['E']);
      expect(
        QS.decode(
          'a=S&a[]=x&a=S',
          DecodeOptions(
            decoder: (value, {charset, kind}) =>
                kind == DecodeKind.value && value == 'S' ? unmodifiable : value,
          ),
        ),
        {
          'a': ['E', 'x', 'E'],
        },
      );

      final dynamic borrowedOverflow = QS.decode(
        'a=1,2',
        const DecodeOptions(comma: true, listLimit: 1),
      )['a'];
      expect(
        QS.decode(
          'a=B&a[]=x&a=y',
          DecodeOptions(
            listLimit: 1,
            decoder: (value, {charset, kind}) =>
                kind == DecodeKind.value && value == 'B'
                    ? borrowedOverflow
                    : value,
          ),
        ),
        {
          'a': {'0': '1', '1': '2', '2': 'x', '3': 'y'},
        },
      );
      expect(borrowedOverflow, {'0': '1', '1': '2'});
    });

    test(
        'snapshots lazy and one-shot iterables once without losing elements or over-iterating',
        () {
      // Later-token sync* generator over a captured iterator (Astra Batch 1 High repro).
      {
        final Iterator<String> it = <String>['x'].iterator;
        Iterable<String> values() sync* {
          while (it.moveNext()) {
            yield it.current;
          }
        }

        expect(
          QS.decode(
            'a=t&a[]=b&a=S',
            DecodeOptions(
              decoder: (value, {charset, kind}) =>
                  kind == DecodeKind.value && value == 'S' ? values() : value,
            ),
          ),
          {
            'a': ['t', 'b', 'x'],
          },
        );
      }

      // First-token sync* generator over a captured iterator.
      {
        final Iterator<String> it = <String>['x'].iterator;
        Iterable<String> values() sync* {
          while (it.moveNext()) {
            yield it.current;
          }
        }

        expect(
          QS.decode(
            'a=S&a[]=b&a=t',
            DecodeOptions(
              decoder: (value, {charset, kind}) =>
                  kind == DecodeKind.value && value == 'S' ? values() : value,
            ),
          ),
          {
            'a': ['x', 'b', 't'],
          },
        );
      }

      // Single-use custom Iterable throwing on a second `.iterator` access.
      Iterable<dynamic> singleUse(final List<dynamic> items) =>
          _SingleUseIterable<dynamic>(items);

      expect(
        QS.decode(
          'a=t&a[]=b&a=S',
          DecodeOptions(
            decoder: (value, {charset, kind}) =>
                kind == DecodeKind.value && value == 'S'
                    ? singleUse(<dynamic>['x'])
                    : value,
          ),
        ),
        {
          'a': ['t', 'b', 'x'],
        },
      );
      expect(
        QS.decode(
          'a=S&a[]=b&a=t',
          DecodeOptions(
            decoder: (value, {charset, kind}) =>
                kind == DecodeKind.value && value == 'S'
                    ? singleUse(<dynamic>['x'])
                    : value,
          ),
        ),
        {
          'a': ['x', 'b', 't'],
        },
      );
      expect(
        QS.decode(
          'a=S&a[]=b',
          DecodeOptions(
            decoder: (value, {charset, kind}) =>
                kind == DecodeKind.value && value == 'S'
                    ? singleUse(<dynamic>['x'])
                    : value,
          ),
        ),
        {
          'a': ['x', 'b'],
        },
      );
      expect(
        QS.decode(
          'a[]=b&a=S',
          DecodeOptions(
            decoder: (value, {charset, kind}) =>
                kind == DecodeKind.value && value == 'S'
                    ? singleUse(<dynamic>['x'])
                    : value,
          ),
        ),
        {
          'a': ['b', 'x'],
        },
      );
      expect(
        QS.decode(
          'a=S&a[]=b&a',
          DecodeOptions(
            decoder: (value, {charset, kind}) =>
                kind == DecodeKind.value && value == 'S'
                    ? singleUse(<dynamic>['x'])
                    : value,
          ),
        ),
        {
          'a': ['x', 'b', ''],
        },
      );
      // With `comma: true` and `listLimit: 1`, single-use Iterable still iterates once.
      expect(
        QS.decode(
          'a=S&a[]=b&a=t',
          DecodeOptions(
            comma: true,
            listLimit: 1,
            decoder: (value, {charset, kind}) =>
                kind == DecodeKind.value && value == 'S'
                    ? singleUse(<dynamic>['x', 'y'])
                    : value,
          ),
        ),
        {
          'a': {'0': 'x', '1': 'y', '2': 'b', '3': 't'},
        },
      );

      // Repeatable lazy Iterable with an iteration counter.
      final _CountingIterable<dynamic> counted =
          _CountingIterable<dynamic>(<dynamic>['x']);
      final DecodeOptions countedOpts = DecodeOptions(
        decoder: (value, {charset, kind}) =>
            kind == DecodeKind.value && value == 'S' ? counted : value,
      );

      expect(QS.decode('a=t&a[]=b&a=S', countedOpts), {
        'a': ['t', 'b', 'x'],
      });
      expect(counted.iterations, 1);

      counted.iterations = 0;
      expect(QS.decode('a=S&a[]=b&a=t', countedOpts), {
        'a': ['x', 'b', 't'],
      });
      expect(counted.iterations, 1);

      counted.iterations = 0;
      expect(QS.decode('a=S&a[]=b&a=S', countedOpts), {
        'a': ['x', 'b', 'x'],
      });
      expect(counted.iterations, 2);

      // Single-occurrence lazy Iterable on another key stays opaque (0 iterations).
      counted.iterations = 0;
      final Map<String, dynamic> uncombined =
          QS.decode('b=S&a=1&a[]=2&a=3', countedOpts);
      expect(uncombined['a'], ['1', '2', '3']);
      expect(identical(uncombined['b'], counted), isTrue);
      expect(counted.iterations, 0);

      // Raw `[]=` wrapper preserves the inner lazy Iterable without consuming it.
      counted.iterations = 0;
      final Map<String, dynamic> wrapped = QS.decode('a[]=S&a=t', countedOpts);
      final List<dynamic> wrappedList = wrapped['a'] as List<dynamic>;
      expect(wrappedList.length, 2);
      expect(identical(wrappedList[0], counted), isTrue);
      expect(wrappedList[1], 't');
      expect(counted.iterations, 0);

      // Set policy and detached caller ownership of inner containers stay intact.
      final Set<String> sharedSet = <String>{'x'};
      expect(
        QS.decode(
          'a=S&a[]=b&a=t',
          DecodeOptions(
            decoder: (value, {charset, kind}) =>
                kind == DecodeKind.value && value == 'S' ? sharedSet : value,
          ),
        ),
        {
          'a': ['x', 'b', 't'],
        },
      );
      expect(sharedSet, <String>{'x'});

      // Inner identity and detached caller outer-list ownership stay intact.
      final Map<String, dynamic> innerMap = <String, dynamic>{'k': 'v'};
      final Map<String, dynamic> withInner = QS.decode(
        'a=S&a[]=b&a=t',
        DecodeOptions(
          decoder: (value, {charset, kind}) =>
              kind == DecodeKind.value && value == 'S'
                  ? singleUse(<dynamic>[innerMap])
                  : value,
        ),
      );
      expect(withInner, {
        'a': [
          {'k': 'v'},
          'b',
          't',
        ],
      });
      expect(identical((withInner['a'] as List<dynamic>)[0], innerMap), isTrue);

      final List<dynamic> callerList = <dynamic>[innerMap];
      final Map<String, dynamic> withLiveList = QS.decode(
        'a=S&b=S&a[]=T',
        DecodeOptions(
          decoder: (value, {charset, kind}) =>
              kind == DecodeKind.value && value == 'S' ? callerList : value,
        ),
      );
      final List<dynamic> foldedList = withLiveList['a'] as List<dynamic>;
      expect(foldedList, [
        {'k': 'v'},
        'T',
      ]);
      expect(identical(foldedList, callerList), isFalse);
      expect(identical(withLiveList['b'], callerList), isTrue);
      expect(identical(foldedList[0], innerMap), isTrue);
      expect(callerList, [
        {'k': 'v'},
      ]);
    });
  });

  group('decode: object input', () {
    test('comma-split value past listLimit becomes an index object', () {
      expect(
        QS.decode(
          {'a': '1,2,3'},
          const DecodeOptions(comma: true, listLimit: 2),
        ),
        {
          'a': {'0': '1', '1': '2', '2': '3'},
        },
      );
      expect(
        QS.decode(
          {'a': '1,2,3', 'a[]': '4'},
          const DecodeOptions(comma: true, listLimit: 2),
        ),
        {
          'a': {'0': '1', '1': '2', '2': '3', '3': '4'},
        },
      );
    });

    test('falsy value sharing a key with an object is preserved', () {
      expect(
        QS.decode({'m[a]': '1', 'm': 0}),
        {
          'm': [
            {'a': '1'},
            0,
          ],
        },
      );
      expect(
        QS.decode({'m': 0, 'm[a]': '1'}),
        {
          'm': [
            0,
            {'a': '1'},
          ],
        },
      );
      expect(
        QS.decode({'m[a]': '1', 'm': false}),
        {
          'm': [
            {'a': '1'},
            false,
          ],
        },
      );
      expect(
        QS.decode(
          {'m[a]': '1', 'm': null},
          const DecodeOptions(strictNullHandling: true),
        ),
        {
          'm': [
            {'a': '1'},
            null,
          ],
        },
      );
    });

    test('Date and opaque values sharing a key with a bracket key are kept',
        () {
      final date = DateTime.utc(1970);
      for (final strict in [true, false]) {
        final options = DecodeOptions(strictMerge: strict);
        final dateFirst =
            QS.decode({'a': date, 'a[b]': '1'}, options)['a'] as List;
        expect(dateFirst.length, 2);
        expect(dateFirst[0], same(date));
        expect(dateFirst[1], {'b': '1'});

        final dateLast =
            QS.decode({'a[b]': '1', 'a': date}, options)['a'] as List;
        expect(dateLast.length, 2);
        expect(dateLast[0], {'b': '1'});
        expect(dateLast[1], same(date));
      }
    });

    test('merging a cyclic object terminates without mutating the input', () {
      final cyclic = <String, dynamic>{'k': '1'};
      cyclic['self'] = cyclic;
      final out = QS.decode({'a': cyclic, '[a]': cyclic});
      expect((out['a'] as Map).keys, containsAll(['k', 'self']));
      expect(cyclic.keys, ['k', 'self']);
      expect(cyclic['self'], same(cyclic));

      final withExtra = QS.decode({'a': cyclic, 'a[extra]': 'y'})['a'] as Map;
      expect(withExtra['extra'], 'y');
      expect(cyclic.containsKey('extra'), isFalse);
    });

    test('top-level [] and [index] keys colliding with plain numeric keys', () {
      // Recorded against Node qs@6.17.2: colliding plain JS array indices
      // merge in JS key-enumeration order without dropping values.
      expect(
        QS.decode('[]=a&[]=b&1=c'),
        equals({
          '0': 'a',
          '1': ['c', 'b'],
        }),
      );
      expect(
        QS.decode('[]=a&[]=b&0=c&1=d'),
        equals({
          '0': ['c', 'a'],
          '1': ['d', 'b'],
        }),
      );
      expect(
        QS.decode('[]=a&[]=b&1=d&0=c'),
        equals({
          '0': ['c', 'a'],
          '1': ['d', 'b'],
        }),
      );
      expect(
        QS.decode('[]=a&[]=b&[]=e&1=d'),
        equals({
          '0': 'a',
          '1': ['d', 'b'],
          '2': 'e',
        }),
      );
      expect(
        QS.decode('[]=x&0=y'),
        equals({
          '0': ['y', 'x'],
        }),
      );
      expect(
        QS.decode('[0]=x&0=y'),
        equals({
          '0': ['y', 'x'],
        }),
      );
      expect(
        QS.decode('[]=a&[]=b&1=c', const DecodeOptions(listLimit: 0)),
        equals({
          '0': 'a',
          '1': {'0': 'c', '1': 'b'},
        }),
      );
      expect(
        QS.decode('[25]=x&25=y'),
        equals({
          '25': ['y', 'x'],
        }),
      );
      expect(
        QS.decode('[25]=x&a=b'),
        equals({'25': 'x', 'a': 'b'}),
      );
    });
  });

  group('decode: indexed keys (sparse slots), recorded from qs 6.17.2', () {
    // (query, options, expected JSON or null when a RangeError is expected)
    const cases = <(String, DecodeOptions, String?)>[
      ('a[5]=x', DecodeOptions(), '{"a":["x"]}'),
      ('a[3]=x&a[1]=y', DecodeOptions(), '{"a":["y","x"]}'),
      ('a[1]=y&a[3]=x', DecodeOptions(), '{"a":["y","x"]}'),
      ('a[0]=a&a[3]=d&a[1]=b', DecodeOptions(), '{"a":["a","b","d"]}'),
      ('a[2]=c&a[1]=b&a[0]=a', DecodeOptions(), '{"a":["a","b","c"]}'),
      ('a[1][2]=x&a[1][0]=y', DecodeOptions(), '{"a":[["y","x"]]}'),
      (
        'a[2][b]=x&a[2][c]=y&a[1]=z',
        DecodeOptions(),
        '{"a":["z",{"b":"x","c":"y"}]}'
      ),
      (
        'a[b][4]=x&a[b][2]=y&a[c]=1',
        DecodeOptions(),
        '{"a":{"b":["y","x"],"c":"1"}}'
      ),
      ('a=s&a[3]=x&a[1]=y', DecodeOptions(), '{"a":["s","y","x"]}'),
      ('a[3]=x&a=s&a[1]=y', DecodeOptions(), '{"a":["y","x","s"]}'),
      (
        'a[3]=x&a[b]=y&a[1]=z',
        DecodeOptions(),
        '{"a":{"1":"z","3":"x","b":"y"}}'
      ),
      ('a[1]=x&a[1]=y&a[3]=z', DecodeOptions(), '{"a":[["x","y"],"z"]}'),
      ('a[2]=x&a[4]=y&a[2][b]=1', DecodeOptions(), '{"a":["x","y",{"b":"1"}]}'),
      ('a[][3]=x&a[][1]=y', DecodeOptions(), '{"a":["y","x"]}'),
      (
        'a[3][]=x&a[3][]=y&a[1][]=z',
        DecodeOptions(),
        '{"a":[["z"],["x","y"]]}'
      ),
      ('a[19]=x&a[2]=y', DecodeOptions(), '{"a":["y","x"]}'),
      (
        'a[19]=x&a[2]=y&a[20]=z',
        DecodeOptions(),
        '{"a":{"2":"y","19":"x","20":"z"}}'
      ),
      (
        'a[1]=x&a[3]=y&a[5]=z',
        DecodeOptions(listLimit: 2),
        '{"a":{"1":"x","3":"y","5":"z"}}'
      ),
      (
        'a[1]=x&a[3]=y&a[5]=z',
        DecodeOptions(listLimit: 2, throwOnLimitExceeded: true),
        null
      ),
      (
        'a[1]=x&a[3]=y',
        DecodeOptions(listLimit: 2, throwOnLimitExceeded: true),
        null
      ),
      (
        'a[1]=x&a[3]=y',
        DecodeOptions(parseLists: false),
        '{"a":{"1":"x","3":"y"}}'
      ),
      ('a[1]=x&a[3]=y', DecodeOptions(listLimit: 3), '{"a":{"1":"x","3":"y"}}'),
      (
        'a[1]=x&a[2]=y&a[3]=z&a[4]=q',
        DecodeOptions(listLimit: 3),
        '{"a":{"1":"x","2":"y","3":"z","4":"q"}}'
      ),
      (
        'a[0]=x&b[2]=y&c[0][2]=z',
        DecodeOptions(),
        '{"a":["x"],"b":["y"],"c":[["z"]]}'
      ),
    ];
    for (final (query, options, expected) in cases) {
      test('$query ${options.listLimit}/${options.parseLists}', () {
        if (expected == null) {
          expect(() => QS.decode(query, options), throwsA(isA<RangeError>()));
        } else {
          expect(QS.decode(query, options), equals(jsonDecode(expected)));
        }
      });
    }
  });

  group('SparseList', () {
    SparseList sparse(final int index, final dynamic value) =>
        SparseList()..put(index, value);

    test('reads like the Undefined-padded list it stands for', () {
      final list = sparse(3, 'x');
      expect(list.length, 4);
      expect(list.definedCount, 1);
      expect(list.toList(), [
        const Undefined(),
        const Undefined(),
        const Undefined(),
        'x',
      ]);
      expect(() => list[4], throwsRangeError);
    });

    test('writes, grows and shrinks like a list', () {
      final list = sparse(2, 'c')
        ..add('d')
        ..add(const Undefined())
        ..[0] = null;
      expect(list.length, 5);
      expect(list.definedIndices, [0, 2, 3]);
      expect(list.definedValues(), [null, 'c', 'd']);
      list[2] = const Undefined();
      expect(list.definedIndices, [0, 3]);
      list.length = 3;
      expect(list.definedIndices, [0]);
      expect(
          SparseList.from(<dynamic>[const Undefined(), 'b']).definedIndices, [
        1,
      ]);
    });

    test('Utils.merge copies one it does not own', () {
      final source = sparse(2, 'c');
      final merged = Utils.merge(<dynamic>['a', 'b'], source) as List;
      expect(merged, ['a', 'b', 'c']);
      expect(source.length, 3);
      final other = Utils.merge(source, <dynamic>['a', 'b']) as List;
      expect(other, ['a', 'b', 'c']);
      expect(source.definedIndices, [2]);
    });

    test('Utils.compact replaces it with a plain growable list', () {
      final shared = sparse(4, 'x');
      final root = <String, dynamic>{
        'a': shared,
        'b': <dynamic>[sparse(2, sparse(1, 'y'))],
        'c': shared,
      };
      Utils.compact(root);
      expect(root, {
        'a': ['x'],
        'b': [
          [
            ['y'],
          ],
        ],
        'c': ['x'],
      });
      expect(root['a'], isNot(isA<SparseList>()));
      expect(root['c'], same(root['a']));
      (root['a'] as List).add('more');
    });
  });
}

final class _SingleUseIterable<T> extends Iterable<T> {
  _SingleUseIterable(this._items);

  final List<T> _items;
  bool _consumed = false;

  @override
  Iterator<T> get iterator {
    if (_consumed) {
      throw StateError('Iterable can only be iterated once');
    }
    _consumed = true;
    return _items.iterator;
  }
}

final class _CountingIterable<T> extends Iterable<T> {
  _CountingIterable(this._items);

  final List<T> _items;
  int iterations = 0;

  @override
  Iterator<T> get iterator {
    iterations++;
    return _items.iterator;
  }
}
