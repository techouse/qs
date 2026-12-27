import 'dart:collection';

import 'package:qs_dart/qs_dart.dart';
import 'package:qs_dart/src/models/merge_budget.dart';
import 'package:qs_dart/src/models/undefined.dart';
import 'package:qs_dart/src/utils.dart';
import 'package:test/test.dart';

import '../support/merge_limit_helpers.dart';

/// A decode call whose number of counted entries is known.
typedef _Case = (String, Object Function(), DecodeOptions Function(), int);

DecodeOptions _options({
  final int listLimit = 100,
  final bool comma = false,
  final bool parseLists = true,
}) =>
    DecodeOptions(listLimit: listLimit, comma: comma, parseLists: parseLists);

const Object _hole = Undefined();

/// Five `Undefined`, which decode leaves out, and one value.
Iterable<dynamic> _lazyHoles() => Iterable<dynamic>.generate(
      6,
      (final int i) => i < 5 ? _hole : 'x',
    );

/// The same in a list.
List<dynamic> _listOfHoles() => [..._lazyHoles()];

/// The same in a set, which tells one `Undefined` from another.
Set<dynamic> _setOfHoles() => Set<dynamic>.identity()
  ..addAll([
    // Not constant, so that each one is its own element.
    // ignore: prefer_const_constructors
    for (int i = 0; i < 5; i++) Undefined(),
    'x',
  ]);

/// The cases of [value], which holds `Undefined` that decode leaves out,
/// as it is merged.
List<_Case> _mergedHoles(final String name, final Object Function() value) => [
      (
        'the Undefined of $name added to a value',
        () => countingInput({
              'a': {'p': 'v'},
              'a[p]': value(),
            }),
        _options,
        10,
      ),
      (
        'the Undefined of $name added to a map',
        () => countingInput({
              'a': {
                'p': {'q': 'v'},
              },
              'a[p]': value(),
            }),
        _options,
        11,
      ),
      (
        'the Undefined of $name that a map is added to',
        () => countingInput({
              'a': {'p': value()},
              'a[p]': {'q': 'v'},
            }),
        _options,
        11,
      ),
    ];

/// The cases of [value], which holds `Undefined` that decode leaves out,
/// under a `[]` key.
List<_Case> _bracketHoles(final String name, final Object Function() value) => [
      (
        'the Undefined of $name under a [] key of a Map input',
        () => countingInput({'a[]': value()}),
        () => _options(listLimit: 0),
        8,
      ),
      (
        'the Undefined of $name under each decoded [] key',
        () => 'K=S&J=S',
        () => optionsUnderBrackets(value()),
        13,
      ),
      (
        'the Undefined of $name that a [] segment takes past listLimit',
        () => 'K=S&J=S',
        () => optionsUnderBrackets(value(), listLimit: 0),
        13,
      ),
    ];

