import 'dart:collection';

import 'package:qs_dart/qs_dart.dart';
import 'package:qs_dart/src/models/merge_budget.dart';
import 'package:test/test.dart';

import '../support/merge_limit_helpers.dart';

/// Equal to every other of its kind, though a set may hold several.
class _Same {
  @override
  bool operator ==(final Object other) => other is _Same;

  @override
  int get hashCode => 1;
}

/// A set of the caller that does not say its length.
class _NoLength extends SetBase<dynamic> {
  _NoLength([this._items = const {'q', 'r'}]);

  final Set<dynamic> _items;

  @override
  Iterator<dynamic> get iterator => _items.iterator;

  @override
  int get length => throw UnsupportedError('length');

  @override
  bool contains(final Object? element) => toSet().contains(element);

  @override
  dynamic lookup(final Object? element) => toSet().lookup(element);

  @override
  Set<dynamic> toSet() => {..._items};

  @override
  bool add(final dynamic value) => throw UnsupportedError('add');

  @override
  bool remove(final Object? value) => throw UnsupportedError('remove');
}

/// A set without a length whose iterator can only be consumed once (either
/// throwing or yielding empty on subsequent reads).
class _OneShotNoLength extends _NoLength {
  _OneShotNoLength([
    super.items = const {'q', 'r'},
    this._throwOnSecondRead = true,
  ]);

  final bool _throwOnSecondRead;
  int reads = 0;

  @override
  Iterator<dynamic> get iterator {
    reads++;
    if (reads == 1) return super.iterator;
    if (_throwOnSecondRead) {
      throw StateError('iterator read twice');
    }
    return const <dynamic>[].iterator;
  }
}

/// A list of the caller that counts how often its length is read.
class _LengthReads extends ListBase<dynamic> {
  int reads = 0;

  @override
  Iterator<dynamic> get iterator => ['q', 'r'].iterator;

  @override
  int get length {
    reads++;
    return 2;
  }

  @override
  set length(final int value) => throw UnsupportedError('length');

  @override
  dynamic operator [](final int index) => ['q', 'r'][index];

  @override
  void operator []=(final int index, final dynamic value) =>
      throw UnsupportedError('[]=');
}

