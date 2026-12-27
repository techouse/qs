import 'dart:collection';
import 'dart:typed_data' show Uint8List;

import 'package:qs_dart/qs_dart.dart';
import 'package:qs_dart/src/models/merge_budget.dart';
import 'package:qs_dart/src/utils.dart';
import 'package:test/test.dart';

import '../support/merge_limit_helpers.dart';

/// An iterable of the caller that does not support `map`.
class _IteratorOnly extends IterableBase<dynamic> {
  @override
  Iterator<dynamic> get iterator => ['q'].iterator;

  @override
  Iterable<T> map<T>(final T Function(dynamic) toElement) =>
      throw UnsupportedError('map');
}

void main() {
  final int floor = MergeBudget.floor;
  final int factor = MergeBudget.factor;

  tearDown(() {
    MergeBudget.floor = floor;
    MergeBudget.factor = factor;
  });

  group('decode merge limit allows', () {
    test('an iterable that only its iterator can read', () {
      for (final (Map<String, dynamic> input, Object expected) in [
        ({'a': _IteratorOnly(), 'a[1]': 'x'}, ['q', 'x']),
        ({'a': _IteratorOnly(), 'a[k]': 'x'}, {'0': 'q', 'k': 'x'}),
        ({'a[k]': 'x', 'a': _IteratorOnly()}, {'k': 'x', '0': 'q'}),
        ({'a': 'x', '[a]': _IteratorOnly()}, ['x', 'q']),
        ({'a[]': _IteratorOnly()}, ['q']),
      ]) {
        expect(QS.decode(input), {'a': expected}, reason: '${input.keys}');
      }
    });

    final List<String> list = List<String>.filled(1000, 'v');
    final Map<String, String> map = {
      for (int i = 0; i < 1000; i++) 'k$i': 'v',
    };
    String pairs(final int uses, final String Function(int) pair) =>
        List<String>.generate(uses, pair).join('&');

    for (final (String name, String query) in [
      ('a=M', pairs(150, (_) => 'a=S')),
      ('a[]=M', pairs(150, (_) => 'a[]=S')),
      ('a=1, then a=M', 'a=1&${pairs(150, (_) => 'a=S')}'),
      ('a=1, then a[]=M', 'a=1&${pairs(150, (_) => 'a[]=S')}'),
      ('a[]=1, then a=M', 'a[]=1&${pairs(150, (_) => 'a=S')}'),
      ('a[]=1, then a[]=M', 'a[]=1&${pairs(150, (_) => 'a[]=S')}'),
      ('a=M and a[]=M folded', pairs(75, (_) => 'a=S&a[]=S')),
    ]) {
      test('one map of 1,000 entries 150 times under one key: $name', () {
        for (final int listLimit in [20, 1 << 30]) {
          expect(
            () => QS.decode(query, optionsReturning(map, listLimit: listLimit)),
            returnsNormally,
          );
        }
      });
    }

    test('different long byte lists while a list repeats elsewhere', () {
      final Map<String, Object> values = {
        'Y': ['y'],
        for (int i = 0; i < 12; i++) 'B$i': Uint8List(10000),
      };
      final DecodeOptions options = DecodeOptions(
        decoder: (value, {charset, kind}) => values[value] ?? value,
      );

      expect(
        () => QS.decode('x=Y&y=Y&${pairs(12, (i) => 'file=B$i')}', options),
        returnsNormally,
      );
    });

    for (final String key in ['a[]y', 'a[][]y']) {
      test('a list 50 times under $key, and refuses it 101 times', () {
        final DecodeOptions options =
            optionsReturning(list, listLimit: 1 << 30);

        expect(
          () => QS.decode(pairs(50, (_) => '$key=S'), options),
          returnsNormally,
        );
        expect(
          () => QS.decode(pairs(101, (_) => '$key=S'), options),
          throwsMergeLimit,
        );
      });
    }

    test('a list 50 times under a key that the decoder renames to a[]', () {
      final DecodeOptions options = DecodeOptions(
        listLimit: 1 << 30,
        decoder: (value, {charset, kind}) => switch (value) {
          'K' => 'a[]',
          'S' => list,
          _ => value,
        },
      );

      expect(
        () => QS.decode(pairs(50, (_) => 'K=S'), options),
        returnsNormally,
      );
    });

    test('a list 95 times under one key with comma, and refuses 102', () {
      final DecodeOptions options = optionsReturning(list, comma: true);

      expect(
        () => QS.decode(pairs(95, (_) => 'a=S'), options),
        returnsNormally,
      );
      expect(
        () => QS.decode(pairs(102, (_) => 'a=S'), options),
        throwsMergeLimit,
      );
    });

    test('101 long keys that hold = inside brackets', () {
      final String pad = 'k' * 200;

      expect(
        () => QS.decode(
          pairs(101, (i) => 'p$i[=$pad]=S&p$i[=$pad]=x'),
          optionsReturning(list),
        ),
        returnsNormally,
      );
    });
  });

  group('decode merge limit', () {
    test('applies to a container merged into itself', () {
      final Map<String, dynamic> shared = {'k': 'v'};
      final dynamic result = QS.decode(repeatedMerges(shared, 12));
      expect(result['a']['0']['k'], hasLength(4096));

      MergeBudget.floor = 1000;
      expect(() => QS.decode(repeatedMerges(shared, 12)), throwsMergeLimit);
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
      MergeBudget.floor = 4;
      expect(() => QS.decode(input()), throwsMergeLimit);
    });

    test('applies to a decoder value that holds itself', () {
      expect(
        () => QS.decode('a[]=S&a[0]=S', optionsReturning(SelfMap('self'))),
        throwsMergeLimit,
      );
    });

    test('applies to a decoder set that holds itself', () {
      final Set<Object> set = {};
      set.add(set);
      final SelfMap map = SelfMap('0');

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
        throwsMergeLimit,
      );
    });

    test('applies to nested decoder values', () {
      Map<String, dynamic> nested = {'v': 'x'};
      for (int i = 0; i < 16; i++) {
        nested = {'p': nested, 'q': nested};
      }

      expect(
        () => QS.decode('a[]=S&a[0]=S', optionsReturning(nested)),
        throwsMergeLimit,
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
        throwsMergeLimit,
      );
    });

    test('applies to a decoder list under many keys sent plain and with []',
        () {
      final List<String> list = List<String>.filled(1000, 'v');
      final String query = [
        for (int i = 0; i < 200; i++) 'k$i=S&k$i[]=x',
      ].join('&');

      expect(() => QS.decode(query, optionsReturning(list)), throwsMergeLimit);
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
              optionsReturning(shared, comma: true, listLimit: listLimit),
            )['a'],
            isNotNull,
          );
          expect(shared, {'k': 'v'});
        }
      }
    });

    test('leaves the input and the next call alone after an error', () {
      final Map<String, dynamic> shared = {'k': 'v'};
      final Map<String, dynamic> input = repeatedMerges(shared, 18);

      for (int i = 0; i < 2; i++) {
        expect(() => QS.decode(input), throwsMergeLimit);
        expect(shared, {'k': 'v'});
        expect(input['a'], List<Object>.filled(18, shared));
        expect(QS.decode({'a': shared}), {
          'a': {'k': 'v'},
        });
      }
    });

    test(
        'applies to repeated appends on identity and SplayTreeMap overflow maps',
        () {
      final Map<String, dynamic> idSeed =
          LinkedHashMap<String, dynamic>.identity()
            ..addAll({for (int i = 0; i < 2000; i++) '$i': 'v'});
      final Map<dynamic, dynamic> pureIdentityOverflow = QS
          .decode({'o': idSeed, 'o[2000]': 'w'})['o'] as Map<dynamic, dynamic>;
      final Map<dynamic, dynamic> broadIdentityOverflow = Utils.markOverflow(
        Map<dynamic, dynamic>.identity()
          ..addAll({for (int i = 0; i < 2000; i++) '$i': 'v'}),
        1999,
      );
      final Map<dynamic, dynamic> standardOverflow = QS.decode(
        'o=1${',1' * 2000}',
        const DecodeOptions(comma: true, listLimit: 1),
      )['o'] as Map<dynamic, dynamic>;
      final SplayTreeMap<String, dynamic> splayOverflow = Utils.markOverflow(
        SplayTreeMap<String, dynamic>()
          ..addAll({for (int i = 0; i < 2000; i++) '$i': 'v'}),
        1999,
      );

      expect(Utils.scansToAppend(pureIdentityOverflow), isTrue);
      expect(Utils.scansToAppend(broadIdentityOverflow), isTrue);
      expect(Utils.scansToAppend(splayOverflow), isTrue);
      expect(Utils.scansToAppend(standardOverflow), isFalse);

      final String dupQuery = 'b=T&c=T&a=O${'&a=x' * 100}';
      final String foldQuery = 'b=T&c=T&a=O${'&a[]=x' * 100}';
      final String multiKeyQuery =
          'b=T&c=T${List<String>.generate(100, (final int i) => '&p$i=O&p$i=x').join()}';

      expect(
        () => QS.decode(dupQuery, optionsDecoding({'O': pureIdentityOverflow})),
        throwsMergeLimit,
      );
      expect(
        () =>
            QS.decode(foldQuery, optionsDecoding({'O': pureIdentityOverflow})),
        throwsMergeLimit,
      );
      expect(
        () =>
            QS.decode(dupQuery, optionsDecoding({'O': broadIdentityOverflow})),
        throwsMergeLimit,
      );

      // Standard LinkedHashMap overflow maps append in O(1) without scanning.
      final Map<String, dynamic> standardResult = QS.decode(
        dupQuery,
        optionsDecoding({'O': standardOverflow}),
      );
      expect(standardResult['a'], hasLength(2101));
      expect(standardOverflow, hasLength(2001));

      // Copying a SplayTreeMap overflow map turns it into a standard map, so
      // repeated appends on one key stay linear, while repeated copies across
      // keys hit the merge limit.
      Utils.debugDecodeWork = 0;
      final Map<String, dynamic> splayResult = QS.decode(
        dupQuery,
        optionsDecoding({'O': splayOverflow}),
      );
      expect(splayResult['a'], hasLength(2100));
      expect(splayOverflow, hasLength(2000));
      expect(Utils.debugDecodeWork, lessThan(10000));
      expect(
        () => QS.decode(multiKeyQuery, optionsDecoding({'O': splayOverflow})),
        throwsMergeLimit,
      );
    });

    test('a full overflow map is refused before a lazy value is read', () {
      int reads = 0;
      final Object over = QS.decode('o[25]=x')['o'] as Object;
      final Iterable<String> lazy = Iterable<String>.generate(2, (final int i) {
        reads++;
        return 'y';
      });

      final Matcher throwsListLimit = throwsA(
        isA<RangeError>().having(
          (final RangeError e) => e.message,
          'message',
          startsWith('List limit exceeded'),
        ),
      );

      expect(
        () => QS.decode(
          'a=O&a=Y',
          optionsDecoding({'O': over, 'Y': lazy}).copyWith(
            throwOnLimitExceeded: true,
          ),
        ),
        throwsListLimit,
      );
      expect(reads, 0);

      expect(
        () => QS.decode(
          'a[]=O&a=Y',
          optionsDecoding({'O': over, 'Y': lazy}).copyWith(
            throwOnLimitExceeded: true,
          ),
        ),
        throwsListLimit,
      );
      expect(reads, 0);

      expect(
        () => QS.decode(
          'a=O&a=Y',
          optionsDecoding({'O': over, 'Y': lazy}, listLimit: -1).copyWith(
            throwOnLimitExceeded: true,
          ),
        ),
        throwsA(
          isA<RangeError>().having(
            (final RangeError e) => e.message,
            'message',
            'List parsing is disabled (listLimit < 0).',
          ),
        ),
      );
      expect(reads, 0);
    });

    test('applies whatever the list options say', () {
      for (final (bool throws, int listLimit) in [
        (false, 20),
        (false, 100),
        (true, 200000),
      ]) {
        expect(
          () => QS.decode(
            repeatedMerges({'k': 'v'}, 18),
            DecodeOptions(
              throwOnLimitExceeded: throws,
              listLimit: listLimit,
            ),
          ),
          throwsMergeLimit,
          reason: 'throwOnLimitExceeded: $throws, listLimit: $listLimit',
        );
      }
    });
  });

  // A sparse list knows how many elements it has, so a value that is added to
  // one longer than `listLimit` reads that value only.
  test('a sparse list past listLimit is not counted for each value it gets',
      () {
    final Map<String, dynamic> result = QS.decode(
      'x=E&y=E&a[19999]=x&a[]=y&'
      '${List<String>.generate(2000, (final int i) => 'a[$i]=v').join('&')}',
      DecodeOptions(
        listLimit: 20000,
        parameterLimit: 10000,
        decoder: (final String? value, {final charset, final kind}) =>
            value == 'E' ? const <dynamic>[] : value,
      ),
    );

    expect(result['a'], hasLength(2002));
  });
}
