// Regression tests for the independent review of the Node qs 6.17.2 sync.
// Expected values that Node can express were recorded from npm qs@6.17.2.
import 'dart:collection' show ListBase;
import 'dart:convert' show Encoding, jsonDecode;

import 'package:qs_dart/qs_dart.dart';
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
  });
}