final List<_Case> _cases = [
  (
    'a list that is copied before a list is added',
    () => countingInput({'a': 'x,y', 'a[]': 'z'}),
    () => _options(comma: true),
    6,
  ),
  (
    'a list merged into itself',
    () {
      final List<dynamic> list = ['x'];
      return countingInput({
        'a': [list],
        'a[0]': list,
      });
    },
    _options,
    5,
  ),
  (
    'a list merged into a list',
    () => countingInput({
          'a': {
            'p': ['x'],
          },
          'a[p]': ['y'],
        }),
    _options,
    5,
  ),
  (
    'a list turned into a map by a value past listLimit',
    () => countingInput({
          'a': {
            'p': ['x'],
          },
          'a[p]': 'y',
        }),
    () => _options(listLimit: 1),
    5,
  ),
  (
    'a list scanned before a value is added',
    () => countingInput({
          'a': {
            'p': [_hole, 'x'],
          },
          'a[p]': 'y',
        }),
    () => _options(listLimit: 2),
    6,
  ),
  (
    'a list searched for holes before a value, without parseLists',
    () => countingInput({
          'a': {
            'p': ['x'],
          },
          'a[p]': 'y',
        }),
    () => _options(parseLists: false),
    5,
  ),
  (
    'a list with holes turned into a map by a value, without parseLists',
    () => countingInput({
          'a': {
            'p': [_hole, 'x'],
          },
          'a[p]': 'y',
        }),
    () => _options(parseLists: false),
    6,
  ),
  (
    'a list once, when it is searched for holes and copied in one step',
    () => countingInput({
          'a': ['x'],
          'a[]': ['y'],
          '[a]': ['z'],
        }),
    () => _options(parseLists: false),
    10,
  ),
  (
    'a list that is copied before a value is added',
    () => countingInput({'a': 'x,y', '[a]': 'z'}),
    () => _options(comma: true),
    5,
  ),
  (
    'a set that a value is added to',
    () => countingInput({
          'a': {
            'p': <Object>{'x'},
          },
          'a[p]': 'y',
        }),
    _options,
    5,
  ),
  (
    'a set that a list is added to',
    () => countingInput({
          'a': {
            'p': <Object>{'x'},
          },
          'a[p]': ['y'],
        }),
    _options,
    6,
  ),
  (
    'a list turned into a map by a list past listLimit',
    () => countingInput({
          'a': {
            'p': ['x'],
          },
          'a[p]': ['y'],
        }),
    () => _options(listLimit: 1),
    6,
  ),
  (
    'a list searched for holes after a list, without parseLists',
    () => countingInput({
          'a': {
            'p': ['x'],
          },
          'a[p]': ['y'],
        }),
    () => _options(parseLists: false),
    6,
  ),
  (
    'a list with holes turned into a map after a list, without parseLists',
    () => countingInput({
          'a': {
            'p': [_hole, _hole, 'x'],
          },
          'a[p]': ['y'],
        }),
    () => _options(parseLists: false),
    7,
  ),
  (
    'a list made sparse',
    () => countingInput({
          'a': ['x'],
          'a[20]': 'y',
        }),
    _options,
    5,
  ),
  (
    'a list merged into a map',
    () => countingInput({
          'a': {
            'p': {'z': '1'},
          },
          'a[p]': ['y'],
        }),
    _options,
    5,
  ),
  (
    'a set merged into a map',
    () => countingInput({
          'a': {
            'p': {'z': '1'},
          },
          'a[p]': <Object>{'y'},
        }),
    _options,
    6,
  ),
  (
    'a map that an empty overflow map is merged into',
    () => countingInput({
          'a': {'z': '1'},
          'a[]': <dynamic>[],
        }),
    () => _options(listLimit: -1),
    4,
  ),
  (
    'a sparse list after a value',
    () => countingInput({'a': 'x', 'a[3]': 'y'}),
    () => _options(listLimit: 4),
    4,
  ),
  (
    'a list after a value, turned into a map past listLimit',
    () => countingInput({
          'a': 'x',
          'a[]': ['y', 'z'],
        }),
    () => _options(listLimit: 2),
    8,
  ),
  (
    'a map merged into a list',
    () => countingInput({
          'a': {
            'p': ['x'],
          },
          'a[p]': {'k': 'y'},
        }),
    _options,
    6,
  ),
  (
    'an overflow map after a value',
    () => countingInput({'a': 'x', 'a[]': 'p,q'}),
    () => _options(listLimit: 1, comma: true),
    5,
  ),
  (
    'a map searched for indices when an overflow map is merged into it',
    () => countingInput({
          'a': {'z': '1'},
          'a[]': 'p,q',
        }),
    () => _options(listLimit: 1, comma: true),
    7,
  ),
  (
    'an identity map searched for index keys',
    () => countingInput({
          'a': Map<String, dynamic>.identity()..['k'] = 'v',
          'a[1]': 'y',
        }),
    _options,
    5,
  ),
  (
    'a map copied because the map merged into it was replaced',
    () {
      final Map<String, dynamic> inner = {
        'k': Map<String, dynamic>.identity()..['q'] = '1',
      };
      return countingInput({
        'a': {'k': inner},
        '[a]': inner,
      });
    },
    _options,
    7,
  ),
  (
    'the keys of a map replaced under a pending key',
    () {
      final Map<String, dynamic> self = {};
      self['k'] = self;
      return countingInput({
        'a': self,
        '[a]': {'k': Map<String, dynamic>.identity()..['q'] = '1'},
      });
    },
    _options,
    7,
  ),
  (
    'the keys of a map replaced with index keys to come',
    () {
      final Map<String, dynamic> self = {};
      self['k'] = self;
      return countingInput({
        'a': self,
        '[a]': {
          'k': Map<String, dynamic>.identity()..['q'] = '1',
          '1': 'x',
        },
      });
    },
    _options,
    8,
  ),
  (
    'the keys of a map replaced under a pending object key',
    () {
      final Map<dynamic, dynamic> self = {};
      self[1] = self;
      return countingInput({
        'a': self,
        '[a]': <dynamic, dynamic>{
          1: Map<dynamic, dynamic>.identity()..[2] = 'x',
        },
      });
    },
    _options,
    7,
  ),
  (
    'a sparse list under a [] key',
    () => countingInput({'a[][3]': 'y'}),
    _options,
    3,
  ),
  (
    'a list copied by a [] key',
    () => countingInput({
          'a[]': ['x', 'y'],
        }),
    _options,
    4,
  ),
  (
    'a list turned into a map by a [] key',
    () => countingInput({
          'a[]': ['x', 'y'],
        }),
    () => _options(listLimit: 1),
    4,
  ),
  (
    'a decoder map that a list is merged into',
    () => '$mergesQuery&a.p=M&[a][p][]=y',
    () => optionsDecoding({
          'M': <String, dynamic>{'z': '1'},
        }),
    12,
  ),
  (
    'a decoder map that a map is merged into',
    () => '$mergesQuery&a.p=M&[a][p][k]=y',
    () => optionsDecoding({
          'M': <String, dynamic>{'z': '1'},
        }),
    12,
  ),
  (
    'a decoder overflow map that a value is added to',
    () => '$mergesQuery&a.p=M&[a][p]=y',
    () => optionsDecoding({
          'M': QS.decode(
            'a=1,2,3',
            const DecodeOptions(comma: true, listLimit: 1),
          )['a'] as Object,
        }),
    13,
  ),
  (
    'a decoder map marked as a conflict that a value is added to',
    () => '$mergesQuery&a.p=M&[a][p]=y',
    () => optionsDecoding({
          'M': QS.decode('a=x&a[y]=1&a[z]=2')['a'] as Object,
        }),
    13,
  ),
  (
    'a decoder map that a value is added to without strictMerge',
    () => '$mergesQuery&a.p=M&[a][p]=y',
    () => optionsDecoding(
          {
            'M': <String, dynamic>{'z': '1'},
          },
          strictMerge: false,
        ),
    11,
  ),
  (
    'a decoder list under a key that is also sent with []',
    () => '$pairsQuery&k=U&k[]=x',
    () => optionsDecoding({
          'U': <String>['u'],
        }),
    3,
  ),
  (
    'a decoder list under a key sent with [] first',
    () => '$pairsQuery&k[]=x&k=U',
    () => optionsDecoding({
          'U': <String>['u'],
        }),
    4,
  ),
  (
    'a list once, when folding it turns the result into a map',
    () => '$pairsQuery&k=U&k[]=x',
    () => optionsDecoding(
          {
            'U': <String>['u'],
          },
          listLimit: 1,
        ),
    3,
  ),
  (
    'a list once, when a third value is folded onto the result',
    () => '$pairsQuery&k=U&k[]=x&k[]=y',
    () => optionsDecoding(
          {
            'U': <String>['u'],
          },
          listLimit: 2,
        ),
    3,
  ),
  ..._mergedHoles('a lazy value', _lazyHoles),
  ..._mergedHoles('a set', _setOfHoles),
  ..._bracketHoles('a lazy value', _lazyHoles),
  ..._bracketHoles('a list', _listOfHoles),
  ..._bracketHoles('a set', _setOfHoles),
  (
    'a lazy value that yields only Undefined under a [] segment',
    () => 'K=S&J=S',
    () => optionsUnderBrackets(
          Iterable<dynamic>.generate(3, (final int i) => _hole),
          listLimit: 0,
        ),
    7,
  ),
];

