import 'dart:convert';
import 'dart:typed_data';

import 'package:euc/jis.dart';
import 'package:qs_dart/src/enums/decode_kind.dart';
import 'package:qs_dart/src/models/decode_options.dart';
import 'package:qs_dart/src/qs.dart';
import 'package:qs_dart/src/utils.dart';
import 'package:test/test.dart';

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

void main() {
  group('decode', () {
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
}
