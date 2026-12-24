// Regression tests for the independent review of the Node qs 6.17.2 sync.
// Where Node qs can express a call, the expected value is that of npm qs@6.17.2,
// except where Dart differs:
//
// - as Node's later `main` does: the input order of plain and `[]` values, and
//   the compaction of a list reached from more than one place;
// - lists nested in a comma value count toward `depth`;
// - a strict `listLimit` throws when a custom decoder hands back an overflow map
//   after a plain value of the same key;
// - `Set`s are lists;
// - a map key holding `Undefined` is left out, where Node keeps `undefined`;
// - an overflow map inside a `Map` input stays one, where Node's `qs.parse`
//   drops the mark.
//
// Calls with a `Set` or a lazy `Iterable` as input, or with Dart-only types,
// have no Node form.
import 'dart:collection' show ListBase, SplayTreeMap;
import 'dart:convert' show Encoding, jsonDecode, utf8;
import 'dart:typed_data' show ByteBuffer, Uint8List;

import 'package:qs_dart/qs_dart.dart';
import 'package:qs_dart/src/models/sparse_list.dart';
import 'package:qs_dart/src/models/undefined.dart';
import 'package:qs_dart/src/utils.dart';
import 'package:test/test.dart';

/// A writable list that counts `[]=` calls, standing in for a decoder value the
/// caller still holds.
final class _CountingList extends ListBase<dynamic> {
  _CountingList(this._items);

  final List<dynamic> _items;
  int writes = 0;

  @override
  int get length => _items.length;

  @override
  set length(final int value) {
    writes++;
    _items.length = value;
  }

  @override
  dynamic operator [](final int index) => _items[index];

  @override
  void operator []=(final int index, final dynamic value) {
    writes++;
    _items[index] = value;
  }
}

/// Returns [value] for every value token `w`, and the token otherwise.
DecodeOptions _returning(final Object? value, {final int listLimit = 20}) =>
    DecodeOptions(
      listLimit: listLimit,
      decoder: (v, {charset, kind}) =>
          kind != DecodeKind.key && v == 'w' ? value : v,
    );

