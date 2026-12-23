import 'dart:collection';

import 'package:qs_dart/qs_dart.dart';
import 'package:qs_dart/src/models/merge_budget.dart';
import 'package:test/test.dart';

final Matcher _throwsMergeLimit = throwsA(
  isA<RangeError>().having(
    (final RangeError error) => error.message,
    'message',
    startsWith('Merge limit exceeded.'),
  ),
);

/// Decodes every `S` to the same [container], as a decoder with a cache would.
DecodeOptions _returning(
  final Object? container, {
  final bool comma = false,
  final int listLimit = 20,
}) =>
    DecodeOptions(
      comma: comma,
      listLimit: listLimit,
      decoder: (value, {charset, kind}) => value == 'S' ? container : value,
    );

/// Merges [shared] into itself [count] times.
Map<String, dynamic> _repeated(final Object shared, final int count) => {
      'a': List<Object>.filled(count, shared),
      'a[]': List<Object>.filled(count, shared),
      'a[x]': 1,
    };

/// Merges one container into [count] different ones.
Map<String, dynamic> _rows(final int count) => {
      'a': [
        for (int i = 0; i < count; i++) {'n': '$i'},
      ],
      'a[]': List<Object>.filled(count, {'id': '1'}),
    };

/// A map that holds itself under [_key]. It gives up after many walks, so that a
/// test with it fails rather than runs on.
final class _SelfMap extends MapBase<String, dynamic> {
  _SelfMap(this._key);

  final String _key;
  int _walks = 1000000;

  @override
  Iterable<String> get keys {
    if (--_walks < 0) throw StateError('walked too often');
    return [_key];
  }

  @override
  dynamic operator [](final Object? key) => key == _key ? this : null;

  @override
  void operator []=(final String key, final dynamic value) =>
      throw UnsupportedError('unmodifiable');

  @override
  void clear() => throw UnsupportedError('unmodifiable');

  @override
  dynamic remove(final Object? key) => throw UnsupportedError('unmodifiable');
}

