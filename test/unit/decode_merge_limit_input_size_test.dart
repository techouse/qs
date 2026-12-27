import 'dart:collection';
import 'dart:convert' show latin1;
import 'dart:typed_data' show Uint8List;

import 'package:qs_dart/qs_dart.dart';
import 'package:qs_dart/src/models/merge_budget.dart';
import 'package:qs_dart/src/models/sparse_list.dart';
import 'package:test/test.dart';

import '../support/merge_limit_helpers.dart';

/// The limit a budget works out for [input], with a factor of one.
int _limitFor(
  final Map<String, dynamic> input, {
  final bool splitCommas = false,
  final void Function(MergeBudget budget)? noting,
}) {
  MergeBudget.floor = 0;
  MergeBudget.factor = 1;
  final MergeBudget budget = MergeBudget(
    Set<Object>.identity(),
    splitCommas: splitCommas,
  )
    ..input = input
    ..shared = true;
  noting?.call(budget);
  try {
    budget.spend(1000000000);
  } on RangeError catch (error) {
    return int.parse(
      RegExp(r'more than (\d+)').firstMatch('${error.message}')!.group(1)!,
    );
  }
  throw StateError('nothing was thrown');
}

void main() {
  final int floor = MergeBudget.floor;
  final int factor = MergeBudget.factor;

  tearDown(() {
    MergeBudget.floor = floor;
    MergeBudget.factor = factor;
  });

  group('decode merge limit starts counting', () {
    setUp(() {
      MergeBudget.factor = 0;
      MergeBudget.floor = 0;
    });

    test('at a map that two keys of the input refer to', () {
      final Map<String, dynamic> one = {'k': 'v'};

      expect(() => QS.decode({'a': one, 'b': one}), throwsMergeLimit);
    });

    test('at a map that two maps of the input refer to', () {
      final Map<String, dynamic> one = {'k': 'v'};

      expect(
        () => QS.decode({
          'a': {'p': one},
          'b': {'q': one},
        }),
        throwsMergeLimit,
      );
    });

    test('at a set merged twice', () {
      final Set<Object> set = {'y'};

      expect(
        () => QS.decode({
          'a': {
            'q': {'z': '1'},
            'r': {'z': '1'},
          },
          'a[q]': set,
          'a[r]': set,
        }),
        throwsMergeLimit,
      );
    });

    test('at a decoder list that two values are added to', () {
      expect(
          () => QS.decode(mergesQuery, optionsDecoding({})), throwsMergeLimit);
    });

    test('at a decoder list under two keys that are also sent with []', () {
      expect(
          () => QS.decode(pairsQuery, optionsDecoding({})), throwsMergeLimit);
    });

    test('nowhere without a repeated reference', () {
      // The decoder's own list, read by two merges, is not a repeated one.
      expect(
        QS.decode(
          'a[p]=1&[a][p]=2&a.p=3&[a].p=4&a[p]x=5&[a][p]x=6',
          const DecodeOptions(allowDots: true),
        )['a'],
        {
          'p': ['1', '2', '3', '4', '5', '6'],
        },
      );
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
        () => QS.decode('a[]=S&a[0]=x', optionsReturning({'k': 'v'})),
        returnsNormally,
      );
      expect(
        () => QS.decode('a=S&a[]=x&b=1&b[]=2', optionsReturning(<String>['u'])),
        returnsNormally,
      );
    });

    test('at a list that two keys of a decoded map refer to', () {
      final List<String> list = ['x'];
      final DecodeOptions options = optionsDecoding({
        'M': {'p': list, 'q': list},
      });

      expect(() => QS.decode('a=M&a.p=y&a.q=y', options), throwsMergeLimit);
    });
  });

  group('decode merge limit input size', () {
    test('has the length of the keys', () {
      expect(_limitFor({'abc': '', 'de': ''}), 5);
    });

    test('has the entries of a view or a lazy value that decode copies', () {
      final Map<String, dynamic> unrelated = <String, dynamic>{};
      final List<String> list = List<String>.filled(60000, 'v');
      final Map<int, String> map = list.asMap();

      for (final (String name, Iterable<Object> Function() view) in [
        ('map.values', () => map.values),
        ('map.keys', () => map.keys),
        ('UnmodifiableListView', () => UnmodifiableListView<String>(list)),
        ('a view of typed data', () => Uint8List.sublistView(Uint8List(60000))),
        ('Queue', () => Queue<String>.of(list)),
        ('where', () => list.where((final String item) => true)),
      ]) {
        for (final bool entities in [false, true]) {
          expect(
            () => QS.decode(
              'x=E&y=E&a=1&a=F&a=F',
              DecodeOptions(
                listLimit: 1000000,
                charset: latin1,
                interpretNumericEntities: entities,
                decoder: (final String? value, {final charset, final kind}) =>
                    switch (value) {
                  'E' => unrelated,
                  'F' => view(),
                  _ => value,
                },
              ),
            ),
            returnsNormally,
            reason: '$name, entities: $entities',
          );
        }
      }
    });

    test('has what a lazy value holds, as it has what a list holds', () {
      final List<String> repeated = List<String>.filled(30000, 'x');
      MergeBudget.floor = 0;
      MergeBudget.factor = 1;

      // Repeated references take the count past the limit, which is the size.
      String limitOf(final Object input, [final Object? Function()? value]) {
        try {
          QS.decode(
            input,
            DecodeOptions(
              listLimit: 1000000,
              decoder: (final String? item, {final charset, final kind}) =>
                  switch (item) {
                'M' => repeated,
                'Q' => value!(),
                'W' => <String, dynamic>{'b': value!()},
                _ => item,
              },
            ),
          );
        } on RangeError catch (error) {
          return '${error.message}';
        }
        throw StateError('nothing was thrown');
      }

      for (final (String name, Object Function() item) in [
        ('lists', () => List<String>.filled(1000, 'v')),
        ('sets', () => <int>{for (int i = 0; i < 1000; i++) i}),
      ]) {
        List<Object> list() => [item(), item()];
        Object lazy() => Queue<Object>.of(list());

        for (final Map<String, dynamic> Function(Object) input in [
          (v) => {'a[]': v},
          (v) => {'a': v, 'a[0][b]': '1'},
          (v) => {'a': v, 'a[k]': '1'},
          (v) => {'a[]': '1', 'a': v},
          (v) => {'a[k]': '1', 'a': v},
          (v) => {
                'a[b]': '1',
                'a': {'b': v},
              },
        ]) {
          Map<String, dynamic> whole(final Object v) => {
                ...input(v),
                for (int i = 0; i < 4; i++) 'r$i[]': repeated,
              };
          expect(
            limitOf(whole(lazy())),
            limitOf(whole(list())),
            reason: '$name, ${input(0)}',
          );
        }

        for (final String query in [
          'a=Q&a=1',
          'a=Q&a[0][b]=1',
          'a=Q&a[k]=1',
          'a[0][b]=1&a=Q',
          'a[k]=1&a=Q',
          'a[b]=1&a=W',
        ]) {
          final String whole = '$query&s=M&t=M&u=M&s[k]=1&t[k]=1&u[k]=1';
          expect(
            limitOf(whole, lazy),
            limitOf(whole, list),
            reason: '$name, $query',
          );
        }
      }
    });

    test('has what a lazy value makes once, though it makes it each time', () {
      final Iterable<Object> made =
          Iterable<Object>.generate(100, (_) => <String>['v']);
      final List<String> long = List<String>.filled(3000, 'v');
      MergeBudget.floor = 0;
      MergeBudget.factor = 1;

      expect(
        () => QS.decode({
          for (int i = 0; i < 4; i++) 'a$i[]': made,
          for (int i = 0; i < 8; i++) 'r$i[]': long,
        }),
        throwsA(
          isA<RangeError>().having(
            (final RangeError error) => error.message,
            'message',
            // 48 characters of keys, the value and what it holds, the long
            // list.
            contains('more than 3248 entries'),
          ),
        ),
      );
    });

    test('has nothing that decode made', () {
      MergeBudget.floor = 0;
      MergeBudget.factor = 1;
      final List<String> long = List<String>.filled(3000, 'v');

      expect(
        () => QS.decode({
          // The list of the set is copied for `a[]`, and the copy for `a[k]`.
          'a': <Object>{
            ['1', '2', '3'],
          },
          'a[]': 'x',
          'a[k]': 'y',
          for (int i = 0; i < 8; i++) 'r$i[]': long,
        }),
        throwsA(
          isA<RangeError>().having(
            (final RangeError error) => error.message,
            'message',
            // 40 characters of keys, the set, its list and the long list.
            contains('more than 3044 entries'),
          ),
        ),
      );
    });

    test('leaves out a value that was dropped and cannot be read', () {
      final Map<String, dynamic> unrelated = <String, dynamic>{};
      MergeBudget.floor = 0;
      MergeBudget.factor = 1000;

      for (final (String name, Object value) in [
        ('list', unreadableList()),
        ('set', <dynamic>{1}.cast<String>()),
        ('map', <String, dynamic>{'a': 1}.cast<String, String>()),
        ('view', UnmodifiableListView<String>(unreadableList())),
        ('inside a list', [unreadableList()]),
      ]) {
        for (final (Duplicates duplicates, String query) in [
          (Duplicates.first, 'c=1&c=C'),
          (Duplicates.last, 'c=C&c=1'),
        ]) {
          expect(
            QS.decode(
              '$query&x=E&y=E&a[k]=E&a[j]=1',
              DecodeOptions(
                duplicates: duplicates,
                decoder: (final String? item, {final charset, final kind}) =>
                    switch (item) {
                  'E' => unrelated,
                  'C' => value,
                  _ => item,
                },
              ),
            )['c'],
            '1',
            reason: '$name, ${duplicates.name}',
          );
        }
      }
    });

    test('has the entries of every map, list and set', () {
      expect(
        _limitFor({
          'a': [
            ['x', 'y'],
          ],
          'b': {
            'c': <Object>{'1', 2},
          },
          's': <Object>{
            'p',
            {'q': 'r'},
            ['t'],
          },
          't': Uint8List(7),
        }),
        // 4 keys, 3 in the lists, 3 in the map and its set, 5 in the set and
        // what it holds, and 7 in the typed data.
        22,
      );
    });

    test('has each container once', () {
      final List<String> list = ['x', 'y'];

      expect(_limitFor({'a': list, 'b': list}), 4);
      expect(_limitFor({'a': SelfMap('m')}), 2);
    });

    test('has the defined elements of a sparse list', () {
      expect(_limitFor({'a': SparseList()..put(100, 'x')}), 2);
    });

    test('has the further items of a string that is split', () {
      expect(_limitFor({'a': 'x,y,z'}, splitCommas: true), 3);
      expect(_limitFor({'a': 'x,y,z'}), 1);
    });

    test('has the entries of an iterable, once it is read', () {
      final Iterable<int> iterable = Iterable<int>.generate(7);
      final List<int> list = [1, 2, 3];

      expect(
        _limitFor(
          {'a': iterable},
          noting: (final MergeBudget budget) => budget
            ..note(iterable, 7)
            ..note(iterable, 7)
            ..note(list, 3),
        ),
        8,
      );
    });

    test('is measured once, however often the limit is worked out', () {
      MergeBudget.floor = 0;
      MergeBudget.factor = 1;
      final List<String> list = List<String>.filled(1000, 'v');

      expect(
        () => QS.decode({for (int i = 0; i < 10; i++) 'k$i[]': list}),
        throwsA(
          isA<RangeError>().having(
            (final RangeError error) => error.message,
            'message',
            // 10 keys of 4 characters, and the list once.
            contains('more than 1040 entries'),
          ),
        ),
      );
    });

    test('lets a long iterable through', () {
      expect(
        () => QS.decode(
          countingInput({'a[]': Iterable<int>.generate(200000)}),
        ),
        returnsNormally,
      );
    });

    test('lets a long comma string of the input through', () {
      expect(
        () => QS.decode(
          countingInput({'a[]': 'x,' * 200000}),
          const DecodeOptions(comma: true),
        ),
        returnsNormally,
      );
    });

    test('grows with the number of entries in the input', () {
      const int count = 65537;
      expect(2 * count, greaterThan(MergeBudget.floor));

      final List<dynamic> rows = QS.decode(
          rowMerges(count), const DecodeOptions(listLimit: count))['a'];

      expect(rows, hasLength(count));
      expect(rows.last, {'n': '${count - 1}', 'id': '1'});
    });

    test('grows with the entries of every container in the input', () {
      Map<String, dynamic> input(final Object other) => {
            ...repeatedMerges({'k': 'v'}, 17),
            'z': other,
          };
      final List<String> entries = List<String>.filled(20000, '1');

      expect(() => QS.decode(input('')), throwsMergeLimit);
      expect(() => QS.decode(input(entries)), returnsNormally);
      expect(() => QS.decode(input({'y': entries})), returnsNormally);
      expect(
        () => QS.decode(input(<Object>{for (int i = 0; i < 20000; i++) i})),
        returnsNormally,
      );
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
  });

  group('decode merge limit input size of a query', () {
    /// The limit that [query] is refused at, with a factor of one.
    int limitOf(final String query, final DecodeOptions options) {
      MergeBudget.floor = 0;
      MergeBudget.factor = 1;
      try {
        QS.decode(query, options);
      } on RangeError catch (error) {
        return int.parse(
          RegExp(r'more than (\d+)').firstMatch('${error.message}')!.group(1)!,
        );
      }
      throw StateError('nothing was thrown');
    }

    test('has its keys and each returned container once', () {
      // 6 for the three keys, 13 for the values, those not read yet too, and 3
      // for the list however often it is returned.
      expect(
        limitOf(
          'abc=S&de=S&q=vwxyz${'&de=S' * 10}',
          optionsReturning(['x', 'y', 'z']),
        ),
        22,
      );
    });

    test('has each of its values, and each item of a comma value', () {
      const int n = 100001;
      final String items = List<String>.filled(n, '1').join(',');
      final List<dynamic> unrelated = <dynamic>[];

      for (final String query in [
        'a[k]=x&a=$items',
        'a=$items&a[]=x&a[k]=x',
        'a[k]=x${'&a=1' * n}',
        'a[k]=x${'&a[]=1' * n}',
        'a[k]=x${'&a' * n}',
      ]) {
        for (final int listLimit in [20, 1000000]) {
          expect(
            QS.decode(
              'x=E&y=E&$query',
              DecodeOptions(
                comma: true,
                listLimit: listLimit,
                parameterLimit: double.infinity,
                decoder: (final String? value, {final charset, final kind}) =>
                    value == 'E' ? unrelated : value,
              ),
            )['a'],
            hasLength(greaterThan(n)),
          );
        }
      }
    });

    test('has what a returned container holds', () {
      final List<Object> nested = [
        ['x', 'y'],
        'p',
        'q',
      ];

      // The key, 5 in the lists and 7 values.
      expect(
          limitOf('a=S&a=S&a=S&a=S&a=S&a=S&a=S', optionsReturning(nested)), 13);
    });

    test('has a lazy list once it is read', () {
      final Iterable<String> lazy = ['x', 'y', 'z'].map((final e) => e);

      // The key, 3 in the list and 4 values.
      expect(limitOf('a=S&a=S&a=S&a=S', optionsReturning(lazy)), 8);
    });

    test('has a key once however often it is overwritten', () {
      expect(
        limitOf(
          'de=S&de=S&de=S&de=S&de=S',
          optionsReturning(
            ['x', 'y', 'z'],
            comma: true,
            listLimit: 0,
            duplicates: Duplicates.last,
          ),
        ),
        // The key, 3 in the list and 5 values.
        10,
      );
    });
  });

  group('decode merge limit input size of what is not read yet', () {
    int limitOf(final String query, final DecodeOptions options) {
      MergeBudget.floor = 0;
      MergeBudget.factor = 1;
      try {
        QS.decode(query, options);
      } on RangeError catch (error) {
        return int.parse(
          RegExp(r'more than (\d+)').firstMatch('${error.message}')!.group(1)!,
        );
      }
      throw StateError('nothing was thrown');
    }

    String uses(final int count) => List<String>.filled(count, 'a=S').join('&');

    test('has its keys, so that their place is all one', () {
      final DecodeOptions options =
          optionsReturning(List<String>.filled(5000, 'v'));
      final String key = 'k' * 20000;

      expect(
        QS.decode('$key=v&${uses(25)}', options)['a'],
        hasLength(125000),
      );
      expect(
        QS.decode('${uses(25)}&$key=v', options)['a'],
        hasLength(125000),
      );
    });

    test('has its values and comma items, so that their place is all one', () {
      final DecodeOptions options =
          optionsReturning(List<String>.filled(5000, 'v'), comma: true)
              .copyWith(listLimit: 1000000, parameterLimit: double.infinity);
      for (final String other in [
        'b=1${'&b=1' * 20000}',
        'b=1${',1' * 20000}',
        'b${'&b' * 20000}',
      ]) {
        final String name = other.substring(0, 7);
        for (final String query in [
          '$other&${uses(25)}',
          '${uses(25)}&$other',
        ]) {
          expect(
            QS.decode(query, options)['a'],
            hasLength(125000),
            reason: name,
          );
        }
      }
    });

    test('has each key once, and neither the sentinel nor an empty key', () {
      expect(
        limitOf(
          '${uses(20)}&bbbb=1&bbbb=2&utf8=%E2%9C%93&[c=]=3&=4',
          optionsReturning(['x', 'v', 'u']).copyWith(charsetSentinel: true),
        ),
        // 'a', 'bbbb' and '[c=]', 23 values and 3 in the list.
        9 + 23 + 3,
      );
    });

    test('has the items of a comma value only when comma splits it', () {
      for (final (bool comma, int items) in [(true, 3), (false, 1)]) {
        expect(
          limitOf(
            '${uses(5)}&b=1,2,3',
            optionsReturning(['x', 'v', 'u'], comma: comma),
          ),
          // The two keys, 5 values of 'a', the items of 'b' and the list.
          2 + 5 + items + 3,
          reason: 'comma: $comma',
        );
      }
    });

    test('takes its keys without decoding them', () {
      final List<String> keys = [];
      final List<String> list = List<String>.filled(60000, 'v');
      final DecodeOptions options = DecodeOptions(
        listLimit: 10000000,
        decoder: (value, {charset, kind}) {
          if (kind == DecodeKind.key) keys.add(value!);
          return value == 'L' ? list : value;
        },
      );
      MergeBudget.factor = 1;

      expect(
        () => QS.decode('a=L&a=L&b=1&c=2', options),
        throwsMergeLimit,
      );
      expect(keys, ['a', 'a']);
    });

    test('has no container that the decoder has not returned yet', () {
      final List<String> list = List<String>.filled(5000, 'v');
      final List<String> large = List<String>.filled(20000, 'v');
      final DecodeOptions options = DecodeOptions(
        listLimit: 10000000,
        decoder: (value, {charset, kind}) =>
            switch (value) { 'S' => list, 'B' => large, _ => value },
      );

      expect(
        QS.decode('b=B&${uses(25)}', options)['a'],
        hasLength(125000),
      );
      expect(() => QS.decode('${uses(25)}&b=B', options), throwsMergeLimit);
    });
  });
}