void main() {
  group('overflow keeps the destination maximum, not the source maximum', () {
    final rows = <(String, Object, DecodeOptions, String)>[
      (
        'a[] pushes after an index',
        'a[1]=x&a[]=r&a[]=s&a[]=t',
        const DecodeOptions(listLimit: 2),
        '{"a":{"0":"r","1":"x","2":"s","3":"t"}}',
      ),
      (
        'strictMerge: false',
        'a[1]=x&a[]=A&a[]=B&a[]=C',
        const DecodeOptions(listLimit: 2, strictMerge: false),
        '{"a":{"0":"A","1":"x","2":"B","3":"C"}}',
      ),
      (
        'comma group',
        'a[1]=x&a=r,s,t',
        const DecodeOptions(listLimit: 2, comma: true),
        '{"a":{"0":"r","1":"x","2":"s","3":"t"}}',
      ),
      (
        'comma group from object input',
        <String, dynamic>{'a[1]': 'x', 'a': 'r,s,t'},
        const DecodeOptions(listLimit: 2, comma: true),
        '{"a":{"0":"r","1":"x","2":"s","3":"t"}}',
      ),
      (
        'two gaps',
        'a[1]=x&a[3]=z&a[]=r&a[]=s&a[]=t&a[]=u&a[]=v',
        const DecodeOptions(listLimit: 4),
        '{"a":{"0":"r","1":"x","2":"t","3":"z","4":"s","5":"u","6":"v"}}',
      ),
      (
        'late index',
        'a[2]=x&a[]=r&a[]=s&a[]=t&a[]=u',
        const DecodeOptions(listLimit: 3),
        '{"a":{"0":"r","1":"s","2":"x","3":"t","4":"u"}}',
      ),
      (
        'container at the taken slot (child writeback)',
        'a[1][b]=x&a[0]=r&a[1][c]=s&a[]=t&a[]=u',
        const DecodeOptions(listLimit: 2),
        '{"a":{"0":"r","1":{"b":"x","c":"s"},"2":"t","3":"u"}}',
      ),
    ];
    for (final (name, input, options, expected) in rows) {
      test(name, () {
        expect(QS.decode(input, options), jsonDecode(expected));
      });
    }

    test('default limit keeps encounter order', () {
      final query = 'a[1]=x&${List.generate(21, (i) => 'a[]=$i').join('&')}';
      final a = QS.decode(query)['a'] as Map;
      expect(a['0'], '0');
      expect(a['1'], 'x');
      expect([for (var i = 2; i <= 21; i++) a['$i']],
          [for (var i = 1; i <= 20; i++) '$i']);
    });
  });

  group('comma filter replacements are encoded', () {
    String encode(final Object replacement, {final bool valuesOnly = false}) =>
        QS.encode(
          {
            'a': ['b', 'c'],
          },
          EncodeOptions(
            listFormat: ListFormat.comma,
            encodeValuesOnly: valuesOnly,
            filter: (String k, dynamic v) =>
                k == 'a' && v is String ? replacement : v,
          ),
        );

    test('a replaced string is encoded', () {
      expect(encode('d&e=f'), 'a=d%26e%3Df');
    });

    test('a replaced object is encoded', () {
      expect(encode({'x': 'd&e=f'}), 'a%5Bx%5D=d%26e%3Df');
    });

    test('encodeValuesOnly writes a replacement as given, like Node', () {
      expect(encode('d&e=f', valuesOnly: true), 'a=d&e=f');
    });

    test('an unchanged joined value is not encoded twice', () {
      expect(
        QS.encode(
          {
            'a': ['b,c', 'd'],
          },
          EncodeOptions(
            listFormat: ListFormat.comma,
            // Equal text in a new instance still counts as unchanged.
            filter: (String k, dynamic v) =>
                v is String ? String.fromCharCodes(v.codeUnits) : v,
          ),
        ),
        'a=b%2Cc,d',
      );
    });
  });

  group('custom encoders see nested comma values with their types', () {
    String encoder(dynamic v, {Encoding? charset, Format? format}) => v is List
        ? 'LIST'
        : v is Map
            ? 'MAP'
            : Uri.encodeComponent('$v');

    for (final valuesOnly in [true, false]) {
      test('encodeValuesOnly: $valuesOnly', () {
        final options = EncodeOptions(
          listFormat: ListFormat.comma,
          encodeValuesOnly: valuesOnly,
          encoder: encoder,
        );
        expect(
          QS.encode({
            'a': [
              ['x', 'y'],
              'u',
            ],
          }, options),
          'a=LIST,u',
        );
        expect(
          QS.encode({
            'a': [
              {'a': 'b'},
              'u',
            ],
          }, options),
          'a=MAP,u',
        );
      });
    }

    test('dates inside nested lists are serialized before the callback', () {
      final seen = <dynamic>[];
      QS.encode(
        {
          'a': [
            [
              DateTime.utc(1970),
              ['q'],
            ],
            'u',
          ],
        },
        EncodeOptions(
          listFormat: ListFormat.comma,
          serializeDate: (_) => 'D',
          encoder: (v, {charset, format}) {
            seen.add(v);
            return '$v';
          },
        ),
      );
      expect(seen.first, [
        'D',
        ['q'],
      ]);
    });
  });

  group('nested comma traversal', () {
    Object? nested(final int levels) {
      Object? v = 'x';
      for (var i = 0; i < levels; i++) {
        v = [v];
      }
      return v;
    }

    String encode(final Object? v, [final num? depth]) => QS.encode(
          {'a': v},
          depth == null
              ? const EncodeOptions(listFormat: ListFormat.comma)
              : EncodeOptions(listFormat: ListFormat.comma, depth: depth),
        );

    test('counts toward depth', () {
      expect(() => encode(nested(3), 1), throwsRangeError);
      expect(() => encode(nested(2), 1), throwsRangeError);
      expect(encode(nested(2), 2), 'a=x');
      expect(encode(nested(1), 1), 'a=x');
    });

    test('does not overflow the stack', () {
      expect(encode(nested(20000)), 'a=x');
      expect(() => encode(nested(20000), 1), throwsRangeError);
    });

    test('a cycle repeats once before joining as empty, like Node', () {
      final v = <dynamic>['x'];
      v.add(v);
      expect(
        QS.encode(
          {'a': v},
          const EncodeOptions(listFormat: ListFormat.comma, encode: false),
        ),
        'a=x,x,',
      );
      expect(encode(v), 'a=x,x%2C');

      final d = <dynamic>[DateTime.utc(1970)];
      d.add(d);
      expect(
        QS.encode(
          {'a': d},
          EncodeOptions(
            listFormat: ListFormat.comma,
            encode: false,
            serializeDate: (_) => 'D',
          ),
        ),
        'a=D,D,',
      );
    });
  });

  group('decoder values the caller still holds are not written to', () {
    test('a constant list', () {
      expect(QS.decode('a=w', _returning(const <String>['x'])), {
        'a': ['x'],
      });
    });

    test('an unmodifiable list nested in a map', () {
      final value = <String, dynamic>{
        'k': List<String>.unmodifiable(['x']),
      };
      expect(QS.decode('a=w', _returning(value)), {
        'a': {
          'k': ['x'],
        },
      });
    });

    test('a writable list sees no write', () {
      final value = _CountingList(['x', 'y']);
      QS.decode('a=w', _returning(value));
      QS.decode('a=w&[a]=z', _returning(value));
      QS.decode('a=w&a=z', _returning(value));
      expect(value.writes, 0);
      expect(value, ['x', 'y']);
    });

    for (final query in [
      'a=w&[a]=y',
      'a=w&a=y',
      'a=w&a[]=y',
      'a[]=w&a[]=y',
      'a=w&a[b]=y',
      'a[b]=1&a=w&a=y',
    ]) {
      test('an overflow map from an earlier decode: $query', () {
        final held = QS.decode('a[21]=x')['a'] as Map;
        final first = QS.decode(query, _returning(held));
        expect(held, {'21': 'x'});
        expect(first['a'], isNot(same(held)));
        // The copy still behaves as an overflow map.
        expect(QS.decode(query, _returning(held)), first);
      });
    }
  });

  group('no decoder-internal list reaches the caller', () {
    void assertNoInternalLeak(final Object? value) {
      final Set<Object> visited = Set<Object>.identity();
      final List<Object?> stack = <Object?>[value];
      while (stack.isNotEmpty) {
        final Object? current = stack.removeLast();
        expect(current.runtimeType.toString(), isNot(contains('Undefined')));
        expect(current.runtimeType.toString(), isNot(contains('Sparse')));
        if (current is Map && visited.add(current)) {
          stack.addAll(current.values);
        } else if (current is Iterable && visited.add(current)) {
          stack.addAll(current);
        }
      }
    }

    test('a list nested in a caller Set stays growable and drops holes', () {
      final input = <dynamic>{'s'};
      final out = QS.decode({'a': input, 'a[3][4]': 'x'})['a'] as Set;
      assertNoInternalLeak(out);
      final list = out.whereType<List>().single;
      expect(list, equals(['x']));
      list.add('new');
      expect(list, equals(['x', 'new']));
      expect(input, {'s'});
    });

    test('deeper values in a caller Set are growable and hole-free too', () {
      final out = QS.decode({
        'a': <dynamic>{'s'},
        'a[3][4][b][2]': 'x',
      })['a'] as Set;
      assertNoInternalLeak(out);
      final list = out.whereType<List>().single;
      final inner = (list.single as Map)['b'] as List;
      expect(inner, equals(['x']));
      list.add('new');
      inner.add('new');
      expect(inner, equals(['x', 'new']));
    });

    test('returned Set list and unmodifiable copy survive a second decode', () {
      final first = QS.decode(
        {'a': <Object?>{}, 'a[0][12]': 'x'},
        const DecodeOptions(listLimit: 20),
      );
      assertNoInternalLeak(first);
      final List<dynamic> list = (first['a'] as Set).single as List<dynamic>;
      expect(list, equals(['x']));

      final second = QS.decode(
        'b=entry',
        DecodeOptions(
          decoder: (final s, {final charset, final kind}) =>
              kind == DecodeKind.value ? list : s,
        ),
      );
      expect(
          second,
          equals({
            'b': ['x']
          }));
      expect(identical(list, second['b']), isTrue);

      final List<Object?> frozen = List<Object?>.unmodifiable(list);
      final third = QS.decode(
        'b=entry',
        DecodeOptions(
          decoder: (final s, {final charset, final kind}) =>
              kind == DecodeKind.value ? frozen : s,
        ),
      );
      expect(
          third,
          equals({
            'b': ['x']
          }));
      expect(identical(frozen, third['b']), isTrue);
    });

    test('strict limit rejects overflow maps returned by a custom decoder', () {
      final Map<String, dynamic> prior = QS.decode(
        'a[3]=x',
        const DecodeOptions(listLimit: 2),
      );
      for (final int limit in <int>[1, -1]) {
        expect(
          () => QS.decode(
            'a=plain&a=prior',
            DecodeOptions(
              listLimit: limit,
              throwOnLimitExceeded: true,
              decoder: (final s, {final charset, final kind}) =>
                  s == 'prior' && kind == DecodeKind.value ? prior['a'] : s,
            ),
          ),
          throwsRangeError,
        );
      }
      expect(prior['a'], equals({'3': 'x'}));
    });

    test('sparse promotion preserves alias and self-cycle list identity', () {
      final List<Object?> shared = <Object?>['old'];
      final Map<String, dynamic> aliased = QS.decode(
        {'a': shared, 'b': shared, 'a[1500]': 'new'},
        const DecodeOptions(listLimit: 2000),
      );
      expect(identical(aliased['a'], aliased['b']), isTrue);
      expect(aliased['a'], equals(['old', 'new']));
      expect(shared, equals(['old']));

      final List<Object?> cyclic = <Object?>[];
      cyclic.add(cyclic);
      final Map<String, dynamic> cycled = QS.decode(
        {'a': cyclic, 'a[1500]': 'x'},
        const DecodeOptions(listLimit: 2000),
      );
      final List<dynamic> out = cycled['a'] as List<dynamic>;
      expect(identical(out[0], out), isTrue);
      expect(out[1], equals('x'));
    });

    test('allowDots splits segments starting with an encoded dot', () {
      expect(
        QS.decode(
          'a.%252ex=1&a.%252Ex=2',
          const DecodeOptions(allowDots: true, decodeDotInKeys: true),
        ),
        equals({
          'a': {
            '.x': ['1', '2'],
          },
        }),
      );
    });

    test('every list in a decoded result is growable', () {
      for (final query in [
        'a[5]=x',
        'a[5]=x&a[2]=y',
        'a[0]=x&a[1000]=y',
        'a=s&a[5]=x',
        'a[][5]=x',
        'a[3][4][5]=x',
        'a[2]=x&a[b]=y&c[4][d]=z',
      ]) {
        final result = QS.decode(query, const DecodeOptions(listLimit: 2000));
        void check(final Object? value) {
          if (value is Map) {
            value.values.forEach(check);
          } else if (value is List) {
            value.toList().forEach(check);
            expect(
              value.runtimeType.toString(),
              isNot(contains('Sparse')),
              reason: query,
            );
            value.add('new');
          }
        }

        check(result);
      }
    });

    test(
        'promoted sparse alias retains values across b[] and [b] for all destinations and thresholds',
        () {
      const DecodeOptions opts = DecodeOptions(listLimit: 2000);
      for (final int idx in <int>[1, 8, 9, 10, 17, 1500]) {
        for (final String key in <String>['b[]', '[b]']) {
          // Scalar target (Stage C3 High D1 exact repro)
          final List<String> lScalar = <String>['old'];
          expect(
            QS.decode(
              {'a': lScalar, 'a[$idx]': 'new', 'b': 'base', key: lScalar},
              opts,
            ),
            equals({
              'a': ['old', 'new'],
              'b': ['base', 'old', 'new'],
            }),
            reason: 'scalar idx=$idx key=$key',
          );
          expect(lScalar, equals(['old']));

          // Empty and non-empty list targets
          final List<String> lList = <String>['old'];
          expect(
            QS.decode(
              {
                'a': lList,
                'a[$idx]': 'new',
                'b': <String>['base'],
                key: lList,
              },
              opts,
            ),
            equals({
              'a': ['old', 'new'],
              'b': ['base', 'old', 'new'],
            }),
            reason: 'list idx=$idx key=$key',
          );
          expect(lList, equals(['old']));

          // Map target preserves sparse index key
          final List<String> lMap = <String>['old'];
          expect(
            QS.decode(
              {
                'a': lMap,
                'a[$idx]': 'new',
                'b': <String, dynamic>{'p': 'base'},
                key: lMap,
              },
              opts,
            ),
            equals({
              'a': ['old', 'new'],
              'b': {'p': 'base', '0': 'old', '$idx': 'new'},
            }),
            reason: 'map idx=$idx key=$key',
          );
          expect(lMap, equals(['old']));

          // Set target
          final List<String> lSet = <String>['old'];
          final Map<String, dynamic> setRes = QS.decode(
            {
              'a': lSet,
              'a[$idx]': 'new',
              'b': <dynamic>{'base'},
              key: lSet,
            },
            opts,
          );
          expect(setRes['a'], equals(['old', 'new']));
          expect(setRes['b'], equals(<dynamic>{'base', 'old', 'new'}));
          expect(lSet, equals(['old']));
        }
      }
    });

    test(
        'promoted sparse alias preserves b[] snapshot vs [b] live alias without hole padding',
        () {
      const DecodeOptions opts = DecodeOptions(listLimit: 50000);

      // `b[]` takes a detached point-in-time snapshot without padding holes
      final List<String> lSnap = <String>['old'];
      Utils.debugDecodeWork = 0;
      final Map<String, dynamic> snapRes = QS.decode(
        {'a': lSnap, 'a[40000]': 'new', 'b[]': lSnap, 'a[40001]': 'later'},
        opts,
      );
      expect(snapRes['a'], equals(['old', 'new', 'later']));
      expect(snapRes['b'], equals(['old', 'new']));
      expect(identical(snapRes['a'], snapRes['b']), isFalse);
      expect(lSnap, equals(['old']));
      expect(Utils.debugDecodeWork, lessThan(200));

      // `[b]` without pre-existing target stays aliased to `a`
      final List<String> lAlias = <String>['old'];
      final Map<String, dynamic> aliasRes = QS.decode(
        {'a': lAlias, 'a[40000]': 'new', '[b]': lAlias, 'a[40001]': 'later'},
        opts,
      );
      expect(aliasRes['a'], equals(['old', 'new', 'later']));
      expect(aliasRes['b'], equals(['old', 'new', 'later']));
      expect(identical(aliasRes['a'], aliasRes['b']), isTrue);
      expect(lAlias, equals(['old']));
    });

    test(
        'promoted sparse alias enforces b[] listLimit, numeric root 0[], self-merge and cycles',
        () {
      // Soft overflow on `b[]` when promoted sparse list length > listLimit (21 > 20)
      final List<String> lSoft = <String>['old'];
      expect(
        QS.decode(
          {
            'a': lSoft,
            'b': <dynamic>[],
            'a[19]': 'x',
            'a[]': 'z',
            'b[]': lSoft
          },
        ),
        equals({
          'a': ['old', 'x', 'z'],
          'b': {'0': 'old', '19': 'x', '20': 'z'},
        }),
      );
      expect(lSoft, equals(['old']));

      // Strict limit on `b[]` and numeric root `0[]`
      final List<String> lStrict = <String>['old'];
      expect(
        () => QS.decode(
          {
            'a': lStrict,
            'b': <dynamic>[],
            'a[19]': 'x',
            'a[]': 'z',
            'b[]': lStrict,
          },
          const DecodeOptions(throwOnLimitExceeded: true),
        ),
        throwsRangeError,
      );
      expect(lStrict, equals(['old']));

      final List<String> innerStrict = <String>['old'];
      final List<dynamic> outerStrict = <dynamic>[innerStrict];
      expect(
        () => QS.decode(
          {
            'a': innerStrict,
            'a[19]': 'x',
            'a[]': 'z',
            '0[]': outerStrict,
          },
          const DecodeOptions(throwOnLimitExceeded: true),
        ),
        throwsRangeError,
      );
      expect(innerStrict, equals(['old']));

      // Self-merge via `[a]` and `a[]`
      for (final String key in <String>['[a]', 'a[]']) {
        final List<String> lSelf = <String>['old'];
        expect(
          QS.decode({'a': lSelf, 'a[17]': 'new', key: lSelf}),
          equals({
            'a': ['old', 'new', 'old', 'new'],
          }),
          reason: 'self-merge $key',
        );
        expect(lSelf, equals(['old']));
      }

      // Cyclic promoted list (self-merge and snapshot) & cyclic map+list terminate cleanly
      final List<dynamic> cyclic = <dynamic>['old'];
      cyclic.add(cyclic);
      final Map<String, dynamic> cycSelf = QS.decode(
        {'a': cyclic, 'a[17]': 'new', '[a]': cyclic},
      );
      final List<dynamic> cycList = cycSelf['a'] as List<dynamic>;
      expect(cycList[0], equals('old'));
      expect(identical(cycList[1], cycList), isTrue);
      expect(cycList.sublist(2), equals(['new', 'old', 'new']));
      expect(cyclic.length, equals(2));
      expect(identical(cyclic[1], cyclic), isTrue);

      final Map<String, dynamic> cycSnap = QS.decode(
        {'a': cyclic, 'a[17]': 'new', 'b[]': cyclic},
      );
      final List<dynamic> snapA = cycSnap['a'] as List<dynamic>;
      final List<dynamic> snapB = cycSnap['b'] as List<dynamic>;
      expect(identical(snapA[1], snapA), isTrue);
      expect(identical(snapB[1], snapA), isTrue);
      expect(snapB[0], equals('old'));
      expect(snapB[2], equals('new'));

      final Map<String, dynamic> cycMap = <String, dynamic>{};
      final List<dynamic> cycHolder = <dynamic>[cycMap];
      cycMap['0'] = cycHolder;
      final Map<String, dynamic> cycMixed = QS.decode(
        {'a': cycHolder, 'b': cycMap, 'a[17]': 'new', '[b]': cycHolder},
      );
      expect((cycMixed['a'] as List<dynamic>)[1], equals('new'));
      expect((cycMixed['b'] as Map<dynamic, dynamic>)['17'], equals('new'));
      expect(cycMap.keys, equals(['0']));
    });

    test(
        'merged Set members never leak Undefined or SparseList after later alias writes and drop b[] conflict state',
        () {
      void expectNoHelpers(final Object? value, final Set<Object> seen) {
        if (value == null || value is String || value is num || value is bool) {
          return;
        }
        final String rt = value.runtimeType.toString();
        expect(rt, isNot(contains('Sparse')));
        expect(rt, isNot(contains('Undefined')));
        if (!seen.add(value)) return;
        if (value is Map) {
          for (final MapEntry<dynamic, dynamic> e in value.entries) {
            expectNoHelpers(e.key, seen);
            expectNoHelpers(e.value, seen);
          }
        } else if (value is List) {
          for (final dynamic item in value) {
            expectNoHelpers(item, seen);
          }
        } else if (value is Set) {
          for (final dynamic item in value) {
            expectNoHelpers(item, seen);
          }
        }
      }

      // Case 1: Set member list later receives SparseList child, then alias converts to Map
      final List<dynamic> l1 = <dynamic>['old'];
      final Map<String, dynamic> r1 = QS.decode(
        {
          'b': <dynamic>{'base'},
          'b[1]': l1,
          'a': l1,
          'a[1][17]': 'x',
          'a[k]': 'v',
        },
        const DecodeOptions(listLimit: 2000),
      );
      expectNoHelpers(r1, Set<Object>.identity());
      expect(
          r1['a'],
          equals({
            '0': 'old',
            '1': ['x'],
            'k': 'v'
          }));
      expect(
        r1['b'],
        equals(<dynamic>{
          'base',
          [
            'old',
            ['x']
          ],
        }),
      );
      expect(l1, equals(['old']));

      // Case 2: Set member list later receives dense Undefined holes, then alias converts to Map or overflows
      final List<dynamic> l2 = <dynamic>['old'];
      final Map<String, dynamic> r2 = QS.decode(
        {
          'b': <dynamic>{'base'},
          'b[1]': l2,
          'a': l2,
          'a[5]': 'x',
          'a[k]': 'v',
        },
        const DecodeOptions(listLimit: 2000),
      );
      expectNoHelpers(r2, Set<Object>.identity());
      expect(
        r2['b'],
        equals(<dynamic>{
          'base',
          ['old', 'x'],
        }),
      );

      final List<dynamic> l3 = <dynamic>['old', 'two'];
      final Map<String, dynamic> r3 = QS.decode(
        {
          'b': <dynamic>{'base'},
          'b[1]': l3,
          'a': l3,
          'a[3]': 'new',
          'a[4]': 'x',
          'a[5]': 'y',
        },
        const DecodeOptions(listLimit: 4),
      );
      expectNoHelpers(r3, Set<Object>.identity());
      expect(
        r3['b'],
        equals(<dynamic>{
          'base',
          ['old', 'two', 'new'],
        }),
      );

      // Case 3: Subsequent merge into merged Set preserves promoted member updates
      final List<dynamic> l4 = <dynamic>['old'];
      final Map<String, dynamic> r4 = QS.decode(
        {
          'b': <dynamic>{'base'},
          'b[1]': l4,
          'a': l4,
          'a[17]': 'new',
          'b[2]': 'end',
        },
        const DecodeOptions(listLimit: 2000),
      );
      expectNoHelpers(r4, Set<Object>.identity());
      expect(
        r4['b'],
        equals(<dynamic>{
          'base',
          ['old', 'new'],
          'end',
        }),
      );

      // Case 4: b[] bracket snapshot drops ConflictList state consistently across dense and promoted indices
      for (final int idx in <int>[9, 10, 17, 18, 19]) {
        for (final bool hard in <bool>[false, true]) {
          final List<dynamic> s = QS.decode('x[k]=q&x=v')['x'] as List<dynamic>;
          final Map<String, dynamic> res = QS.decode(
            {
              'a': s,
              'a[$idx]': 'x',
              'c[]': s,
              'c[k]': 'val',
              '[c]': 'end',
            },
            DecodeOptions(throwOnLimitExceeded: hard),
          );
          expect(
            res['c'],
            equals([
              {
                '0': {'k': 'q'},
                '1': 'v',
                '$idx': 'x',
                'k': 'val',
              },
              'end',
            ]),
            reason: 'idx=$idx hard=$hard',
          );
          expect(
              s,
              equals([
                {'k': 'q'},
                'v'
              ]));
        }
      }

      // Case 5 (Stage C3-R2 D2): owned Set members stay live through all merges so
      // indexed writes and map conversions keep original indices and alias identity.
      for (final int idx in <int>[5, 8, 9, 10, 19]) {
        for (final bool remergeSet in <bool>[false, true]) {
          final List<dynamic> l = <dynamic>['old'];
          final Set<dynamic> s = <dynamic>{'base'};
          final Map<String, dynamic> input = <String, dynamic>{
            'a': l,
            'a[$idx]': 'x',
            'b': s,
            'b[1]': l,
            if (remergeSet) 'b[2]': 'mid',
            'a[1]': 'filled',
            'a[k]': 'v',
          };
          final Map<String, dynamic> r = QS.decode(
            input,
            const DecodeOptions(listLimit: 2000),
          );
          expectNoHelpers(r, Set<Object>.identity());
          expect(
            r['a'],
            equals({'0': 'old', '1': 'filled', '$idx': 'x', 'k': 'v'}),
            reason: 'idx=$idx remergeSet=$remergeSet',
          );
          expect(
            r['b'],
            equals(<dynamic>{
              'base',
              ['old', 'filled', 'x'],
              if (remergeSet) 'mid',
            }),
            reason: 'idx=$idx remergeSet=$remergeSet',
          );
          expect(l, equals(['old']));
          expect(s, equals({'base'}));
        }
      }

      for (final int idx in <int>[9, 10, 19, 1500]) {
        final List<dynamic> l = <dynamic>['old'];
        final Set<dynamic> s = <dynamic>{'base'};
        final Map<String, dynamic> r = QS.decode(
          {
            'b': s,
            'b[1]': l,
            'a': l,
            'a[$idx]': 'x',
            'b[2]': 'end',
            'a[${idx + 1}]': 'later',
          },
          const DecodeOptions(listLimit: 2000),
        );
        expectNoHelpers(r, Set<Object>.identity());
        final List<dynamic> aOut = r['a'] as List<dynamic>;
        final Set<dynamic> bOut = r['b'] as Set<dynamic>;
        final List<dynamic> member = bOut.whereType<List<dynamic>>().single;
        expect(aOut, equals(['old', 'x', 'later']), reason: 'idx=$idx');
        expect(identical(member, aOut), isTrue, reason: 'idx=$idx');
        expect(bOut.toList(), equals(['base', aOut, 'end']));
        expect(l, equals(['old']));
        expect(s, equals({'base'}));

        // Simpler a-first variant without remerge also preserves alias identity
        final List<dynamic> lSimple = <dynamic>['old'];
        final Set<dynamic> sSimple = <dynamic>{'base'};
        final Map<String, dynamic> rSimple = QS.decode(
          {
            'a': lSimple,
            'a[$idx]': 'x',
            'b': sSimple,
            'b[1]': lSimple,
            'a[${idx + 1}]': 'later',
          },
          const DecodeOptions(listLimit: 2000),
        );
        expectNoHelpers(rSimple, Set<Object>.identity());
        final List<dynamic> aSimple = rSimple['a'] as List<dynamic>;
        final List<dynamic> mSimple =
            (rSimple['b'] as Set<dynamic>).whereType<List<dynamic>>().single;
        expect(aSimple, equals(['old', 'x', 'later']));
        expect(identical(mSimple, aSimple), isTrue);
      }

      // Self-referential cyclic member keeps identity and back-reference after Set remerge
      for (final int idx in <int>[19, 1500]) {
        final List<dynamic> cyc = <dynamic>['old'];
        cyc.add(cyc);
        final Set<dynamic> s = <dynamic>{'base'};
        final Map<String, dynamic> r = QS.decode(
          {
            'b': s,
            'b[1]': cyc,
            'a': cyc,
            'a[$idx]': 'x',
            'b[2]': 'end',
            'a[${idx + 1}]': 'later',
          },
          const DecodeOptions(listLimit: 2000),
        );
        expectNoHelpers(r, Set<Object>.identity());
        final List<dynamic> aOut = r['a'] as List<dynamic>;
        final List<dynamic> member =
            (r['b'] as Set<dynamic>).whereType<List<dynamic>>().single;
        expect(identical(member, aOut), isTrue, reason: 'idx=$idx');
        expect(identical(aOut[1], aOut), isTrue, reason: 'idx=$idx');
        expect(aOut[0], equals('old'));
        expect(aOut[2], equals('x'));
        expect(aOut[3], equals('later'));
        expect(cyc.length, equals(2));
        expect(s, equals({'base'}));
      }

      // Borrowed unmodifiable container returned by a custom decoder into a Set is not mutated
      final List<dynamic> borrowed =
          List<dynamic>.unmodifiable(<dynamic>['x', const Undefined(), 'y']);
      final Set<dynamic> borrowedSet = <dynamic>{'base'};
      final Map<String, dynamic> borrowedRes = QS.decode(
        'b=S&b[1]=L',
        DecodeOptions(
          decoder: (final String? v,
                  {final Encoding? charset, final DecodeKind? kind}) =>
              v == 'S'
                  ? borrowedSet
                  : v == 'L'
                      ? borrowed
                      : v,
        ),
      );
      expectNoHelpers(borrowedRes, Set<Object>.identity());
      expect(
          borrowedRes['b'],
          equals(<dynamic>{
            'base',
            ['x', 'y']
          }));
      expect(borrowed.length, equals(3));

      // Case 6 (Stage C3-R2 D3): merging a promoted SparseList into a Set keeps
      // O(occupied) work for both `b[]` and `[b]` spellings while preserving order.
      for (final String spelling in <String>['b[]', '[b]']) {
        final List<dynamic> lFar = <dynamic>['old'];
        final Set<dynamic> sFar = <dynamic>{'base'};
        Utils.debugDecodeWork = 0;
        final Map<String, dynamic> rFar = QS.decode(
          {
            'a': lFar,
            'a[40000]': 'new',
            'b': sFar,
            spelling: lFar,
          },
          const DecodeOptions(listLimit: 50000),
        );
        final int work = Utils.debugDecodeWork;
        expect((rFar['b'] as Set<dynamic>).toList(),
            equals(['base', 'old', 'new']));
        expect(rFar['a'], equals(['old', 'new']));
        // In debug (VM) mode, assertions record work; must stay tiny, not ~40,006.
        expect(work, lessThan(100), reason: 'spelling=$spelling work=$work');
      }
    });

    test(
        'post-6.17.2: copy-on-write compaction of borrowed custom-decoder containers preserves identity, cycles, aliases, metadata, and read-only inputs',
        () {
      const List<String> queries = <String>[
        'a=1',
        'a[b]=1',
        'a[b]=1&a[c]=2',
        'a=1&b[c]=2',
      ];

      dynamic extract(final Map<String, dynamic> res, final String query) =>
          query.startsWith('a[b]')
              ? (res['a'] as Map<dynamic, dynamic>)['b']
              : res['a'];

      // 1. Mutable, unmodifiable, const, and fixed-length lists with Undefined()
      for (final String query in queries) {
        final List<dynamic> mutable = <dynamic>[const Undefined(), 'd', null];
        final List<dynamic> unmod =
            List<dynamic>.unmodifiable(<dynamic>[const Undefined(), 'd', null]);
        const List<dynamic> constList = <dynamic>[Undefined(), 'd', null];
        final List<dynamic> fixed = List<dynamic>.filled(3, const Undefined());
        fixed[1] = 'd';
        fixed[2] = null;

        for (final List<dynamic> candidate in <List<dynamic>>[
          mutable,
          unmod,
          constList,
          fixed,
        ]) {
          final Map<String, dynamic> res = QS.decode(
            query,
            DecodeOptions(
              decoder: (final String? v,
                      {final Encoding? charset, final DecodeKind? kind}) =>
                  kind == DecodeKind.value && v == '1' ? candidate : v,
            ),
          );
          final dynamic out = extract(res, query);
          expect(out, equals(<dynamic>['d', null]), reason: 'query=$query');
          expect(identical(out, candidate), isFalse);
          expect(candidate.length, equals(3));
          expect(candidate[0], isA<Undefined>());
          expect(candidate[1], equals('d'));
          expect(candidate[2], isNull);
        }

        // 2. Mutable and unmodifiable maps with Undefined()
        final Map<String, dynamic> mutMap = <String, dynamic>{
          'drop': const Undefined(),
          'keep': 'k',
          'nil': null,
        };
        final Map<String, dynamic> unmodMap =
            Map<String, dynamic>.unmodifiable(<String, dynamic>{
          'drop': const Undefined(),
          'keep': 'k',
          'nil': null,
        });
        for (final Map<String, dynamic> candidate in <Map<String, dynamic>>[
          mutMap,
          unmodMap,
        ]) {
          final Map<String, dynamic> res = QS.decode(
            query,
            DecodeOptions(
              decoder: (final String? v,
                      {final Encoding? charset, final DecodeKind? kind}) =>
                  kind == DecodeKind.value && v == '1' ? candidate : v,
            ),
          );
          final dynamic out = extract(res, query);
          expect(out, equals(<String, dynamic>{'keep': 'k', 'nil': null}),
              reason: 'query=$query');
          expect(identical(out, candidate), isFalse);
          expect(candidate.containsKey('drop'), isTrue);
          expect(candidate['drop'], isA<Undefined>());
        }
      }

      // 3. Frozen parent with dirty child + unchanged sibling identity
      final List<dynamic> unchanged = <dynamic>['stay'];
      final List<dynamic> dirtyChild =
          List<dynamic>.unmodifiable(<dynamic>[const Undefined(), 'y']);
      final Map<String, dynamic> frozenParent =
          Map<String, dynamic>.unmodifiable(<String, dynamic>{
        'same': unchanged,
        'dirty': dirtyChild,
      });
      final List<dynamic> frozenListParent =
          List<dynamic>.unmodifiable(<dynamic>[unchanged, dirtyChild]);
      final Map<String, dynamic> parentRes = QS.decode(
        'a=1&b=2',
        DecodeOptions(
          decoder: (final String? v,
                  {final Encoding? charset, final DecodeKind? kind}) =>
              kind != DecodeKind.value
                  ? v
                  : v == '1'
                      ? frozenParent
                      : frozenListParent,
        ),
      );
      final Map<dynamic, dynamic> outMap =
          parentRes['a'] as Map<dynamic, dynamic>;
      final List<dynamic> outList = parentRes['b'] as List<dynamic>;
      expect(
          outMap,
          equals(<String, dynamic>{
            'same': ['stay'],
            'dirty': ['y']
          }));
      expect(
          outList,
          equals(<dynamic>[
            ['stay'],
            ['y']
          ]));
      expect(identical(outMap['same'], unchanged), isTrue);
      expect(identical(outList[0], unchanged), isTrue);
      expect(identical(outMap['dirty'], outList[1]), isTrue);
      expect(dirtyChild.length, equals(2));

      // 4. Shared dirty cycle & clean borrowed cycle identity
      final List<dynamic> cycList = <dynamic>[const Undefined()];
      final Map<String, dynamic> cycMap = <String, dynamic>{
        'list': cycList,
        'same': unchanged,
      };
      cycList.add(cycMap);

      final List<dynamic> cleanCyc = <dynamic>[];
      cleanCyc.add(cleanCyc);

      final Map<String, dynamic> cycRes = QS.decode(
        'a=1&b=1&c=2',
        DecodeOptions(
          decoder: (final String? v,
                  {final Encoding? charset, final DecodeKind? kind}) =>
              kind != DecodeKind.value
                  ? v
                  : v == '1'
                      ? cycList
                      : cleanCyc,
        ),
      );
      final List<dynamic> outCycA = cycRes['a'] as List<dynamic>;
      expect(identical(outCycA, cycRes['b']), isTrue);
      expect(identical(outCycA, cycList), isFalse);
      expect(outCycA.length, equals(1));
      final Map<dynamic, dynamic> outCycMap =
          outCycA[0] as Map<dynamic, dynamic>;
      expect(identical(outCycMap, cycMap), isFalse);
      expect(identical(outCycMap['list'], outCycA), isTrue);
      expect(identical(outCycMap['same'], unchanged), isTrue);
      expect(cycList.length, equals(2));
      expect(cycList[0], isA<Undefined>());
      expect(identical(cycMap['list'], cycList), isTrue);
      expect(identical(cycRes['c'], cleanCyc), isTrue);

      // 5. Shared dirty borrowed list across root, frozen wrapper, and merged Set
      final List<dynamic> sharedDirty = <dynamic>[const Undefined(), 'shared'];
      final Map<String, dynamic> frozenWrap = Map<String, dynamic>.unmodifiable(
          <String, dynamic>{'ref': sharedDirty});
      final Set<dynamic> baseSet = <dynamic>{'seed'};
      final Map<String, dynamic> setAliasRes = QS.decode(
        'a=1&b=2&s=S&s[1]=1&s[2]=2',
        DecodeOptions(
          decoder: (final String? v,
              {final Encoding? charset, final DecodeKind? kind}) {
            if (kind != DecodeKind.value) return v;
            if (v == '1') return sharedDirty;
            if (v == '2') return frozenWrap;
            if (v == 'S') return baseSet;
            return v;
          },
        ),
      );
      final List<dynamic> outShared = setAliasRes['a'] as List<dynamic>;
      final Map<dynamic, dynamic> outWrap =
          setAliasRes['b'] as Map<dynamic, dynamic>;
      final Set<dynamic> outSet = setAliasRes['s'] as Set<dynamic>;
      expect(outShared, equals(<dynamic>['shared']));
      expect(identical(outWrap['ref'], outShared), isTrue);
      expect(outSet.any((final dynamic e) => identical(e, outShared)), isTrue);
      expect(outSet.any((final dynamic e) => identical(e, outWrap)), isTrue);
      expect(sharedDirty.length, equals(2));
      expect(sharedDirty[0], isA<Undefined>());

      // 6. Borrowed overflow map with Undefined retains overflow metadata
      final Map<String, dynamic> borrowedOverflow = Utils.markOverflow(
        <String, dynamic>{'0': 'a', '1': const Undefined(), '2': 'c'},
        2,
      );
      final Map<String, dynamic> ovRes = QS.decode(
        'a=1',
        DecodeOptions(
          decoder: (final String? v,
                  {final Encoding? charset, final DecodeKind? kind}) =>
              kind == DecodeKind.value ? borrowedOverflow : v,
        ),
      );
      final Map<dynamic, dynamic> outOv = ovRes['a'] as Map<dynamic, dynamic>;
      expect(outOv, equals(<String, dynamic>{'0': 'a', '2': 'c'}));
      expect(Utils.isOverflow(outOv), isTrue);
      expect(Utils.getOverflowIndex(outOv), equals(BigInt.from(2)));
      expect(borrowedOverflow.containsKey('1'), isTrue);

      // 7. Non-plain Holder object (mutable and const) stays untouched
      final List<dynamic> holderList = <dynamic>['x', const Undefined(), 'y'];
      final _Post6172Holder holder = _Post6172Holder(holderList);
      final Map<String, dynamic> fromMap = QS.decode({'a': holder});
      expect(identical(fromMap['a'], holder), isTrue);
      expect(identical(holder.list, holderList), isTrue);
      expect(holderList.length, equals(3));
      expect(holderList[1], isA<Undefined>());

      const _Post6172Holder constHolder =
          _Post6172Holder(<dynamic>['x', Undefined(), 'y']);
      final Map<String, dynamic> fromConstMap = QS.decode({'a': constHolder});
      expect(identical(fromConstMap['a'], constHolder), isTrue);

      final Map<String, dynamic> fromDecoder = QS.decode(
        'a=1',
        DecodeOptions(
          decoder: (final String? v,
                  {final Encoding? charset, final DecodeKind? kind}) =>
              kind == DecodeKind.value ? holder : v,
        ),
      );
      expect(identical(fromDecoder['a'], holder), isTrue);
      expect(holderList.length, equals(3));

      // 8. Object-input comma split (List<String>) stays outside owned List<dynamic>
      //    so merging nested lists raises RangeError (listLimit), not TypeError.
      expect(
        () => QS.decode(
          <String, dynamic>{
            'a[]': false,
            'a[0]': 'a,b',
            'a[1][1]': <dynamic>[]
          },
          const DecodeOptions(
            comma: true,
            listLimit: 2,
            throwOnLimitExceeded: true,
          ),
        ),
        throwsRangeError,
      );
    });
  });

  group('copy-on-write compaction keeps the metadata of borrowed containers',
      () {
    test('a dirty borrowed conflict list is copied once, still conflict-marked',
        () {
      final List<dynamic> conflict = Utils.markConflict(
        <dynamic>[const Undefined(), 'first', 'second'],
        BigInt.one,
      );
      final Map<String, dynamic> res =
          QS.decode('a=w&b=w', _returning(conflict));

      final List<dynamic> a = res['a'] as List<dynamic>;
      expect(a, equals(<dynamic>['first', 'second']));
      expect(identical(a, conflict), isFalse);
      // Both references to the one borrowed list share a single copy.
      expect(res['b'], same(a));
      expect(Utils.isConflict(a), isTrue);
      // The caller's list and its marker are untouched.
      expect(conflict.length, equals(3));
      expect(conflict[0], isA<Undefined>());
      expect(Utils.isConflict(conflict), isTrue);
    });

    test(
        'a dirty borrowed overflow map loses the hole and only that generated index',
        () {
      final BigInt removedIndex = BigInt.parse('9007199254740992');
      final BigInt retainedIndex = removedIndex + BigInt.one;
      final String removedKey = removedIndex.toString();
      final String retainedKey = retainedIndex.toString();
      final Map<String, dynamic> overflow = Utils.markOverflowBigInt(
        <String, dynamic>{
          removedKey: const Undefined(),
          retainedKey: 'retained',
        },
        retainedIndex,
        generatedIndices: <BigInt>{removedIndex, retainedIndex},
      );
      final Map<String, dynamic> res =
          QS.decode('a=w&b=w', _returning(overflow));

      final Map<dynamic, dynamic> a = res['a'] as Map<dynamic, dynamic>;
      expect(a, equals(<String, dynamic>{retainedKey: 'retained'}));
      expect(identical(a, overflow), isFalse);
      expect(res['b'], same(a));
      expect(Utils.isOverflow(a), isTrue);
      expect(Utils.getOverflowIndex(a), equals(retainedIndex));
      expect(
        Utils.getOverflowGeneratedIndices(a),
        equals(<BigInt>{retainedIndex}),
      );
      // The caller's map keeps its hole and all of its provenance.
      expect(overflow[removedKey], isA<Undefined>());
      expect(
        Utils.getOverflowGeneratedIndices(overflow),
        equals(<BigInt>{removedIndex, retainedIndex}),
      );
    });

    test('a clean borrowed overflow map is returned as the caller gave it', () {
      final BigInt index = BigInt.parse('9007199254740992');
      final Map<String, dynamic> overflow = Utils.markOverflowBigInt(
        <String, dynamic>{index.toString(): 'kept'},
        index,
        generatedIndices: <BigInt>{index},
      );
      final Map<String, dynamic> res =
          QS.decode('a=w&b=w', _returning(overflow));

      expect(res['a'], same(overflow));
      expect(res['b'], same(overflow));
      expect(Utils.getOverflowGeneratedIndices(overflow), equals({index}));
    });
  });

  group('Set ownership bounds compaction', () {
    test('a merged Set inside a list has its borrowed members compacted', () {
      final List<dynamic> dirty = <dynamic>[const Undefined(), 'z'];
      final Set<dynamic> callerSet = <dynamic>{'base', dirty};
      final Map<String, dynamic> res =
          QS.decode('a[0]=w&a[0][]=y', _returning(callerSet));

      final List<dynamic> a = res['a'] as List<dynamic>;
      expect(a, hasLength(1));
      final Set<dynamic> merged = a.single as Set<dynamic>;
      expect(
        merged,
        equals(<dynamic>{
          'base',
          ['z'],
          'y',
        }),
      );
      expect(identical(merged, callerSet), isFalse);
      expect(merged.any((final dynamic e) => identical(e, dirty)), isFalse);
      // Neither the caller's Set nor its member list is written to.
      expect(callerSet, hasLength(2));
      expect(callerSet.any((final dynamic e) => identical(e, dirty)), isTrue);
      expect(dirty, hasLength(2));
      expect(dirty[0], isA<Undefined>());
    });

    test('a merged Set inside a merged Set has its borrowed members compacted',
        () {
      final List<dynamic> dirty = <dynamic>[const Undefined(), 'z'];
      final Set<dynamic> inner = <dynamic>{'i', dirty};
      final Set<dynamic> outer = <dynamic>{'o', inner};
      final Map<String, dynamic> res =
          QS.decode('s=w&s[1][]=u', _returning(outer));

      final Set<dynamic> s = res['s'] as Set<dynamic>;
      expect(
        s,
        equals(<dynamic>{
          'o',
          <dynamic>{
            'i',
            ['z'],
            'u',
          },
        }),
      );
      expect(identical(s, outer), isFalse);
      expect(s.any((final dynamic e) => identical(e, inner)), isFalse);
      expect(outer, hasLength(2));
      expect(outer.any((final dynamic e) => identical(e, inner)), isTrue);
      expect(inner, hasLength(2));
      expect(inner.any((final dynamic e) => identical(e, dirty)), isTrue);
      expect(dirty, hasLength(2));
      expect(dirty[0], isA<Undefined>());
    });

    test('a standalone caller Set inside a list is left as given', () {
      final List<dynamic> dirty = <dynamic>[const Undefined(), 'z'];
      final Set<dynamic> standalone = <dynamic>{'base', dirty};
      final Map<String, dynamic> res =
          QS.decode('a[]=w&a[]=x', _returning(standalone));

      final List<dynamic> a = res['a'] as List<dynamic>;
      expect(a, hasLength(2));
      // An unmerged Set is outside Map/List compaction: same Set, same members.
      expect(a[0], same(standalone));
      expect(a[1], equals('x'));
      expect(standalone, hasLength(2));
      expect(standalone.any((final dynamic e) => identical(e, dirty)), isTrue);
      expect(dirty, hasLength(2));
      expect(dirty[0], isA<Undefined>());
    });
  });

  group('structured input shared between keys', () {
    test('a list merged into itself appends its own elements, like Node', () {
      final List<dynamic> shared = <dynamic>['x', 'y'];
      final Map<String, dynamic> res =
          QS.decode(<String, dynamic>{'a': shared, 'b': shared, '[a]': shared});

      // Node qs 6.17.2: {"a":["x","y","x","y"],"b":["x","y","x","y"]}
      expect(
        res,
        equals(<String, dynamic>{
          'a': ['x', 'y', 'x', 'y'],
          'b': ['x', 'y', 'x', 'y'],
        }),
      );
      expect(res['b'], same(res['a']));
      // Unlike Node, the caller's list is not appended to.
      expect(shared, equals(<dynamic>['x', 'y']));
    });

    test(
        'a scalar merged into a caller Set copies its members, keeping aliases',
        () {
      final List<dynamic> member = <dynamic>['m'];
      final Set<dynamic> callerSet = <dynamic>{'base', member};
      final Map<String, dynamic> res =
          QS.decode(<String, dynamic>{'a': member, 'b': callerSet, '[b]': 'x'});

      final Set<dynamic> b = res['b'] as Set<dynamic>;
      expect(
        b,
        equals(<dynamic>{
          'base',
          ['m'],
          'x',
        }),
      );
      expect(identical(b, callerSet), isFalse);
      // The member list is the same copy `a` decoded to, not the caller's.
      expect(b.any((final dynamic e) => identical(e, res['a'])), isTrue);
      expect(b.any((final dynamic e) => identical(e, member)), isFalse);
      expect(callerSet, hasLength(2));
      expect(callerSet.any((final dynamic e) => identical(e, member)), isTrue);
    });
  });

  group('a duplicate overflow value is appended after the highest index', () {
    test('comma lists past listLimit, like Node', () {
      const DecodeOptions options = DecodeOptions(comma: true, listLimit: 1);
      // Node qs 6.17.2 (arrayLimit: 1):
      // {"a":{"0":"1","1":"2","2":"3","3":"4","4":"5","5":"6"}}
      final Map<String, dynamic> two = QS.decode('a=1,2,3&a=4,5,6', options);
      expect(
        two,
        equals(<String, dynamic>{
          'a': {'0': '1', '1': '2', '2': '3', '3': '4', '4': '5', '5': '6'},
        }),
      );
      expect(Utils.getOverflowIndex(two['a']), equals(BigInt.from(5)));
      // Node qs 6.17.2: ... "6":"7","7":"8","8":"9"}}
      final Map<String, dynamic> three =
          QS.decode('a=1,2,3&a=4,5,6&a=7,8,9', options);
      expect(
        three['a'],
        equals(<String, dynamic>{
          '0': '1',
          '1': '2',
          '2': '3',
          '3': '4',
          '4': '5',
          '5': '6',
          '6': '7',
          '7': '8',
          '8': '9',
        }),
      );
    });

    test('borrowed overflow maps keep their gaps and are not appended to', () {
      final Map<String, dynamic> first =
          Utils.markOverflow(<String, dynamic>{'0': 'a', '5': 'b'}, 5);
      final Map<String, dynamic> second =
          Utils.markOverflow(<String, dynamic>{'0': 'c', '2': 'd'}, 2);
      final Map<String, dynamic> res = QS.decode(
        'a=p&a=q&a=e',
        DecodeOptions(
          decoder: (final String? v,
                  {final Encoding? charset, final DecodeKind? kind}) =>
              kind != DecodeKind.value
                  ? v
                  : v == 'p'
                      ? first
                      : v == 'q'
                          ? second
                          : v,
        ),
      );

      // Node qs 6.17.2 `utils.combine` of the same overflow objects, then 'e':
      // {"0":"a","5":"b","6":"c","8":"d","9":"e"}
      final Map<dynamic, dynamic> a = res['a'] as Map<dynamic, dynamic>;
      expect(
        a,
        equals(<String, dynamic>{
          '0': 'a',
          '5': 'b',
          '6': 'c',
          '8': 'd',
          '9': 'e',
        }),
      );
      expect(Utils.getOverflowIndex(a), equals(BigInt.from(9)));
      // Unlike Node's `combine`, the decoder's maps are left as given.
      expect(identical(a, first), isFalse);
      expect(first, equals(<String, dynamic>{'0': 'a', '5': 'b'}));
      expect(Utils.getOverflowIndex(first), equals(BigInt.from(5)));
      expect(second, equals(<String, dynamic>{'0': 'c', '2': 'd'}));
      expect(Utils.getOverflowIndex(second), equals(BigInt.from(2)));
    });
  });

  // `Utils.merge` called directly (no decode-owned containers) compacts what it
  // stores in a Set at once, since no later `Utils.compact` pass reaches it.
  // Node qs has no Set merge (a JS Set is an opaque value: Node 6.17.2's
  // `utils.merge(new Set(['base']), [x])` is `[Set, x]`), so these are
  // port-specific; Node's `utils.compact` drops `undefined` array holes the
  // same way, e.g. `utils.compact({a: [undefined, 'v']})` is `{a: ['v']}`.
  // Every caller container here is read-only: one that needs cleanup is copied.
  group('a direct merge into a Set compacts the members it stores', () {
    test('a member list with holes is stored without them', () {
      final List<dynamic> holes =
          List<dynamic>.unmodifiable(<dynamic>[const Undefined(), 'v']);
      final Set<dynamic> target = <dynamic>{'base'};

      final dynamic res = Utils.merge(target, <dynamic>[holes]);

      expect(
        res,
        equals(<dynamic>{
          'base',
          ['v'],
        }),
      );
      expect((res as Set<dynamic>).any((e) => identical(e, holes)), isFalse);
      expect(target, equals(<dynamic>{'base'}));
      expect(holes, hasLength(2));
      expect(holes[0], isA<Undefined>());
    });

    test('a list with holes nested in a member list is compacted too', () {
      final List<dynamic> inner =
          List<dynamic>.unmodifiable(<dynamic>[const Undefined(), 'v']);
      final List<dynamic> outer =
          List<dynamic>.unmodifiable(<dynamic>[const Undefined(), inner, 'w']);

      final Set<dynamic> res =
          Utils.merge(<dynamic>{'base'}, <dynamic>[outer]) as Set<dynamic>;

      expect(
        res,
        equals(<dynamic>{
          'base',
          [
            ['v'],
            'w',
          ],
        }),
      );
      expect(outer, hasLength(3));
      expect(outer[1], same(inner));
      expect(inner, hasLength(2));
    });

    test('a member map drops undefined values and compacts nested lists', () {
      final List<dynamic> inner =
          List<dynamic>.unmodifiable(<dynamic>[const Undefined(), 'v']);
      final Map<String, dynamic> member = Map<String, dynamic>.unmodifiable(
        <String, dynamic>{'gone': const Undefined(), 'inner': inner, 'keep': 1},
      );

      final Set<dynamic> res =
          Utils.merge(<dynamic>{'base'}, <dynamic>[member]) as Set<dynamic>;

      expect(
        res,
        equals(<dynamic>{
          'base',
          {
            'inner': ['v'],
            'keep': 1,
          },
        }),
      );
      expect(member, hasLength(3));
      expect(member['gone'], isA<Undefined>());
      expect(member['inner'], same(inner));
      expect(inner, hasLength(2));
    });

    test('a SparseList member is stored as its defined values', () {
      final SparseList sparse = SparseList(5)
        ..[1] = 'x'
        ..[4] = 'y';
      Utils.markConflict(sparse, BigInt.from(4));

      final Set<dynamic> res =
          Utils.merge(<dynamic>{'base'}, <dynamic>[sparse]) as Set<dynamic>;

      final List<dynamic> stored = res.whereType<List<dynamic>>().single;
      expect(stored, isNot(isA<SparseList>()));
      expect(stored, equals(<dynamic>['x', 'y']));
      // The conflict marker goes with it, so later conflicts append to it.
      expect(Utils.isConflict(stored), isTrue);
      expect(sparse, hasLength(5));
    });

    test('a conflict list with holes keeps its marker on the copy', () {
      final List<dynamic> conflict = Utils.markConflict(
        <dynamic>[const Undefined(), 'c'],
        BigInt.one,
      );

      final Set<dynamic> res =
          Utils.merge(<dynamic>{'base'}, <dynamic>[conflict]) as Set<dynamic>;

      final List<dynamic> stored = res.whereType<List<dynamic>>().single;
      expect(stored, equals(<dynamic>['c']));
      expect(Utils.isConflict(stored), isTrue);
      expect(identical(stored, conflict), isFalse);
      expect(conflict, hasLength(2));
    });

    test('a list held twice in a member stays one list', () {
      final List<dynamic> shared =
          List<dynamic>.unmodifiable(<dynamic>[const Undefined(), 's']);
      final List<dynamic> holder = List<dynamic>.unmodifiable(
        <dynamic>[const Undefined(), shared, shared],
      );

      final Set<dynamic> res =
          Utils.merge(<dynamic>{'base'}, <dynamic>[holder]) as Set<dynamic>;

      final List<dynamic> stored = res.whereType<List<dynamic>>().single;
      expect(
        stored,
        equals(<dynamic>[
          ['s'],
          ['s'],
        ]),
      );
      expect(stored[0], same(stored[1]));
      expect(identical(stored[0], shared), isFalse);
    });

    test("the target Set's own members are compacted as well", () {
      final List<dynamic> holes =
          List<dynamic>.unmodifiable(<dynamic>[const Undefined(), 'x']);
      final Set<dynamic> target = Set<dynamic>.unmodifiable(<dynamic>{holes});

      final dynamic res = Utils.merge(target, <dynamic>['y']);

      expect(
        res,
        equals(<dynamic>{
          ['x'],
          'y',
        }),
      );
      expect(target, hasLength(1));
      expect(target.single, same(holes));
      expect(holes, hasLength(2));
    });
  });

  group('a source map widened while it is merged', () {
    test('widens the map it is merged into, and the input is left as given',
        () {
      // On the VM an identity map keeps equal-text String keys apart; dart2js
      // compares JS strings by value (README: dart2js JS-string identity).
      const bool isJs = identical(0, 0.0);
      String fresh(final String s) => String.fromCharCodes(s.codeUnits);

      final Map<String, dynamic> ident = Map<String, dynamic>.identity()
        ..[fresh('k')] = 'x'
        ..[fresh('k')] = 'y';
      final Map<String, dynamic> source = <String, dynamic>{
        'q': ident,
        'r': 'z',
      };
      final Map<String, dynamic> holder = <String, dynamic>{'q': source};
      final Map<String, dynamic> root = <String, dynamic>{'p': holder};

      // `source` merges into `holder`. Its key `q` merges `ident` into
      // `holder['q']`, which is `source` itself, so `source` becomes an
      // identity map halfway through; `holder` then takes the rest of its keys
      // from an identity map and has to become one as well.
      final Map<String, dynamic> res =
          QS.decode(<String, dynamic>{'a': root, 'a[p]': source});

      // Node qs 6.17.2, with a plain object {k: 'y'} for `ident`:
      // {"a":{"p":{"q":{"q":{"k":"y"},"r":"z","k":"y"},"r":"z"}}}
      final Map<dynamic, dynamic> p =
          (res['a'] as Map<dynamic, dynamic>)['p'] as Map<dynamic, dynamic>;
      final Map<dynamic, dynamic> q = p['q'] as Map<dynamic, dynamic>;
      expect(p, hasLength(2));
      expect(p['r'], equals('z'));
      expect(q['q'], equals(ident));
      expect(q['r'], equals('z'));
      expect(
        q.entries.skip(2).map((final MapEntry<dynamic, dynamic> e) => e.value),
        equals(isJs ? <String>['y'] : <String>['x', 'y']),
      );
      // Both maps look keys up by identity now.
      expect(p.containsKey(fresh('r')), isJs);
      expect(q.containsKey(fresh('r')), isJs);

      // Unlike Node, which merges into the caller's objects, nothing changed.
      expect(root, hasLength(1));
      expect(root['p'], same(holder));
      expect(holder, hasLength(1));
      expect(holder['q'], same(source));
      expect(source, hasLength(2));
      expect(source['q'], same(ident));
      expect(ident, hasLength(isJs ? 1 : 2));
    });
  });

  group('named overflow maps', () {
    const DecodeOptions limit2 = DecodeOptions(listLimit: 2);

    test('an index past listLimit raises the maximum, like Node', () {
      // `a[x]` makes the overflow map a named one; `a[9]` (an overflow map of
      // its own) merges into it as an object and raises its maximum, so `a=v`
      // is appended after 9.
      final Map<String, dynamic> res =
          QS.decode('a[]=1&a[]=2&a[]=3&a[x]=n&a[9]=z&a=v', limit2);

      // Node qs 6.17.2 (arrayLimit: 2):
      // {"a":{"0":"1","1":"2","2":"3","9":"z","10":"v","x":"n"}}
      expect(
        res,
        equals(<String, dynamic>{
          'a': {
            '0': '1',
            '1': '2',
            '2': '3',
            '9': 'z',
            '10': 'v',
            'x': 'n',
          },
        }),
      );
      expect(Utils.getOverflowIndex(res['a']), equals(BigInt.from(10)));
    });

    test('a copy made for an identity source is still named, like Node', () {
      // The (empty) identity map makes the merge copy the named overflow map
      // into an identity map. The copy stays named, so the list from `a[0]`
      // merges into it as an object (a conflict at 0) instead of being appended
      // after 2. An empty source adds no key that would mark the copy named
      // again, so only the copy step keeps the flag.
      final Map<String, dynamic> ident = Map<String, dynamic>.identity();
      final Map<String, dynamic> res = QS.decode(
        <String, dynamic>{
          'a[]': <dynamic>['1', '2', '3'],
          'a[x]': 'n',
          '[a]': ident,
          'a[0]': 'q',
        },
        limit2,
      );

      // Node qs 6.17.2 (arrayLimit: 2, a plain object {} for `ident`):
      // {"a":{"0":["1","q"],"1":"2","2":"3","x":"n"}}
      expect(
        res,
        equals(<String, dynamic>{
          'a': {
            '0': ['1', 'q'],
            '1': '2',
            '2': '3',
            'x': 'n',
          },
        }),
      );
      expect(ident, isEmpty);
    });
  });

  group('overflow maps merged as arrays into an identity copy', () {
    test('a taken index is appended after the highest one', () {
      // Structured input keeps the overflow marker of `source` (Node's
      // `qs.parse` drops it from object input, so the reference is Node's
      // `utils.merge` of the same two overflow objects).
      final Map<String, dynamic> source = Utils.markOverflow(
        Map<String, dynamic>.identity()
          ..['0'] = 'p'
          ..['1'] = 'r',
        1,
      );
      final Map<String, dynamic> res = QS.decode(
        <String, dynamic>{
          'a[]': <dynamic>['1', '2', '3'],
          '[a]': source,
        },
        const DecodeOptions(listLimit: 2),
      );

      // Node qs 6.17.2: utils.merge(utils.combine([], ['1', '2', '3'], 2),
      // utils.markOverflow({0: 'p', 1: 'r'}, 1)) is
      // {"0":"1","1":"2","2":"3","3":"p","4":"r"}
      final Map<dynamic, dynamic> a = res['a'] as Map<dynamic, dynamic>;
      expect(
        a,
        equals(<String, dynamic>{
          '0': '1',
          '1': '2',
          '2': '3',
          '3': 'p',
          '4': 'r',
        }),
      );
      expect(Utils.getOverflowIndex(a), equals(BigInt.from(4)));
      expect(source, equals(<String, dynamic>{'0': 'p', '1': 'r'}));
      expect(Utils.getOverflowIndex(source), equals(BigInt.one));
    });
  });

  group('combining two overflow maps into a sorted map', () {
    test('keeps the gaps and appends after the highest index, like Node', () {
      final SplayTreeMap<String, dynamic> target = Utils.markOverflow(
        SplayTreeMap<String, dynamic>()..['0'] = 'a',
        0,
      );
      final Map<String, dynamic> source =
          Utils.markOverflow(<String, dynamic>{'0': 'p', '2': 'q'}, 2);

      final dynamic res = Utils.combine(target, source);

      // Node qs 6.17.2: utils.combine(utils.markOverflow({0: 'a'}, 0),
      // utils.markOverflow({0: 'p', 2: 'q'}, 2)) returns the first object as
      // {"0":"a","1":"p","3":"q"}
      expect(res, same(target));
      expect(res, equals(<String, dynamic>{'0': 'a', '1': 'p', '3': 'q'}));
      expect(Utils.getOverflowIndex(target), equals(BigInt.from(3)));
      expect(source, equals(<String, dynamic>{'0': 'p', '2': 'q'}));
    });
  });

  group('merge paths reached through decoder values', () {
    test(
        'strictMerge: false adds a key to a copy of a nested decoder map, '
        'like Node', () {
      final Map<String, dynamic> nested = <String, dynamic>{'x': 'y'};
      final Map<String, dynamic> value = <String, dynamic>{'b': nested};
      final Map<String, dynamic> res = QS.decode(
        'a=w&a[b]=k',
        _returning(value).copyWith(strictMerge: false),
      );

      // Node qs 6.17.2: {"a":{"b":{"x":"y","k":true}}}
      expect(
        res,
        equals(<String, dynamic>{
          'a': {
            'b': {'x': 'y', 'k': true},
          },
        }),
      );
      // Node writes `k` into the decoder's object; here it stays as it was.
      expect(value, hasLength(1));
      expect(value['b'], same(nested));
      expect(nested, equals(<String, dynamic>{'x': 'y'}));
    });
  });

  group('the source of a merge is absent', () {
    test('merging nothing returns the target as it is, like Node', () {
      // Node qs 6.17.2: `utils.merge(t, undefined) === t`, also for arrays,
      // strings and null.
      final Map<String, dynamic> map = <String, dynamic>{'a': 'b'};
      final List<dynamic> list = <dynamic>['x'];
      expect(Utils.merge(map, const Undefined()), same(map));
      expect(Utils.merge(list, const Undefined()), same(list));
      expect(Utils.merge('s', const Undefined()), equals('s'));
      expect(Utils.merge(null, const Undefined()), isNull);
      expect(map, equals(<String, dynamic>{'a': 'b'}));
      expect(list, equals(<dynamic>['x']));
    });
  });

  group('allowDots splits before a lowercase encoded dot', () {
    test('a top-level dot followed by %2e starts a segment, like Node', () {
      // `%252e` decodes to the text `%2e`.
      // Node qs 6.17.2 qs.parse('a.%252ex=1', {allowDots: true}):
      // {"a":{"%2ex":"1"}}
      expect(
        QS.decode('a.%252ex=1', const DecodeOptions(allowDots: true)),
        equals(<String, dynamic>{
          'a': {'%2ex': '1'},
        }),
      );
      // ... and with decodeDotInKeys: true: {"a":{".x":"1"}}
      expect(
        QS.decode(
          'a.%252ex=1',
          const DecodeOptions(allowDots: true, decodeDotInKeys: true),
        ),
        equals(<String, dynamic>{
          'a': {'.x': '1'},
        }),
      );
    });
  });

  group('ByteBuffer values in comma lists', () {
    final ByteBuffer hi = Uint8List.fromList(utf8.encode('hi')).buffer;

    test('are written as their text, like a Node Buffer', () {
      // Node qs 6.17.2, with Buffer.from('hi'):
      // qs.stringify({a: [buf, 'x']}, {arrayFormat: 'comma', encode: false})
      // is 'a=hi,x'.
      expect(
        QS.encode(
          <String, dynamic>{
            'a': <dynamic>[hi, 'x'],
          },
          const EncodeOptions(listFormat: ListFormat.comma, encode: false),
        ),
        equals('a=hi,x'),
      );
    });

    test('in a nested list are joined like the other elements, like Node', () {
      // Node qs 6.17.2:
      // qs.stringify({a: [[buf, 'y'], 'x']}, {arrayFormat: 'comma'})
      // is 'a=hi%2Cy,x'.
      expect(
        QS.encode(
          <String, dynamic>{
            'a': <dynamic>[
              <dynamic>[hi, 'y'],
              'x',
            ],
          },
          const EncodeOptions(listFormat: ListFormat.comma),
        ),
        equals('a=hi%2Cy,x'),
      );
    });
  });
}

class _Post6172Holder {
  const _Post6172Holder(this.list);
  final List<dynamic> list;
}