void main() {
  final int floor = MergeBudget.floor;
  final int factor = MergeBudget.factor;

  tearDown(() {
    MergeBudget.floor = floor;
    MergeBudget.factor = factor;
  });

  /// Expects decoding [input] to visit exactly [visited] entries.
  void expectVisited(
    final Map<String, dynamic> Function() input,
    final int visited,
  ) {
    MergeBudget.factor = 0;
    MergeBudget.floor = visited;
    expect(
      () => QS.decode(input(), const DecodeOptions(listLimit: 100)),
      returnsNormally,
    );
    MergeBudget.floor = visited - 1;
    expect(
      () => QS.decode(input(), const DecodeOptions(listLimit: 100)),
      _throwsMergeLimit,
    );
    MergeBudget.floor = floor;
    MergeBudget.factor = factor;
  }

  group('decode merge limit', () {
    test('counts each merge as one plus the entries of its source', () {
      // `a[]` merges its wrapper (1 + 1), its list (1 + 10) and the repeated
      // map ten times (1 + 1 each).
      expectVisited(() => _rows(10), 33);
      expect(
        QS.decode(_rows(10), const DecodeOptions(listLimit: 100))['a'],
        [
          for (int i = 0; i < 10; i++) {'n': '$i', 'id': '1'},
        ],
      );
    });

    test('counts a list merged into a map', () {
      expectVisited(() {
        final Map<String, dynamic> item = {'y': '1'};
        return {
          'a': {
            'p': {'z': '1'},
          },
          'a[p]': [item],
          'b': item,
        };
      }, 8);
    });

    test('counts a map merged into a list', () {
      expectVisited(() {
        final Map<String, dynamic> item = {'y': '1'};
        return {
          'a': {
            'p': ['x'],
          },
          'a[p]': item,
          'b': item,
        };
      }, 8);
    });

    test('counts a repeated set merged into maps', () {
      expectVisited(() {
        final Set<Object> set = {'y'};
        return {
          'a': {
            'q': {'z': '1'},
            'r': {'z': '1'},
          },
          'a[q]': set,
          'a[r]': set,
        };
      }, 2);
    });

    test('sees a reference repeated between sets', () {
      MergeBudget.factor = 0;
      MergeBudget.floor = 0;
      final Map<String, dynamic> item = {'y': '1'};

      expect(
        () => QS.decode({
          'a[]': <Object>{item},
          'b[]': <Object>{item},
        }),
        _throwsMergeLimit,
      );
    });

    test('applies to a container merged into itself', () {
      final Map<String, dynamic> shared = {'k': 'v'};
      final dynamic result = QS.decode(_repeated(shared, 12));
      expect(result['a']['0']['k'], hasLength(4096));

      MergeBudget.floor = 1000;
      expect(() => QS.decode(_repeated(shared, 12)), _throwsMergeLimit);
    });

    test('applies to a container that holds itself', () {
      final Map<String, dynamic> shared = {'k': 'v'};
      shared['self'] = shared;
      Map<String, dynamic> input() => {
            'a': [shared],
            'a[]': [shared],
          };
      expect(QS.decode(input())['a'], isNotEmpty);

      MergeBudget.factor = 0;
      MergeBudget.floor = 5;
      expect(() => QS.decode(input()), _throwsMergeLimit);
    });

    test('applies to a decoder value that holds itself', () {
      expect(
        () => QS.decode('a[]=S&a[0]=S', _returning(_SelfMap('self'))),
        _throwsMergeLimit,
      );
    });

    test('applies to a decoder set that holds itself', () {
      final Set<Object> set = {};
      set.add(set);
      final _SelfMap map = _SelfMap('0');

      expect(
        () => QS.decode(
          'a[0]=T&a[]=S',
          DecodeOptions(
            decoder: (value, {charset, kind}) => switch (value) {
              'S' => set,
              'T' => map,
              _ => value,
            },
          ),
        ),
        _throwsMergeLimit,
      );
    });

    test('applies to nested decoder values', () {
      Map<String, dynamic> nested = {'v': 'x'};
      for (int i = 0; i < 16; i++) {
        nested = {'p': nested, 'q': nested};
      }

      expect(
        () => QS.decode('a[]=S&a[0]=S', _returning(nested)),
        _throwsMergeLimit,
      );
    });

    test('applies to nested sets', () {
      Set<Object> nested = {'x'};
      for (int i = 0; i < 17; i++) {
        nested = {
          <Object>{nested},
          <Object>{nested},
        };
      }

      expect(
        () => QS.decode({'a': nested, 'a[]': nested}),
        _throwsMergeLimit,
      );
    });

    test('grows with the number of entries in the input', () {
      const int count = 65537;
      expect(2 * count, greaterThan(MergeBudget.floor));

      final List<dynamic> rows =
          QS.decode(_rows(count), const DecodeOptions(listLimit: count))['a'];

      expect(rows, hasLength(count));
      expect(rows.last, {'n': '${count - 1}', 'id': '1'});
    });

    test('counts the entries of every container in the input', () {
      Map<String, dynamic> input(final Object other) => {
            ..._repeated({'k': 'v'}, 17),
            'z': other,
          };
      final List<String> entries = List<String>.filled(20000, '1');

      expect(() => QS.decode(input('')), _throwsMergeLimit);
      expect(() => QS.decode(input(entries)), returnsNormally);
      expect(() => QS.decode(input({'y': entries})), returnsNormally);
    });

    test('grows with the length of the keys', () {
      // 12,000 keys of 7 segments visit 14 entries each.
      final Map<String, dynamic> shared = {'k': 'v'};
      final Map<String, dynamic> input = {
        for (int i = 0; i < 12000; i++) 'a[b][c][d][e][f][${i}k]': shared,
      };

      final dynamic result = QS.decode(input, const DecodeOptions(depth: 10));

      expect(result['a']['b']['c']['d']['e']['f'], hasLength(12000));
    });

    test('counts nothing without a repeated reference', () {
      MergeBudget.factor = 0;
      MergeBudget.floor = 0;

      expect(
        QS.decode('a=1&a[]=2&a[x]=3&b[c]=4&b[c]=5&d[0]=6&d[]=7')['b'],
        {
          'c': ['4', '5'],
        },
      );
      expect(
        QS.decode('a=1,2&a[]=3,4&a[0]=5,6', const DecodeOptions(comma: true)),
        isNotEmpty,
      );
      expect(
        QS.decode({
          'a': [
            {'k': 'v'},
          ],
          'a[]': [
            {'k': 'w'},
          ],
          's': <Object>{'x'},
          's[]': <Object>{'y'},
        }),
        isNotEmpty,
      );
      expect(
        QS.decode(
          'a[]=S&a[0]=S',
          DecodeOptions(
            decoder: (value, {charset, kind}) =>
                value == 'S' ? {'k': 'v'} : value,
          ),
        ),
        {
          'a': [
            {
              'k': ['v', 'v'],
            },
          ],
        },
      );
      expect(
        () => QS.decode('a[]=S&a[0]=S', _returning({'k': 'v'})),
        returnsNormally,
      );
      expect(
        () => QS.decode('a[]=S&a[0]=S&b[]=S&b[0]=S', _returning({'k': 'v'})),
        _throwsMergeLimit,
      );
    });

    test('decodes short comma queries with a reused decoder value', () {
      for (final String query in [
        'a=S,S&a[]=y,z&a[0]=S,S&a[]=S,S,S',
        'a=S,S,S&a[]=y,z&a[1]=S,S,S&a[]=S,S,S',
        'a[2]=S&a=S&a=S,S,S&a[]=S,S,S&a[]=y,z&a[0]=S&a[]=S,S',
      ]) {
        for (final int listLimit in [0, 1, 20]) {
          final Map<String, dynamic> shared = {'k': 'v'};
          expect(
            QS.decode(
              query,
              _returning(shared, comma: true, listLimit: listLimit),
            )['a'],
            isNotNull,
          );
          expect(shared, {'k': 'v'});
        }
      }
    });

    test('leaves the input and the next call alone after an error', () {
      final Map<String, dynamic> shared = {'k': 'v'};
      final Map<String, dynamic> input = _repeated(shared, 18);

      for (int i = 0; i < 2; i++) {
        expect(() => QS.decode(input), _throwsMergeLimit);
        expect(shared, {'k': 'v'});
        expect(input['a'], List<Object>.filled(18, shared));
        expect(QS.decode({'a': shared}), {
          'a': {'k': 'v'},
        });
      }
    });

    test('applies whatever the list options say', () {
      for (final (bool throws, int listLimit) in [
        (false, 20),
        (false, 100),
        (true, 200000),
      ]) {
        expect(
          () => QS.decode(
            _repeated({'k': 'v'}, 18),
            DecodeOptions(
              throwOnLimitExceeded: throws,
              listLimit: listLimit,
            ),
          ),
          _throwsMergeLimit,
          reason: 'throwOnLimitExceeded: $throws, listLimit: $listLimit',
        );
      }
    });
  });
}
