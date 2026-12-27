import 'dart:collection';
import 'dart:convert' show latin1, utf8;
import 'dart:typed_data' show Uint8List;

import 'package:qs_dart/qs_dart.dart';
import 'package:qs_dart/src/models/merge_budget.dart';
import 'package:qs_dart/src/models/sparse_list.dart';
import 'package:qs_dart/src/models/undefined.dart';
import 'package:qs_dart/src/utils.dart';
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
  final Duplicates duplicates = Duplicates.combine,
  final bool entities = false,
}) =>
    DecodeOptions(
      comma: comma,
      listLimit: listLimit,
      duplicates: duplicates,
      charset: entities ? latin1 : utf8,
      interpretNumericEntities: entities,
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

/// A list that nothing can be read from.
List<String> _unreadable() => <dynamic>[1].cast<String>();

/// A decode call whose number of counted entries is known.
typedef _Case = (String, Object Function(), DecodeOptions Function(), int);

/// A `Map` input whose first two keys refer to one map, so that counting is on
/// from the start. Each top-level key then counts 2 for its own merge.
Map<String, dynamic> _counting(final Map<String, dynamic> input) {
  final Map<String, dynamic> one = {};
  return {'y': one, 'z': one, ...input};
}

DecodeOptions _options({
  final int listLimit = 100,
  final bool comma = false,
  final bool parseLists = true,
}) =>
    DecodeOptions(listLimit: listLimit, comma: comma, parseLists: parseLists);

/// Decodes each key of [values], and `T`, to one value each.
DecodeOptions _decoding(
  final Map<String, Object> values, {
  final int listLimit = 100,
  final bool strictMerge = true,
}) {
  final Map<String, Object> cache = {
    'T': <String>['t'],
    ...values,
  };
  return DecodeOptions(
    allowDots: true,
    listLimit: listLimit,
    strictMerge: strictMerge,
    decoder: (value, {charset, kind}) => cache[value] ?? value,
  );
}

/// Has the decoder return the list `T` twice, so that counting is on before the
/// first merge. It counts 22.
const String _merges = 'p.t=T&[p][t]=z&q.t=T&[q][t]=z';

/// The same for keys sent both plain and with `[]`. It counts 4.
const String _pairs = 'p=T&p[]=1&q=T&q[]=1';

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

/// Decodes the keys `K` and `J` as `a[]` and `b[]`, and the value `S` as
/// [value], so that the value reaches a `[]` segment as it is.
DecodeOptions _underBrackets(final Object value, {final int listLimit = 100}) =>
    DecodeOptions(
      listLimit: listLimit,
      decoder: (item, {charset, kind}) =>
          const {'K': 'a[]', 'J': 'b[]'}[item] ?? (item == 'S' ? value : item),
    );

/// The cases of [value], which holds `Undefined` that decode leaves out,
/// as it is merged.
List<_Case> _mergedHoles(final String name, final Object Function() value) => [
      (
        'the Undefined of $name added to a value',
        () => _counting({
              'a': {'p': 'v'},
              'a[p]': value(),
            }),
        _options,
        10,
      ),
      (
        'the Undefined of $name added to a map',
        () => _counting({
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
        () => _counting({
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
        () => _counting({'a[]': value()}),
        () => _options(listLimit: 0),
        8,
      ),
      (
        'the Undefined of $name under each decoded [] key',
        () => 'K=S&J=S',
        () => _underBrackets(value()),
        13,
      ),
      (
        'the Undefined of $name that a [] segment takes past listLimit',
        () => 'K=S&J=S',
        () => _underBrackets(value(), listLimit: 0),
        13,
      ),
    ];

final List<_Case> _cases = [
  (
    'a list that is copied before a list is added',
    () => _counting({'a': 'x,y', 'a[]': 'z'}),
    () => _options(comma: true),
    6,
  ),
  (
    'a list merged into itself',
    () {
      final List<dynamic> list = ['x'];
      return _counting({
        'a': [list],
        'a[0]': list,
      });
    },
    _options,
    5,
  ),
  (
    'a list merged into a list',
    () => _counting({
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
    () => _counting({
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
    () => _counting({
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
    () => _counting({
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
    () => _counting({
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
    () => _counting({
          'a': ['x'],
          'a[]': ['y'],
          '[a]': ['z'],
        }),
    () => _options(parseLists: false),
    10,
  ),
  (
    'a list that is copied before a value is added',
    () => _counting({'a': 'x,y', '[a]': 'z'}),
    () => _options(comma: true),
    5,
  ),
  (
    'a set that a value is added to',
    () => _counting({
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
    () => _counting({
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
    () => _counting({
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
    () => _counting({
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
    () => _counting({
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
    () => _counting({
          'a': ['x'],
          'a[20]': 'y',
        }),
    _options,
    5,
  ),
  (
    'a list merged into a map',
    () => _counting({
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
    () => _counting({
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
    () => _counting({
          'a': {'z': '1'},
          'a[]': <dynamic>[],
        }),
    () => _options(listLimit: -1),
    4,
  ),
  (
    'a sparse list after a value',
    () => _counting({'a': 'x', 'a[3]': 'y'}),
    () => _options(listLimit: 4),
    4,
  ),
  (
    'a list after a value, turned into a map past listLimit',
    () => _counting({
          'a': 'x',
          'a[]': ['y', 'z'],
        }),
    () => _options(listLimit: 2),
    8,
  ),
  (
    'a map merged into a list',
    () => _counting({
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
    () => _counting({'a': 'x', 'a[]': 'p,q'}),
    () => _options(listLimit: 1, comma: true),
    5,
  ),
  (
    'a map searched for indices when an overflow map is merged into it',
    () => _counting({
          'a': {'z': '1'},
          'a[]': 'p,q',
        }),
    () => _options(listLimit: 1, comma: true),
    7,
  ),
  (
    'an identity map searched for index keys',
    () => _counting({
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
      return _counting({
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
      return _counting({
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
      return _counting({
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
      return _counting({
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
    () => _counting({'a[][3]': 'y'}),
    _options,
    3,
  ),
  (
    'a list copied by a [] key',
    () => _counting({
          'a[]': ['x', 'y'],
        }),
    _options,
    4,
  ),
  (
    'a list turned into a map by a [] key',
    () => _counting({
          'a[]': ['x', 'y'],
        }),
    () => _options(listLimit: 1),
    4,
  ),
  (
    'a decoder map that a list is merged into',
    () => '$_merges&a.p=M&[a][p][]=y',
    () => _decoding({
          'M': <String, dynamic>{'z': '1'},
        }),
    12,
  ),
  (
    'a decoder map that a map is merged into',
    () => '$_merges&a.p=M&[a][p][k]=y',
    () => _decoding({
          'M': <String, dynamic>{'z': '1'},
        }),
    12,
  ),
  (
    'a decoder overflow map that a value is added to',
    () => '$_merges&a.p=M&[a][p]=y',
    () => _decoding({
          'M': QS.decode(
            'a=1,2,3',
            const DecodeOptions(comma: true, listLimit: 1),
          )['a'] as Object,
        }),
    13,
  ),
  (
    'a decoder map marked as a conflict that a value is added to',
    () => '$_merges&a.p=M&[a][p]=y',
    () => _decoding({
          'M': QS.decode('a=x&a[y]=1&a[z]=2')['a'] as Object,
        }),
    13,
  ),
  (
    'a decoder map that a value is added to without strictMerge',
    () => '$_merges&a.p=M&[a][p]=y',
    () => _decoding(
          {
            'M': <String, dynamic>{'z': '1'},
          },
          strictMerge: false,
        ),
    11,
  ),
  (
    'a decoder list under a key that is also sent with []',
    () => '$_pairs&k=U&k[]=x',
    () => _decoding({
          'U': <String>['u'],
        }),
    3,
  ),
  (
    'a decoder list under a key sent with [] first',
    () => '$_pairs&k[]=x&k=U',
    () => _decoding({
          'U': <String>['u'],
        }),
    4,
  ),
  (
    'a list once, when folding it turns the result into a map',
    () => '$_pairs&k=U&k[]=x',
    () => _decoding(
          {
            'U': <String>['u'],
          },
          listLimit: 1,
        ),
    3,
  ),
  (
    'a list once, when a third value is folded onto the result',
    () => '$_pairs&k=U&k[]=x&k[]=y',
    () => _decoding(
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
    () => _underBrackets(
          Iterable<dynamic>.generate(3, (final int i) => _hole),
          listLimit: 0,
        ),
    7,
  ),
];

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
    expect(() => QS.decode(input(), built), _throwsMergeLimit);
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
      expectVisited(() => _rows(10), () => _options(), 31);
      expect(
        QS.decode(_rows(10), const DecodeOptions(listLimit: 100))['a'],
        [
          for (int i = 0; i < 10; i++) {'n': '$i', 'id': '1'},
        ],
      );
    });
  });

  group('decode merge limit starts counting', () {
    setUp(() {
      MergeBudget.factor = 0;
      MergeBudget.floor = 0;
    });

    test('at a map that two keys of the input refer to', () {
      final Map<String, dynamic> one = {'k': 'v'};

      expect(() => QS.decode({'a': one, 'b': one}), _throwsMergeLimit);
    });

    test('at a map that two maps of the input refer to', () {
      final Map<String, dynamic> one = {'k': 'v'};

      expect(
        () => QS.decode({
          'a': {'p': one},
          'b': {'q': one},
        }),
        _throwsMergeLimit,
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
        _throwsMergeLimit,
      );
    });

    test('at a decoder list that two values are added to', () {
      expect(() => QS.decode(_merges, _decoding({})), _throwsMergeLimit);
    });

    test('at a decoder list under two keys that are also sent with []', () {
      expect(() => QS.decode(_pairs, _decoding({})), _throwsMergeLimit);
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
        () => QS.decode('a[]=S&a[0]=x', _returning({'k': 'v'})),
        returnsNormally,
      );
      expect(
        () => QS.decode('a=S&a[]=x&b=1&b[]=2', _returning(<String>['u'])),
        returnsNormally,
      );
    });

    test('at a list that two keys of a decoded map refer to', () {
      final List<String> list = ['x'];
      final DecodeOptions options = _decoding({
        'M': {'p': list, 'q': list},
      });

      expect(() => QS.decode('a=M&a.p=y&a.q=y', options), _throwsMergeLimit);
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
        ('list', _unreadable()),
        ('set', <dynamic>{1}.cast<String>()),
        ('map', <String, dynamic>{'a': 1}.cast<String, String>()),
        ('view', UnmodifiableListView<String>(_unreadable())),
        ('inside a list', [_unreadable()]),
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
      expect(_limitFor({'a': _SelfMap('m')}), 2);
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
          _counting({'a[]': Iterable<int>.generate(200000)}),
        ),
        returnsNormally,
      );
    });

    test('lets a long comma string of the input through', () {
      expect(
        () => QS.decode(
          _counting({'a[]': 'x,' * 200000}),
          const DecodeOptions(comma: true),
        ),
        returnsNormally,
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

    test('grows with the entries of every container in the input', () {
      Map<String, dynamic> input(final Object other) => {
            ..._repeated({'k': 'v'}, 17),
            'z': other,
          };
      final List<String> entries = List<String>.filled(20000, '1');

      expect(() => QS.decode(input('')), _throwsMergeLimit);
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
        () => _returning(['x']),
        2,
      ),
      (
        'a list appended in place as its own entries',
        'a=S&a=S&a=S',
        () => _returning(['x']),
        3,
      ),
      (
        'a list added to a value',
        'b=S&a=y&a=S',
        () => _returning(['x']),
        1,
      ),
      (
        'a list that a value is added to',
        'b=S&a=S&a=y',
        () => _returning(['x']),
        1,
      ),
      (
        'a set of a repeated key',
        'a=S&a=S',
        () => _returning({'x'}),
        2,
      ),
      (
        'an overflow map of a repeated key',
        'a=S&a=S',
        () => _returning(overflow),
        6,
      ),
      (
        'a standard overflow map once, though further values append to it',
        'b=S&a=S&a=x&a=y',
        () => _returning(overflow),
        3,
      ),
      (
        'each scan of a pure-identity overflow map on repeated appends',
        'b=S&a=S&a=x&a=y',
        () => _returning(identityOverflow),
        7,
      ),
      (
        'each scan of a pure-identity overflow map folded with its [] spelling',
        'b=S&a=S&a[]=x&a[]=y',
        () => _returning(identityOverflow),
        7,
      ),
      (
        'a SplayTreeMap overflow map copied again when folded with []',
        'b=T&c=T&a=S&a=x&a[]=y',
        () => _decoding({'S': splayOverflow}),
        6,
      ),
      (
        'a list turned into a map as a comma group',
        'b=S&a=S',
        () => _returning(['x', 'y'], comma: true, listLimit: 1),
        2,
      ),
      (
        'a lazy list read as a comma group',
        'b=S&a=S',
        () => _returning(lazy(), comma: true),
        1,
      ),
      (
        'a lazy list read when its key comes again',
        'b=S&a=S&a=y',
        () => _returning(lazy()),
        1,
      ),
      (
        'a lazy list read when its key comes again with no value',
        'b=S&a=S&a',
        () => _returning(lazy()),
        1,
      ),
      (
        'a lazy list that is a further value of its key',
        'b=S&a=y&a=S',
        () => _returning(lazy()),
        1,
      ),
      (
        'a list folded with its [] spelling',
        'b=S&a=S&a[]=y',
        () => _returning(['x']),
        1,
      ),
      (
        'a lazy list folded with its [] spelling',
        'b=S&a=S&a[]=y',
        () => _returning(lazy()),
        1,
      ),
      (
        'a list whose items were turned into text',
        'b=S&a=S&a=y',
        () => _returning(['x'], entities: true),
        1,
      ),
      (
        'a list once a comma group has had it returned twice',
        'b=S,S&a=S&a=y',
        () => _returning(['x'], comma: true),
        1,
      ),
    ]) {
      test(name, () => expectVisited(() => query, options, visited));
    }

    test('a map that joins a list as one entry', () {
      expectVisited(
        () => 'a=S&a=S&a=S',
        () => _returning({'k': 'v', 'l': 'w'}),
        3,
      );
    });

    test('a combined list once, when a [] segment copies it', () {
      expectVisited(
        () => 'b=S&a[]y=S&a[]y=S',
        () => _returning(['x']),
        3,
      );
    });

    test('a list once, however many [] segments copy it', () {
      expectVisited(
        () => 'b=S&a[][]y=S',
        () => _returning(['x']),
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
          _returning(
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
          _returning(['x', 'y', 'z']),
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
      expect(limitOf('a=S&a=S&a=S&a=S&a=S&a=S&a=S', _returning(nested)), 13);
    });

    test('has a lazy list once it is read', () {
      final Iterable<String> lazy = ['x', 'y', 'z'].map((final e) => e);

      // The key, 3 in the list and 4 values.
      expect(limitOf('a=S&a=S&a=S&a=S', _returning(lazy)), 8);
    });

    test('has a key once however often it is overwritten', () {
      expect(
        limitOf(
          'de=S&de=S&de=S&de=S&de=S',
          _returning(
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
      final DecodeOptions options = _returning(List<String>.filled(5000, 'v'));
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
          _returning(List<String>.filled(5000, 'v'), comma: true)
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
          _returning(['x', 'v', 'u']).copyWith(charsetSentinel: true),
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
            _returning(['x', 'v', 'u'], comma: comma),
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
        _throwsMergeLimit,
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
      expect(() => QS.decode('${uses(25)}&b=B', options), _throwsMergeLimit);
    });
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
        QS.decode('a[]y=S', _decoding({'S': list}, listLimit: listLimit));

        // Copying the list reads it once on the VM, and not at all on the web.
        expect(list.reads, lessThan(2), reason: 'listLimit: $listLimit');
      }
    });

    test(
        'does not ask a set of the decoder under a decoded [] key for a length',
        () {
      final DecodeOptions options = _underBrackets(_NoLength());

      expect(QS.decode('K=S&J=S', options), {
        'a': ['q', 'r'],
        'b': ['q', 'r'],
      });
      expect(
        QS.decode('K=S&J=S', _underBrackets(_NoLength(), listLimit: 0)),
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
        identical(QS.decode('a=S', _returning(standalone))['a'], standalone),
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
        _throwsMergeLimit,
      );
    });

    test('does not ask a set of the decoder under a repeated key for a length',
        () {
      final DecodeOptions options =
          _decoding({'S': _NoLength()}, listLimit: 20);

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
          _decoding({'S': _NoLength()}, listLimit: 2).copyWith(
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
      final DecodeOptions commaOptions = _returning(set, comma: true);

      // Standalone Set within listLimit keeps its identity.
      expect(identical(QS.decode('a=S', commaOptions)['a'], set), isTrue);

      // Duplicate combine with comma enabled succeeds without calling length.
      expect(QS.decode('a=S&a=S', commaOptions), {
        'a': ['q', 'r', 'q', 'r'],
      });
      expect(
        QS.decode('a=S&a=S', _returning(set, comma: true, listLimit: 1)),
        {
          'a': {'0': 'q', '1': 'r', '2': 'q', '3': 'r'},
        },
      );

      // Promotion past listLimit (soft and strict) works without length.
      expect(
        QS.decode('a=S', _returning(set, comma: true, listLimit: 1)),
        {
          'a': {'0': 'q', '1': 'r'},
        },
      );
      expect(
        () => QS.decode(
          'a=S',
          _returning(set, comma: true, listLimit: 1).copyWith(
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
          _returning(_NoLength(const {}), comma: true, listLimit: -1).copyWith(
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
          _returning(big, comma: true, listLimit: 10000),
        ),
        _throwsMergeLimit,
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
          _returning(standalone, comma: true, listLimit: 10),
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
            _returning(set, comma: true, listLimit: 10).copyWith(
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
            _underBrackets(bracketSet, listLimit: 10).copyWith(comma: true),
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
            _returning(promoSet, comma: true, listLimit: 1),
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
            _returning(promoFoldSet, comma: true, listLimit: 1),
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
          _returning(multiKeySet, comma: true, listLimit: 10),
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
              _returning(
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
            _returning(big, comma: true, listLimit: 10000),
          ),
          _throwsMergeLimit,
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
                _returning(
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
                _returning(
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
                _returning(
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
              _returning(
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
            _returning(bigDup, listLimit: 200000, entities: true),
          ),
          _throwsMergeLimit,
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
            _returning(bigComma, comma: true, listLimit: 20, entities: true),
          ),
          _throwsMergeLimit,
          reason: '$mode big entities comma',
        );
        expect(bigComma.reads, 1, reason: '$mode big entities comma reads');
      }
    });

    test('counts a repeated set that does not say its length', () {
      final DecodeOptions options = _decoding(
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
        _throwsMergeLimit,
      );
    });

    test('does not count texts merged with an empty set without a length', () {
      final DecodeOptions options =
          _decoding({'S': _NoLength(const {})}, listLimit: 20);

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
        expect(() => QS.decode(input(15)), _throwsMergeLimit);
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
      expect(() => QS.decode(query(250), options(1)), _throwsMergeLimit);
      expect(() => QS.decode(query(350), options(10000)), _throwsMergeLimit);
    });

    test('counts every element read of a set, also those equal in its copy',
        () {
      final Set<dynamic> set = Set<dynamic>.identity()
        ..addAll(List<_Same>.generate(1000, (_) => _Same()));
      Map<String, dynamic> input(final int uses) => {
            for (int i = 0; i < uses; i++) ...{'p$i': set, '[p$i]': 'x'},
          };

      expect(() => QS.decode(input(50)), returnsNormally);
      expect(() => QS.decode(input(150)), _throwsMergeLimit);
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
          _throwsMergeLimit,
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
        final DecodeOptions options = _returning(list, comma: comma);

        expect(() => QS.decode(input(50), options), returnsNormally);
        expect(() => QS.decode(input(102), options), _throwsMergeLimit);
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
            () => QS.decode(query, _returning(map, listLimit: listLimit)),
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
        final DecodeOptions options = _returning(list, listLimit: 1 << 30);

        expect(
          () => QS.decode(pairs(50, (_) => '$key=S'), options),
          returnsNormally,
        );
        expect(
          () => QS.decode(pairs(101, (_) => '$key=S'), options),
          _throwsMergeLimit,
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
      final DecodeOptions options = _returning(list, comma: true);

      expect(
        () => QS.decode(pairs(95, (_) => 'a=S'), options),
        returnsNormally,
      );
      expect(
        () => QS.decode(pairs(102, (_) => 'a=S'), options),
        _throwsMergeLimit,
      );
    });

    test('101 long keys that hold = inside brackets', () {
      final String pad = 'k' * 200;

      expect(
        () => QS.decode(
          pairs(101, (i) => 'p$i[=$pad]=S&p$i[=$pad]=x'),
          _returning(list),
        ),
        returnsNormally,
      );
    });
  });

  group('decode merge limit', () {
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
      MergeBudget.floor = 4;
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

    test('applies to a decoder list under many keys sent plain and with []',
        () {
      final List<String> list = List<String>.filled(1000, 'v');
      final String query = [
        for (int i = 0; i < 200; i++) 'k$i=S&k$i[]=x',
      ].join('&');

      expect(() => QS.decode(query, _returning(list)), _throwsMergeLimit);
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
        () => QS.decode(dupQuery, _decoding({'O': pureIdentityOverflow})),
        _throwsMergeLimit,
      );
      expect(
        () => QS.decode(foldQuery, _decoding({'O': pureIdentityOverflow})),
        _throwsMergeLimit,
      );
      expect(
        () => QS.decode(dupQuery, _decoding({'O': broadIdentityOverflow})),
        _throwsMergeLimit,
      );

      // Standard LinkedHashMap overflow maps append in O(1) without scanning.
      final Map<String, dynamic> standardResult = QS.decode(
        dupQuery,
        _decoding({'O': standardOverflow}),
      );
      expect(standardResult['a'], hasLength(2101));
      expect(standardOverflow, hasLength(2001));

      // Copying a SplayTreeMap overflow map turns it into a standard map, so
      // repeated appends on one key stay linear, while repeated copies across
      // keys hit the merge limit.
      Utils.debugDecodeWork = 0;
      final Map<String, dynamic> splayResult = QS.decode(
        dupQuery,
        _decoding({'O': splayOverflow}),
      );
      expect(splayResult['a'], hasLength(2100));
      expect(splayOverflow, hasLength(2000));
      expect(Utils.debugDecodeWork, lessThan(10000));
      expect(
        () => QS.decode(multiKeyQuery, _decoding({'O': splayOverflow})),
        _throwsMergeLimit,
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
          _decoding({'O': over, 'Y': lazy}).copyWith(
            throwOnLimitExceeded: true,
          ),
        ),
        throwsListLimit,
      );
      expect(reads, 0);

      expect(
        () => QS.decode(
          'a[]=O&a=Y',
          _decoding({'O': over, 'Y': lazy}).copyWith(
            throwOnLimitExceeded: true,
          ),
        ),
        throwsListLimit,
      );
      expect(reads, 0);

      expect(
        () => QS.decode(
          'a=O&a=Y',
          _decoding({'O': over, 'Y': lazy}, listLimit: -1).copyWith(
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
