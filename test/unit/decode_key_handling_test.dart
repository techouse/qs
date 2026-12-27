// ignore_for_file: deprecated_member_use_from_same_package

import 'dart:convert';

import 'package:qs_dart/src/enums/decode_kind.dart';
import 'package:qs_dart/src/models/decode_options.dart';
import 'package:qs_dart/src/qs.dart';
import 'package:qs_dart/src/utils.dart';
import 'package:test/test.dart';

void main() {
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
}