void main() {
  final int floor = MergeBudget.floor;
  final int factor = MergeBudget.factor;

  tearDown(() {
    MergeBudget.floor = floor;
    MergeBudget.factor = factor;
  });

  group('decode merge limit and one list of 1,000 items', () {
    final List<String> list = List<String>.filled(1000, 'v');
    String repeated(final int uses, final String Function(int) pair) =>
        List<String>.generate(uses, pair).join('&');

    test('does not ask the class of the caller for a length to count', () {
      expect(QS.decode({'a[]': _NoLength()}), {
        'a': ['q', 'r'],
      });

      final Set<dynamic> set = _NoLength();
      expect(QS.decode({'a': set, '[a]': 'x'}), {
        'a': {'q', 'r', 'x'},
      });
      expect(
        QS.decode({
          'a[k]': set,
          'a': {'k': 'x'},
        }),
        {
          'a': {
            'k': {'q', 'r', 'x'},
          },
        },
      );

      for (final int listLimit in [0, 20]) {
        final _LengthReads list = _LengthReads();
        QS.decode('a[]y=S', optionsDecoding({'S': list}, listLimit: listLimit));

        // Copying the list reads it once on the VM, and not at all on the web.
        expect(list.reads, lessThan(2), reason: 'listLimit: $listLimit');
      }
    });

    test(
        'does not ask a set of the decoder under a decoded [] key for a length',
        () {
      final DecodeOptions options = optionsUnderBrackets(_NoLength());

      expect(QS.decode('K=S&J=S', options), {
        'a': ['q', 'r'],
        'b': ['q', 'r'],
      });
      expect(
        QS.decode('K=S&J=S', optionsUnderBrackets(_NoLength(), listLimit: 0)),
        {
          'a': {'0': 'q', '1': 'r'},
          'b': {'0': 'q', '1': 'r'},
        },
      );
      expect(QS.decode('K=x&K=S', options), {
        'a': ['x', 'q', 'r'],
      });

      final Set<dynamic> standalone = _NoLength();
      expect(
        identical(
            QS.decode('a=S', optionsReturning(standalone))['a'], standalone),
        isTrue,
      );

      final Set<dynamic> big =
          _NoLength({for (int i = 0; i < 5000; i++) 'v$i'});
      final DecodeOptions many = DecodeOptions(
        listLimit: 100000,
        decoder: (final String? item, {final charset, final kind}) =>
            item == 'S'
                ? big
                : (item != null && item.startsWith('K') ? '$item[]' : item),
      );
      expect(
        () => QS.decode(repeated(30, (final int i) => 'K$i=S'), many),
        throwsMergeLimit,
      );
    });

    test('does not ask a set of the decoder under a repeated key for a length',
        () {
      final DecodeOptions options =
          optionsDecoding({'S': _NoLength()}, listLimit: 20);

      for (final (String query, List<String> expected) in [
        ('a=S&a', ['q', 'r', '']),
        ('a=S&a=x', ['q', 'r', 'x']),
        ('a=S&a=S', ['q', 'r', 'q', 'r']),
        ('a=S&a=x&a=y', ['q', 'r', 'x', 'y']),
        ('a=x&a=S', ['x', 'q', 'r']),
        ('a=x&a=y&a=S', ['x', 'y', 'q', 'r']),
        ('a=x&a[]=y&a=S', ['x', 'y', 'q', 'r']),
      ]) {
        expect(QS.decode(query, options), {'a': expected}, reason: query);
      }
      expect(
        QS.decode('${repeated(21, (_) => 'a=p')}&a=S', options)['a'],
        allOf(isA<Map>(), hasLength(23), containsPair('22', 'r')),
      );
      expect(
        () => QS.decode(
          'a=S&a=x',
          optionsDecoding({'S': _NoLength()}, listLimit: 2).copyWith(
            throwOnLimitExceeded: true,
          ),
        ),
        throwsA(
          isA<RangeError>().having(
            (final RangeError e) => e.message,
            'message',
            startsWith('List limit exceeded'),
          ),
        ),
      );
    });

    test('does not ask a set of the decoder for a length under comma', () {
      final Set<dynamic> set = _NoLength();
      final DecodeOptions commaOptions = optionsReturning(set, comma: true);

      // Standalone Set within listLimit keeps its identity.
      expect(identical(QS.decode('a=S', commaOptions)['a'], set), isTrue);

      // Duplicate combine with comma enabled succeeds without calling length.
      expect(QS.decode('a=S&a=S', commaOptions), {
        'a': ['q', 'r', 'q', 'r'],
      });
      expect(
        QS.decode('a=S&a=S', optionsReturning(set, comma: true, listLimit: 1)),
        {
          'a': {'0': 'q', '1': 'r', '2': 'q', '3': 'r'},
        },
      );

      // Promotion past listLimit (soft and strict) works without length.
      expect(
        QS.decode('a=S', optionsReturning(set, comma: true, listLimit: 1)),
        {
          'a': {'0': 'q', '1': 'r'},
        },
      );
      expect(
        () => QS.decode(
          'a=S',
          optionsReturning(set, comma: true, listLimit: 1).copyWith(
            throwOnLimitExceeded: true,
          ),
        ),
        throwsA(
          isA<RangeError>().having(
            (final RangeError e) => e.message,
            'message',
            startsWith('List limit exceeded'),
          ),
        ),
      );
      expect(
        () => QS.decode(
          'a=S',
          optionsReturning(_NoLength(const {}), comma: true, listLimit: -1)
              .copyWith(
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

      // Repeated unpromoted scans of a large Set without length still hit budget.
      final Set<dynamic> big =
          _NoLength({for (int i = 0; i < 5000; i++) 'v$i'});
      expect(
        () => QS.decode(
          repeated(30, (final int i) => 'p$i=S'),
          optionsReturning(big, comma: true, listLimit: 10000),
        ),
        throwsMergeLimit,
      );
    });

    test('reads a single-use no-length set at most once under comma', () {
      for (final bool throwOnSecond in [true, false]) {
        final String mode = throwOnSecond ? 'throwing' : 'emptying';

        // Standalone a=S retains original Set identity with 1 iterator read.
        final _OneShotNoLength standalone =
            _OneShotNoLength(const {'q', 'r'}, throwOnSecond);
        final Map<String, dynamic> standaloneRes = QS.decode(
          'a=S',
          optionsReturning(standalone, comma: true, listLimit: 10),
        );
        expect(identical(standaloneRes['a'], standalone), isTrue, reason: mode);
        expect(standalone.reads, 1, reason: '$mode standalone');

        for (final (String query, Object expected, bool strict) in [
          ('a=S&a=x', ['q', 'r', 'x'], false),
          ('a=S&a', ['q', 'r', ''], false),
          ('a=x&a=S', ['x', 'q', 'r'], false),
          ('a=x&a=S', ['x', 'q', 'r'], true),
          ('a=S&a[]=x', ['q', 'r', 'x'], false),
          ('a[]=x&a=S', ['x', 'q', 'r'], false),
          ('a=S&a=S', ['q', 'r', 'q', 'r'], false),
          ('a=S&a=S', ['q', 'r', 'q', 'r'], true),
          ('a=S&[a]=x', {'q', 'r', 'x'}, false),
          ('a=S&a[k]=x', {'0': 'q', '1': 'r', 'k': 'x'}, false),
          ('a[k]=x&a=S', {'k': 'x', '0': 'q', '1': 'r'}, false),
          ('a=S&a[0]=x', ['q', 'r', 'x'], false),
          ('a[0]=x&a=S', ['x', 'q', 'r'], false),
        ]) {
          final _OneShotNoLength set =
              _OneShotNoLength(const {'q', 'r'}, throwOnSecond);
          final Map<String, dynamic> result = QS.decode(
            query,
            optionsReturning(set, comma: true, listLimit: 10).copyWith(
              throwOnLimitExceeded: strict,
            ),
          );
          expect(
            result,
            {'a': expected},
            reason: '$mode $query strict=$strict',
          );
          expect(set.reads, 1, reason: '$mode $query strict=$strict reads');
        }

        // Decoded [] key under comma reuses the snapshot without a second read.
        final _OneShotNoLength bracketSet =
            _OneShotNoLength(const {'q', 'r'}, throwOnSecond);
        expect(
          QS.decode(
            'K=S',
            optionsUnderBrackets(bracketSet, listLimit: 10)
                .copyWith(comma: true),
          ),
          {
            'a': ['q', 'r'],
          },
          reason: '$mode K=S',
        );
        expect(bracketSet.reads, 1, reason: '$mode K=S reads');

        // Over-limit promotion + duplicate and [] folding reuse the single snapshot.
        final _OneShotNoLength promoSet =
            _OneShotNoLength(const {'q', 'r'}, throwOnSecond);
        expect(
          QS.decode(
            'a=S&a=S',
            optionsReturning(promoSet, comma: true, listLimit: 1),
          ),
          {
            'a': {'0': 'q', '1': 'r', '2': 'q', '3': 'r'},
          },
          reason: '$mode promo a=S&a=S',
        );
        expect(promoSet.reads, 1, reason: '$mode promo a=S&a=S reads');

        final _OneShotNoLength promoFoldSet =
            _OneShotNoLength(const {'q', 'r'}, throwOnSecond);
        expect(
          QS.decode(
            'a=S&a[]=x',
            optionsReturning(promoFoldSet, comma: true, listLimit: 1),
          ),
          {
            'a': {'0': 'q', '1': 'r', '2': 'x'},
          },
          reason: '$mode promo a=S&a[]=x',
        );
        expect(promoFoldSet.reads, 1, reason: '$mode promo a=S&a[]=x reads');

        // Snapshot is not mutated by earlier in-place duplicate appends, and
        // standalone copies under other keys still retain original identity.
        final _OneShotNoLength multiKeySet =
            _OneShotNoLength(const {'q', 'r'}, throwOnSecond);
        final Map<String, dynamic> multiRes = QS.decode(
          'a=S&a=x&a=y&b=S&b=z&c=S',
          optionsReturning(multiKeySet, comma: true, listLimit: 10),
        );
        expect(multiRes['a'], ['q', 'r', 'x', 'y'], reason: '$mode multi a');
        expect(multiRes['b'], ['q', 'r', 'z'], reason: '$mode multi b');
        expect(identical(multiRes['c'], multiKeySet), isTrue,
            reason: '$mode multi c');
        expect(multiKeySet.reads, 1, reason: '$mode multi reads');

        // Duplicates.first and Duplicates.last also avoid a second read.
        for (final Duplicates policy in [Duplicates.first, Duplicates.last]) {
          for (final bool strict in [false, true]) {
            final _OneShotNoLength policySet =
                _OneShotNoLength(const {'q', 'r'}, throwOnSecond);
            final Map<String, dynamic> policyRes = QS.decode(
              'a=S&a=S',
              optionsReturning(
                policySet,
                comma: true,
                listLimit: 10,
                duplicates: policy,
              ).copyWith(throwOnLimitExceeded: strict),
            );
            expect(
              identical(policyRes['a'], policySet),
              isTrue,
              reason: '$mode ${policy.name} strict=$strict',
            );
            expect(
              policySet.reads,
              1,
              reason: '$mode ${policy.name} strict=$strict reads',
            );
          }
        }

        // Huge single-use no-length set still hits MergeBudget without a 2nd
        // iterator read (including during MergeBudget._measure()).
        final _OneShotNoLength big = _OneShotNoLength(
          {for (int i = 0; i < 5000; i++) 'v$i'},
          throwOnSecond,
        );
        expect(
          () => QS.decode(
            repeated(30, (final int i) => 'p$i=S'),
            optionsReturning(big, comma: true, listLimit: 10000),
          ),
          throwsMergeLimit,
          reason: '$mode big budget',
        );
        expect(big.reads, 1, reason: '$mode big budget reads');
      }
    });

    test('reads a single-use no-length set at most once with numeric entities',
        () {
      for (final bool throwOnSecond in [true, false]) {
        final String mode = throwOnSecond ? 'throwing' : 'emptying';
        for (final bool comma in [false, true]) {
          for (final Duplicates policy in [
            Duplicates.combine,
            Duplicates.first,
            Duplicates.last,
          ]) {
            for (final bool strict in [false, true]) {
              final _OneShotNoLength set =
                  _OneShotNoLength(const {'&#9786;', 'r'}, throwOnSecond);
              final Map<String, dynamic> result = QS.decode(
                'a=S&a=S',
                optionsReturning(
                  set,
                  comma: comma,
                  listLimit: 10,
                  duplicates: policy,
                  entities: true,
                ).copyWith(throwOnLimitExceeded: strict),
              );
              final List<String> expected = policy == Duplicates.combine
                  ? ['\u263A', 'r', '\u263A', 'r']
                  : ['\u263A', 'r'];
              expect(
                result,
                {'a': expected},
                reason: '$mode comma=$comma ${policy.name} strict=$strict',
              );
              expect(
                set.reads,
                1,
                reason:
                    '$mode comma=$comma ${policy.name} strict=$strict reads',
              );
            }
          }

          // Dropped incoming Duplicates.first value: 0 reads when soft, 1 read
          // when comma+strict checks listLimit (and reused by later keys).
          for (final bool strict in [false, true]) {
            final _OneShotNoLength dropped =
                _OneShotNoLength(const {'&#9786;', 'r'}, throwOnSecond);
            expect(
              QS.decode(
                'a=x&a=S',
                optionsReturning(
                  dropped,
                  comma: comma,
                  listLimit: 10,
                  duplicates: Duplicates.first,
                  entities: true,
                ).copyWith(throwOnLimitExceeded: strict),
              ),
              {'a': 'x'},
              reason: '$mode dropped comma=$comma strict=$strict',
            );
            expect(
              dropped.reads,
              comma && strict ? 1 : 0,
              reason: '$mode dropped comma=$comma strict=$strict reads',
            );

            // Entity conversion on a later key reuses an earlier comma snapshot.
            final _OneShotNoLength later =
                _OneShotNoLength(const {'&#9786;', 'r'}, throwOnSecond);
            expect(
              QS.decode(
                'a=x&a=S&b=S',
                optionsReturning(
                  later,
                  comma: comma,
                  listLimit: 10,
                  duplicates: Duplicates.first,
                  entities: true,
                ).copyWith(throwOnLimitExceeded: strict),
              ),
              {
                'a': 'x',
                'b': ['\u263A', 'r'],
              },
              reason: '$mode later comma=$comma strict=$strict',
            );
            expect(
              later.reads,
              1,
              reason: '$mode later comma=$comma strict=$strict reads',
            );
          }

          // Empty-bracket keys always combine even under Duplicates.first.
          final _OneShotNoLength bracketSet =
              _OneShotNoLength(const {'&#9786;', 'r'}, throwOnSecond);
          expect(
            QS.decode(
              'a[]=S&a[]=S',
              optionsReturning(
                bracketSet,
                comma: comma,
                listLimit: 10,
                duplicates: Duplicates.first,
                entities: true,
              ),
            ),
            {
              'a': [
                ['\u263A', 'r'],
                ['\u263A', 'r'],
              ],
            },
            reason: '$mode bracket comma=$comma',
          );
          expect(bracketSet.reads, 1, reason: '$mode bracket comma=$comma');
        }

        // MergeBudget still enforces the limit on a repeated 5,000-element
        // one-shot Set under numeric entities without a 2nd iterator read.
        final _OneShotNoLength bigDup = _OneShotNoLength(
          {for (int i = 0; i < 5000; i++) 'v$i'},
          throwOnSecond,
        );
        expect(
          () => QS.decode(
            repeated(30, (_) => 'a=S'),
            optionsReturning(bigDup, listLimit: 200000, entities: true),
          ),
          throwsMergeLimit,
          reason: '$mode big entities dup',
        );
        expect(bigDup.reads, 1, reason: '$mode big entities dup reads');

        final _OneShotNoLength bigComma = _OneShotNoLength(
          {for (int i = 0; i < 5000; i++) 'v$i'},
          throwOnSecond,
        );
        expect(
          () => QS.decode(
            repeated(30, (final int i) => 'p$i=S'),
            optionsReturning(bigComma,
                comma: true, listLimit: 20, entities: true),
          ),
          throwsMergeLimit,
          reason: '$mode big entities comma',
        );
        expect(bigComma.reads, 1, reason: '$mode big entities comma reads');
      }
    });

    test('counts a repeated set that does not say its length', () {
      final DecodeOptions options = optionsDecoding(
        {
          'S': _NoLength({for (int i = 0; i < 5000; i++) 'v$i'}),
        },
        listLimit: 20,
      );

      expect(
        QS.decode('${repeated(21, (_) => 'a=p')}&${repeated(10, (_) => 'a=S')}',
            options)['a'],
        hasLength(50021),
      );
      expect(
        () => QS.decode(
            '${repeated(21, (_) => 'a=p')}&${repeated(30, (_) => 'a=S')}',
            options),
        throwsMergeLimit,
      );
    });

    test('does not count texts merged with an empty set without a length', () {
      final DecodeOptions options =
          optionsDecoding({'S': _NoLength(const {})}, listLimit: 20);

      expect(
        QS.decode(
          'q=S&r=S&a=S&${repeated(500, (_) => '[a]=v')}&${repeated(250, (i) => 'a[k$i]=w')}',
          options,
        )['a'],
        hasLength(750),
      );
    });

    test('a set without a length is part of the size of the input', () {
      final Set<dynamic> items = {for (int i = 0; i < 20000; i++) 'v$i'};
      for (final Set<dynamic> set in [items, _NoLength(items)]) {
        Map<String, dynamic> input(final int uses) => {
              for (int i = 0; i < uses; i++) ...{'p$i': set, '[p$i]': 'x'},
            };

        expect(() => QS.decode(input(7)), returnsNormally);
        expect(() => QS.decode(input(15)), throwsMergeLimit);
      }
    });

    test('a key that the decoder lengthens leaves the values in the size', () {
      final List<String> list = List<String>.filled(1000, 'v');
      DecodeOptions options(final int length) => DecodeOptions(
            comma: true,
            listLimit: 10000000,
            decoder: (value, {charset, kind}) => switch (value) {
              'L' => 'k' * length,
              'S' => list,
              _ => value,
            },
          );
      String query(final int uses) =>
          'L=1&${List.filled(uses, 'a=S').join('&')}&b=${',' * 20000}';

      // The size is 21,000 and the length of the key, and a little more.
      expect(() => QS.decode(query(200), options(1)), returnsNormally);
      expect(() => QS.decode(query(250), options(10000)), returnsNormally);
      expect(() => QS.decode(query(250), options(1)), throwsMergeLimit);
      expect(() => QS.decode(query(350), options(10000)), throwsMergeLimit);
    });

    test('counts every element read of a set, also those equal in its copy',
        () {
      final Set<dynamic> set = Set<dynamic>.identity()
        ..addAll(List<_Same>.generate(1000, (_) => _Same()));
      Map<String, dynamic> input(final int uses) => {
            for (int i = 0; i < uses; i++) ...{'p$i': set, '[p$i]': 'x'},
          };

      expect(() => QS.decode(input(50)), returnsNormally);
      expect(() => QS.decode(input(150)), throwsMergeLimit);
    });

    test('lets through exactly 100,000 entries, and not 101,000', () {
      for (final int listLimit in [20, 10000000]) {
        final DecodeOptions options = DecodeOptions(
          listLimit: listLimit,
          decoder: (value, {charset, kind}) => value == 'S' ? list : value,
        );

        expect(
          QS.decode(repeated(100, (i) => 'a=S'), options)['a'],
          hasLength(100000),
        );
        expect(
          () => QS.decode(repeated(101, (i) => 'a=S'), options),
          throwsMergeLimit,
        );
      }
    });

    for (final (String name, Object Function(int) input, bool comma) in [
      ('as a repeated key', (int n) => repeated(n, (i) => 'a=S'), false),
      ('as a comma group', (int n) => repeated(n, (i) => 'p$i=S'), true),
      (
        'as keys sent twice',
        (int n) => repeated(n, (i) => 'p$i=S&p$i=x'),
        false
      ),
      (
        'as a key also sent with []',
        (int n) => '${repeated(n, (i) => 'a=S')}&a[]=x',
        false,
      ),
      (
        'under [] keys of a map',
        (int n) => <String, dynamic>{for (int i = 0; i < n; i++) 'k$i[]': list},
        false,
      ),
      (
        'turned into a map at keys of a map',
        (int n) => <String, dynamic>{
              'a': <String, dynamic>{for (int i = 0; i < n; i++) 'k$i': list},
              for (int i = 0; i < n; i++) 'a[k$i][z]': '1',
            },
        false,
      ),
    ]) {
      test('$name is allowed 50 times and refused 102 times', () {
        final DecodeOptions options = optionsReturning(list, comma: comma);

        expect(() => QS.decode(input(50), options), returnsNormally);
        expect(() => QS.decode(input(102), options), throwsMergeLimit);
      });
    }

    test('is never counted when each use has its own', () {
      final DecodeOptions options = DecodeOptions(
        decoder: (value, {charset, kind}) =>
            value == 'S' ? List<String>.of(list) : value,
      );

      expect(
        QS.decode(repeated(200, (i) => 'a=S'), options)['a'],
        hasLength(200000),
      );
    });
  });
}