void main() {
  final int floor = MergeBudget.floor;
  final int factor = MergeBudget.factor;

  tearDown(() {
    MergeBudget.floor = floor;
    MergeBudget.factor = factor;
  });

  /// Expects decoding [input] to count exactly [visited] entries.
  void expectVisited(
    final Object Function() input,
    final DecodeOptions Function() options,
    final int visited,
  ) {
    // Built first, so that a decode call within them is not counted.
    final DecodeOptions built = options();
    MergeBudget.factor = 0;
    MergeBudget.floor = visited;
    expect(() => QS.decode(input(), built), returnsNormally);
    MergeBudget.floor = visited - 1;
    expect(() => QS.decode(input(), built), throwsMergeLimit);
    MergeBudget.floor = floor;
    MergeBudget.factor = factor;
  }

  group('decode merge limit counts', () {
    for (final (
          String name,
          Object Function() input,
          DecodeOptions Function() options,
          int visited,
        ) in _cases) {
      test(name, () => expectVisited(input, options, visited));
    }

    test('each merge as the entries it reads', () {
      // The second step on the repeated map starts the count. The list of `a[]`
      // is then merged (10), and the map is read and merged nine more times
      // (1 for the source and, once, for the wrapper).
      expectVisited(() => rowMerges(10), () => _options(), 31);
      expect(
        QS.decode(rowMerges(10), const DecodeOptions(listLimit: 100))['a'],
        [
          for (int i = 0; i < 10; i++) {'n': '$i', 'id': '1'},
        ],
      );
    });
  });

  group('decode merge limit counts, while a query is read,', () {
    Iterable<String> lazy() => ['x'].map((final String e) => e);
    final Object overflow = QS.decode(
      'a=1,2,3',
      const DecodeOptions(comma: true, listLimit: 1),
    )['a'] as Object;
    final Object identityOverflow = QS.decode(
      {
        'o': LinkedHashMap<String, dynamic>.identity()
          ..['0'] = '1'
          ..['1'] = '2',
        'o[2]': '3',
      },
      const DecodeOptions(listLimit: 1),
    )['o'] as Object;
    final Object splayOverflow = Utils.markOverflow(
      SplayTreeMap<String, dynamic>()
        ..['0'] = '1'
        ..['1'] = '2'
        ..['2'] = '3',
      2,
    );

    for (final (
          String name,
          String query,
          DecodeOptions Function() options,
          int visited,
        ) in <(String, String, DecodeOptions Function(), int)>[
      (
        'each list of a repeated key',
        'a=S&a=S',
        () => optionsReturning(['x']),
        2,
      ),
      (
        'a list appended in place as its own entries',
        'a=S&a=S&a=S',
        () => optionsReturning(['x']),
        3,
      ),
      (
        'a list added to a value',
        'b=S&a=y&a=S',
        () => optionsReturning(['x']),
        1,
      ),
      (
        'a list that a value is added to',
        'b=S&a=S&a=y',
        () => optionsReturning(['x']),
        1,
      ),
      (
        'a set of a repeated key',
        'a=S&a=S',
        () => optionsReturning({'x'}),
        2,
      ),
      (
        'an overflow map of a repeated key',
        'a=S&a=S',
        () => optionsReturning(overflow),
        6,
      ),
      (
        'a standard overflow map once, though further values append to it',
        'b=S&a=S&a=x&a=y',
        () => optionsReturning(overflow),
        3,
      ),
      (
        'each scan of a pure-identity overflow map on repeated appends',
        'b=S&a=S&a=x&a=y',
        () => optionsReturning(identityOverflow),
        7,
      ),
      (
        'each scan of a pure-identity overflow map folded with its [] spelling',
        'b=S&a=S&a[]=x&a[]=y',
        () => optionsReturning(identityOverflow),
        7,
      ),
      (
        'a SplayTreeMap overflow map copied again when folded with []',
        'b=T&c=T&a=S&a=x&a[]=y',
        () => optionsDecoding({'S': splayOverflow}),
        6,
      ),
      (
        'a list turned into a map as a comma group',
        'b=S&a=S',
        () => optionsReturning(['x', 'y'], comma: true, listLimit: 1),
        2,
      ),
      (
        'a lazy list read as a comma group',
        'b=S&a=S',
        () => optionsReturning(lazy(), comma: true),
        1,
      ),
      (
        'a lazy list read when its key comes again',
        'b=S&a=S&a=y',
        () => optionsReturning(lazy()),
        1,
      ),
      (
        'a lazy list read when its key comes again with no value',
        'b=S&a=S&a',
        () => optionsReturning(lazy()),
        1,
      ),
      (
        'a lazy list that is a further value of its key',
        'b=S&a=y&a=S',
        () => optionsReturning(lazy()),
        1,
      ),
      (
        'a list folded with its [] spelling',
        'b=S&a=S&a[]=y',
        () => optionsReturning(['x']),
        1,
      ),
      (
        'a lazy list folded with its [] spelling',
        'b=S&a=S&a[]=y',
        () => optionsReturning(lazy()),
        1,
      ),
      (
        'a list whose items were turned into text',
        'b=S&a=S&a=y',
        () => optionsReturning(['x'], entities: true),
        1,
      ),
      (
        'a list once a comma group has had it returned twice',
        'b=S,S&a=S&a=y',
        () => optionsReturning(['x'], comma: true),
        1,
      ),
    ]) {
      test(name, () => expectVisited(() => query, options, visited));
    }

    test('a map that joins a list as one entry', () {
      expectVisited(
        () => 'a=S&a=S&a=S',
        () => optionsReturning({'k': 'v', 'l': 'w'}),
        3,
      );
    });

    test('a combined list once, when a [] segment copies it', () {
      expectVisited(
        () => 'b=S&a[]y=S&a[]y=S',
        () => optionsReturning(['x']),
        3,
      );
    });

    test('a list once, however many [] segments copy it', () {
      expectVisited(
        () => 'b=S&a[][]y=S',
        () => optionsReturning(['x']),
        2,
      );
    });

    /// Decodes `S` to a list, lazy if [lazy], and renames the key `K` to `a[]`.
    DecodeOptions copying({final bool lazy = false, final bool comma = false}) {
      final Object list = lazy ? ['x'].map((final e) => e) : <String>['x'];
      return DecodeOptions(
        comma: comma,
        decoder: (value, {charset, kind}) => switch (value) {
          'K' => 'a[]',
          'S' => list,
          _ => value,
        },
      );
    }

    for (final (String name, String query, bool lazy, bool comma) in [
      ('a value and then a list', 'b=S&a[]y=y&a[]y=S', false, false),
      ('a list and then a value', 'b=S&a[]y=S&a[]y=y', false, false),
      ('a lazy list and then a value', 'b=S&a[]y=S&a[]y=y', true, false),
      ('a lazy list read as a comma group', 'b=S&a[]y=S', true, true),
      ('a list that a [] spelling folds', 'b=S&K=S&a=y', false, false),
    ]) {
      test('once for a [] segment, after $name', () {
        expectVisited(
          () => query,
          () => copying(lazy: lazy, comma: comma),
          2,
        );
      });
    }

    test('a dropped list against listLimit all the same', () {
      expect(
        () => QS.decode(
          'a=y&a=S',
          DecodeOptions(
            comma: true,
            listLimit: 1,
            duplicates: Duplicates.first,
            throwOnLimitExceeded: true,
            decoder: (value, {charset, kind}) =>
                value == 'S' ? ['x', 'y'] : value,
          ),
        ),
        throwsRangeError,
      );
    });

    test('nothing for a comma group that is dropped', () {
      MergeBudget.floor = 0;
      MergeBudget.factor = 0;

      expect(
        QS.decode(
          'b=y&a=S&a=S&a=S',
          optionsReturning(
            ['x', 'y'],
            comma: true,
            listLimit: 1,
            duplicates: Duplicates.first,
          ),
        )['a'],
        {'0': 'x', '1': 'y'},
      );
    });
  });
}
