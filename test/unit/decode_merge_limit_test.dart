import 'dart:collection';
import 'dart:convert' show latin1, utf8;
import 'dart:typed_data' show Uint8List;

import 'package:qs_dart/qs_dart.dart';
import 'package:qs_dart/src/models/merge_budget.dart';
import 'package:qs_dart/src/models/undefined.dart';
import 'package:test/test.dart';

final Matcher _throwsMergeLimit = throwsA(
  isA<RangeError>().having(
    (final RangeError error) => error.message,
    'message',
    startsWith('Merge limit exceeded.'),
  ),
);

/// Decodes each key of [values] to its value, as a decoder with a cache would.
/// `T` is one list and `M` one map of [entries] entries.
DecodeOptions _decoding(
  final Map<String, Object> values, {
  final int listLimit = 20,
  final bool comma = false,
  final bool entities = false,
  final num parameterLimit = 1000000,
}) {
  final Map<String, Object> cache = {
    'T': <String>['t'],
    ...values,
  };
  return DecodeOptions(
    listLimit: listLimit,
    comma: comma,
    charset: entities ? latin1 : utf8,
    interpretNumericEntities: entities,
    parameterLimit: parameterLimit,
    decoder: (value, {charset, kind}) => cache[value] ?? value,
  );
}

List<String> _list(final int length) =>
    List<String>.generate(length, (final int i) => 'v$i');

Map<String, dynamic> _map(final int length) =>
    <String, dynamic>{for (int i = 0; i < length; i++) 'k$i': 'v'};

String _times(final String pair, final int count) =>
    List<String>.filled(count, pair).join('&');

String _keys(final String Function(int) pair, final int count) =>
    List<String>.generate(count, pair).join('&');

/// A `Map` input whose first two keys refer to one map, so that counting is on
/// from the start.
Map<String, dynamic> _counting(final Map<String, dynamic> input) {
  final Map<String, dynamic> one = {};
  return {'y': one, 'z': one, ...input};
}

/// Nested containers, each level holding the one below twice.
Object _nested(final int depth, {required final bool sets}) {
  dynamic value = sets ? <dynamic>{'x'} : <dynamic>['x'];
  for (int i = 0; i < depth; i++) {
    value = sets
        ? <dynamic>{
            <dynamic>[value],
            <dynamic>[value],
          }
        : <dynamic>[value, value];
  }
  return value as Object;
}

const Object _hole = Undefined();

/// An iterable of the caller that does not support `map`.
class _IteratorOnly extends IterableBase<dynamic> {
  @override
  Iterator<dynamic> get iterator => ['q'].iterator;

  @override
  Iterable<T> map<T>(final T Function(dynamic) toElement) =>
      throw UnsupportedError('map');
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

/// Five `Undefined`, which decode leaves out, and one value.
Iterable<dynamic> _lazyHoles() => Iterable<dynamic>.generate(
      6,
      (final int i) => i < 5 ? _hole : 'x',
    );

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

/// A decode call whose number of counted entries is known.
typedef _Case = (String, Object Function(), DecodeOptions Function(), int);

DecodeOptions _options({
  final int listLimit = 100,
  final bool comma = false,
  final bool parseLists = true,
  final bool strictMerge = true,
}) =>
    DecodeOptions(
      listLimit: listLimit,
      comma: comma,
      parseLists: parseLists,
      strictMerge: strictMerge,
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
        6,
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
        6,
      ),
      (
        'the Undefined of $name that a map is added to',
        () => _counting({
              'a': {'p': value()},
              'a[p]': {'q': 'v'},
            }),
        _options,
        7,
      ),
    ];

final List<_Case> _cases = [
  (
    'a list added to a list in place',
    () => _counting({
          'a': {
            'p': ['x'],
          },
          'a[p]': ['y', 'w'],
        }),
    _options,
    2,
  ),
  (
    'a list reused in place and then scanned for listLimit',
    () => _counting({
          'a': {
            'p': ['x', 'v'],
          },
          'a[p]': ['y'],
        }),
    () => _options(listLimit: 2),
    4,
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
    2,
  ),
  (
    'a list scanned for holes with list parsing off',
    () => _counting({
          'a': {
            'p': ['x', 'v'],
          },
          'a[p]': 'y',
        }),
    () => _options(parseLists: false),
    2,
  ),
  (
    'nothing for one value appended in place',
    () => _counting({
          'a': {
            'p': ['x', 'v'],
          },
          'a[p]': 'y',
        }),
    _options,
    0,
  ),
  (
    'a set copied to add a value',
    () => _counting({
          'a': {
            'p': <dynamic>{'x', 'v'},
          },
          'a[p]': 'y',
        }),
    _options,
    2,
  ),
  (
    'a list added to a map',
    () => _counting({
          'a': {
            'p': {'q': 'x'},
          },
          'a[p]': ['y', 'w'],
        }),
    _options,
    2,
  ),
  (
    'a set added to a map',
    () => _counting({
          'a': {
            'p': {'q': 'x'},
          },
          'a[p]': <dynamic>{'y', 'w'},
        }),
    _options,
    2,
  ),
  (
    'a map copied to add a value with strictMerge off',
    () => _counting({
          'a': {
            'p': [
              {'q': 'x'},
            ],
          },
          'a[p][0]': 'y',
        }),
    () => _options(strictMerge: false),
    1,
  ),
  (
    'a list added to a value',
    () => _counting({
          'a': {'p': 'x'},
          'a[p]': ['y', 'w'],
        }),
    _options,
    2,
  ),
  (
    'a map added to a list',
    () => _counting({
          'a': {
            'p': ['x', 'v', 'u'],
          },
          'a[p]': {'b': '1'},
        }),
    _options,
    4,
  ),
  (
    'an overflow map added to a value',
    () => _counting({
          'a': {'p': 'x'},
          'a[p]': QS.decode('o[25]=x')['o'],
        }),
    _options,
    1,
  ),
  (
    'a map added to a map, and not the map reused in place',
    () => _counting({
          'a': {
            'p': {'q': '1', 'r': '2'},
          },
          'a[p]': {'b': '1'},
        }),
    _options,
    1,
  ),
  (
    'the keys of an identity map that are scanned',
    () => _counting({
          'a': {
            'p': {'q': '1', 'r': '2'},
          },
          'a[p]': LinkedHashMap<String, dynamic>.identity()..['9'] = 'n',
        }),
    _options,
    3,
  ),
  (
    'a set from the second time it is read',
    () {
      final Set<dynamic> set = {'x'};
      return {
        'a': {'p': set, 'q': set},
        'a[p]': 'y',
        'a[q]': 'y',
      };
    },
    _options,
    1,
  ),
  (
    'a set added to a second map',
    () {
      final Set<dynamic> set = {'x'};
      return {
        'a': {
          'p': {'k': '1'},
          'q': {'k': '1'},
        },
        'a[p]': set,
        'a[q]': set,
      };
    },
    _options,
    1,
  ),
  (
    'a list under each [] key',
    () {
      final List<String> list = ['x', 'v'];
      return {'a[]': list, 'b[]': list};
    },
    _options,
    4,
  ),
  (
    'a list once, however many [] segments copy it',
    () {
      final List<String> list = ['x', 'v'];
      return {'a[][]': list, 'b[]': list};
    },
    _options,
    4,
  ),
  (
    'a set under a second [] key',
    () {
      final Set<dynamic> set = {'x', 'v'};
      return {'a[]': set, 'b[]': set};
    },
    _options,
    2,
  ),
  (
    'the lists of a repeated key that are combined',
    () => 'a=S&a=S',
    () => _decoding({
          'S': ['x', 'v'],
        }),
    4,
  ),
  (
    'only the new value once a combined list grows in place',
    () => 'a=T&a=T&a=1&a=T&a=2',
    () => _decoding({}),
    3,
  ),
  (
    'a map as one entry of a combined list',
    () => 'a=S&a=S&a=S',
    () => _decoding({
          'S': {'m': '1'},
        }),
    2,
  ),
  (
    'a lazy iterable added to a combined list',
    () => 'a=S&a=1&a=S',
    () => _decoding({
          'S': Iterable<String>.generate(3, (final int i) => '$i'),
        }),
    3,
  ),
  (
    'a comma group turned into an overflow map',
    () => 'a=S&b=S',
    () => _decoding(
          {
            'S': ['x', 'v', 'u'],
          },
          listLimit: 2,
          comma: true,
        ),
    3,
  ),
  (
    'a decoder list under each [] segment',
    () => 'a[]y=S&b[]y=S',
    () => _decoding({
          'S': ['x', 'v'],
        }),
    4,
  ),
  (
    'not again the combined list that a [] segment copies',
    () => 'a[]y=S&a[]y=S',
    () => _decoding({
          'S': ['x', 'v'],
        }),
    4,
  ),
  (
    'a lazy iterable under each [] segment',
    () => 'a[]y=S&b[]y=S',
    () => _decoding({
          'S': Iterable<String>.generate(3, (final int i) => '$i'),
        }),
    6,
  ),
  (
    'copies of a list turned into text for numeric entities',
    () => 'a=S&a=S',
    () => _decoding(
          {
            'S': ['x', 'v'],
          },
          entities: true,
        ),
    2,
  ),
  (
    'what is added to an overflow map of the decoder',
    () => 'a=S&a=T&a=T',
    () => _decoding({'S': QS.decode('o[25]=x')['o'] as Object}),
    1,
  ),
  (
    'not the holes of a sparse list that decode made',
    () => 'b=S&a=S&a[5]=x&a[6]=y',
    () => _decoding(
          {
            'S': ['s'],
          },
          listLimit: 100,
        ),
    2,
  ),
  (
    'both sides of a combined list when a later step copies it',
    () => 'b=S&a=S&a=1&a=S&a[k]=y',
    () => _decoding({
          'S': ['x', 'v'],
        }),
    8,
  ),
  (
    'a lazy value when later steps copy what it was merged into',
    () => 'b=S&c=S&a=Z&a[k]=y&a[j]=z',
    () => _decoding({
          'S': {'m': '1'},
          'Z': Iterable<String>.generate(3, (final int i) => '$i'),
        }),
    6,
  ),
  (
    'a comma group past the limit when a later step copies it',
    () => 'b=S&a=S&a[k]=y',
    () => _decoding(
          {
            'S': ['x', 'v', 'u'],
          },
          listLimit: 2,
          comma: true,
        ),
    6,
  ),
  (
    'the list of a [] segment when a later step copies it',
    () => 'b=S&a[]y=S&a[k]=z',
    () => _decoding({
          'S': ['x', 'v'],
        }),
    4,
  ),
  (
    'a repeat below the top level of a Map input',
    () {
      final Map<String, dynamic> one = {};
      return <String, dynamic>{
        'b': {'k': one},
        'c': {'k': one},
        'a': {
          'p': ['x'],
        },
        'a[p]': ['y', 'w'],
      };
    },
    _options,
    2,
  ),
  (
    'numeric keys added to an identity map',
    () {
      final Map<String, dynamic> map = LinkedHashMap<String, dynamic>.identity()
        ..['9'] = 'n';
      return _counting({
        'a': {'p': map},
        'a[p][1]': 'x',
        'a[p][2]': 'x',
      });
    },
    _options,
    5,
  ),
  (
    'a list added to a set',
    () => _counting({
          'a': {
            'p': <dynamic>{'x', 'v'},
          },
          'a[p]': ['y'],
        }),
    _options,
    3,
  ),
  (
    'a set added to a list',
    () => _counting({
          'a': {
            'p': ['x'],
          },
          'a[p]': <dynamic>{'y', 'w'},
        }),
    _options,
    2,
  ),
  (
    'a value joined by a set',
    () => _counting({
          'a': {'p': 'x'},
          'a[p]': <dynamic>{'y', 'w'},
        }),
    _options,
    2,
  ),
  (
    'a map added to a set',
    () => _counting({
          'a': {
            'p': <dynamic>{'x', 'v', 'u'},
          },
          'a[p]': {'b': '1'},
        }),
    _options,
    4,
  ),
  (
    'a list added to a map of the decoder',
    () => 'b=S&a=S&a[]=x',
    () => _decoding({
          'S': {'m': '1', 'n': '2'},
        }),
    2,
  ),
  (
    'a value added to a map of the decoder with strictMerge off',
    () => 'b=H&a=H&a[p]=y',
    () => _decoding({
          'H': {
            'p': {'m': '1', 'n': '2'},
          },
        }).copyWith(strictMerge: false),
    3,
  ),
  (
    'containers among the items of a comma value',
    () => 'a=S,S&b[]y=S',
    () => _decoding(
          {
            'S': ['x', 'v'],
          },
          comma: true,
        ),
    2,
  ),
  (
    'not the strings of a comma value',
    () => 'b=S&c=S&a=x,y&a[]=z&a[]=w',
    () => _decoding(
          {
            'S': {'m': '1'},
          },
          comma: true,
        ),
    0,
  ),
  (
    'not the strings of a comma group past the limit',
    () => 'b=S&c=S&a=x,y,z&a[k]=w',
    () => _decoding(
          {
            'S': {'m': '1'},
          },
          listLimit: 2,
          comma: true,
        ),
    0,
  ),
  (
    'not the split strings of a Map input',
    () => _counting({'a[p]': 'y,w', 'a[p][]': 'u,v'}),
    () => _options(comma: true),
    0,
  ),
  (
    'not the strings of lists in lists',
    () => 'b=S&c=S&a[0][]=x&a[0][0]=y&a[0][1]=z',
    () => _decoding({
          'S': {'m': '1'},
        }),
    0,
  ),
  (
    'not the strings of a list below a map that holds entries of the input',
    () => 'b=S&c=S&a[k][]=v&a=S&a[k][0]=w&a[k][1]=u',
    () => _decoding({
          'S': {'m': '1'},
        }),
    3,
  ),
  (
    'a list of the decoder behind a []= key',
    () => 'b=S&a=S&a[]=S&a[0][]=x&a[0][]=y',
    () => _decoding({
          'S': [
            ['q'],
          ],
        }),
    6,
  ),
  (
    'the lists that a merge below a counted one reads',
    () {
      final List<dynamic> list = ['x'];
      return _counting({
        'a': {
          'k': [list],
        },
        'a[k]': [list],
      });
    },
    _options,
    2,
  ),
  (
    'all of a Map input container that holds an entry of the input',
    () => _counting({
          'a': ['x'],
          for (int i = 0; i < 10; i++) 'a[k$i]': 'v',
        }),
    _options,
    55,
  ),
  ..._mergedHoles('a lazy value', _lazyHoles),
  ..._mergedHoles('a set', _setOfHoles),
  (
    'the Undefined of a lazy value under a [] key of a Map input',
    () => _counting({'a[]': _lazyHoles()}),
    () => _options(listLimit: 0),
    6,
  ),
  (
    'the Undefined of a lazy value under each decoded [] key',
    () => 'K=S&J=S',
    () => _underBrackets(_lazyHoles()),
    12,
  ),
  (
    'the Undefined of a lazy value that a [] segment takes past listLimit',
    () => 'K=S&J=S',
    () => _underBrackets(_lazyHoles(), listLimit: 0),
    12,
  ),
  (
    'a lazy value that yields only Undefined under a [] segment',
    () => 'K=S&J=S',
    () => _underBrackets(
          Iterable<dynamic>.generate(3, (final int i) => _hole),
          listLimit: 0,
        ),
    6,
  ),
];

void main() {
  int floor = 0;
  int factor = 0;

  setUp(() {
    floor = MergeBudget.floor;
    factor = MergeBudget.factor;
  });

  tearDown(() {
    MergeBudget.floor = floor;
    MergeBudget.factor = factor;
  });

  group('decode merge limit', () {
    for (final int listLimit in [20, 10000000]) {
      test('refuses one decoder list repeated under a key ($listLimit)', () {
        final DecodeOptions options =
            _decoding({'L': _list(5000)}, listLimit: listLimit);

        expect(
          () => QS.decode(_times('a=L', 1000), options),
          _throwsMergeLimit,
        );
        expect(
          () => QS.decode(
            '${_times('a=L', 500)}&${_times('a[]=L', 500)}',
            options,
          ),
          _throwsMergeLimit,
        );
      });

      test('refuses one list of the input under many [] keys ($listLimit)', () {
        final List<String> list = _list(2000);

        expect(
          () => QS.decode(
            <String, dynamic>{for (int i = 0; i < 2000; i++) 'k$i[]': list},
            DecodeOptions(listLimit: listLimit),
          ),
          _throwsMergeLimit,
        );
      });
    }

    test('refuses one decoder list under many keys', () {
      expect(
        () => QS.decode(
          _keys((final int i) => 'p$i=L&p$i=x', 500),
          _decoding({'L': _list(5000)}),
        ),
        _throwsMergeLimit,
      );
      expect(
        () => QS.decode(
          _keys((final int i) => 'p$i=L', 1000),
          _decoding({'L': _list(5000)}, comma: true),
        ),
        _throwsMergeLimit,
      );
    });

    test('refuses one list of the input merged under many keys', () {
      final List<String> list = _list(2000);

      for (final String suffix in ['[]', '[b]']) {
        expect(
          () => QS.decode(<String, dynamic>{
            for (int i = 0; i < 2000; i++) 'k$i': list,
            for (int i = 0; i < 2000; i++) 'k$i$suffix': 'x',
          }),
          _throwsMergeLimit,
          reason: suffix,
        );
      }
    });

    test('refuses one list with holes under many keys', () {
      final List<dynamic> list = [
        ..._list(10),
        ...List<Object>.filled(99990, _hole),
      ];

      expect(
        () => QS.decode(
          <String, dynamic>{
            for (int i = 0; i < 5000; i++) 'k$i': list,
            for (int i = 0; i < 5000; i++) 'k$i[]': 'x',
          },
          const DecodeOptions(listLimit: 20000),
        ),
        _throwsMergeLimit,
      );
    });

    for (final bool sets in [false, true]) {
      test('refuses nested ${sets ? 'sets' : 'lists'} that repeat', () {
        final Object value = _nested(20, sets: sets);

        expect(
          () => QS.decode(<String, dynamic>{'a': value, 'a[]': value}),
          _throwsMergeLimit,
        );
      });
    }

    test('refuses one list that two decoder lists hold many times', () {
      final List<String> inner = _list(1000);
      final DecodeOptions options = _decoding({
        'S': List<Object>.filled(200, inner),
        'U': List<Object>.filled(200, inner),
      });

      expect(() => QS.decode('a=S&[b]=U', options), returnsNormally);
      expect(() => QS.decode('a=S&[a]=U', options), _throwsMergeLimit);
    });

    test('states its limit, which copies do not raise', () {
      expect(
        () => QS.decode(
          '${_times('z=L', 900)}&a=S&a=S',
          _decoding({
            'L': _list(1000),
            'S': {'m': '1'},
          }),
        ),
        throwsA(
          isA<RangeError>().having(
            (final RangeError error) => error.message,
            'message',
            'Merge limit exceeded. Merging repeated references to one container '
                'visits more than 100000 entries.',
          ),
        ),
      );
    });

    test('counts each call by itself', () {
      final DecodeOptions options = _decoding({'L': _list(5000)});

      expect(() => QS.decode(_times('a=L', 100), options), _throwsMergeLimit);
      expect(QS.decode('a=L&b=L', options)['b'], hasLength(5000));
    });
  });

  group('decode merge limit lets through', () {
    test('the same shapes when every value has its own container', () {
      final DecodeOptions options = DecodeOptions(
        listLimit: 10000000,
        parameterLimit: 1000000,
        decoder: (value, {charset, kind}) => value == 'F' ? _list(1000) : value,
      );

      expect(QS.decode(_times('a=F', 200), options)['a'], hasLength(200000));
      expect(
        QS.decode(_keys((final int i) => 'p$i=F&p$i=x', 200), options),
        hasLength(200),
      );
    });

    test('ordinary keys and one shared small map', () {
      final Map<String, Object> shared = {
        'S': {'m': '1'},
      };
      for (final String key in ['k\$', 'k\$[x]', 'k[x\$]']) {
        expect(
          () => QS.decode(
            '${_keys((final int i) => '${key.replaceAll('\$', '$i')}=v', 2000)}'
            '&a=S&b=S',
            _decoding(shared),
          ),
          returnsNormally,
          reason: key,
        );
      }
      expect(
        () => QS.decode(<String, dynamic>{
          for (int i = 0; i < 2000; i++) 'k$i[x]': 'v',
          'a': shared,
          'b': shared,
        }),
        returnsNormally,
      );
    });

    test('a list of 1,000 used 50 times', () {
      final List<String> list = _list(1000);
      final DecodeOptions options = _decoding({'L': list});
      final DecodeOptions unlimited =
          _decoding({'L': list}, listLimit: 10000000);

      expect(QS.decode(_times('a=L', 50), options)['a'], hasLength(50000));
      expect(QS.decode(_times('a=L', 50), unlimited)['a'], hasLength(50000));
      expect(
        QS.decode(_times('a[]y=L', 50), unlimited)['a'],
        hasLength(50000),
      );
      expect(
        QS.decode(_times('a[][]y=L', 50), unlimited)['a'],
        hasLength(50000),
      );
      expect(() => QS.decode(_times('a=L', 101), options), _throwsMergeLimit);
      expect(list, hasLength(1000));
    });

    test('a set under a [] key that does not say its length', () {
      expect(QS.decode({'a[]': _NoLength()}), {
        'a': ['q', 'r'],
      });
    });

    test('a set of the decoder that does not say its length', () {
      final DecodeOptions options = _underBrackets(_NoLength());

      expect(QS.decode('K=S&J=S', options), {
        'a': ['q', 'r'],
        'b': ['q', 'r'],
      });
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

    test('a repeated [] key with a set that does not say its length', () {
      final DecodeOptions options = _underBrackets(_NoLength());

      expect(QS.decode('K=x&K=S', options), {
        'a': ['x', 'q', 'r'],
      });
    });

    test('a repeated key with a set that does not say its length', () {
      final DecodeOptions options =
          _decoding({'S': _NoLength()}, listLimit: 20);

      for (final (String query, List<String> expected) in [
        ('a=S&a', ['q', 'r', '']),
        ('a=x&a=S', ['x', 'q', 'r']),
        ('a=x&a=y&a=S', ['x', 'y', 'q', 'r']),
        ('a=x&a[]=y&a=S', ['x', 'q', 'r', 'y']),
      ]) {
        expect(QS.decode(query, options), {'a': expected}, reason: query);
      }
      expect(
        QS.decode('${_times('a=p', 21)}&a=S', options)['a'],
        allOf(isA<Map>(), hasLength(23), containsPair('22', 'r')),
      );
    });

    test('a repeated set that does not say its length, up to the limit', () {
      final DecodeOptions options = _decoding(
        {
          'S': _NoLength({..._list(5000)}),
        },
        listLimit: 20,
      );

      expect(
        QS.decode('${_times('a=p', 21)}&${_times('a=S', 10)}', options)['a'],
        hasLength(50021),
      );
      expect(
        () => QS.decode('${_times('a=p', 21)}&${_times('a=S', 30)}', options),
        _throwsMergeLimit,
      );
    });

    test('many texts merged with an empty set that does not say its length',
        () {
      final DecodeOptions options =
          _decoding({'S': _NoLength(const {})}, listLimit: 20);

      expect(
        QS.decode(
          'q=S&r=S&a=S&${_times('[a]=v', 500)}&${List<String>.generate(250, (final int i) => 'a[k$i]=w').join('&')}',
          options,
        )['a'],
        hasLength(750),
      );
    });

    test('a set merged with a value that does not say its length', () {
      final Set<dynamic> set = _NoLength();

      expect(QS.decode({'a': set, '[a]': 'x'}), {
        'a': {'q', 'r', 'x'},
      });
      expect(
          QS.decode({
            'a[k]': set,
            'a': {'k': 'x'}
          }),
          {
            'a': {
              'k': {'q', 'r', 'x'},
            },
          });
      expect(
        QS.decode(
          'a[]=S&a=M&a[]=S',
          _decoding({
            'S': set,
            'M': [
              {'k': 'x'},
            ],
          }),
        ),
        {
          'a': [
            {'0': 'q', '1': 'r', 'k': 'x'},
            {'q', 'r'},
          ],
        },
      );
    });

    test('more than 100,000 values of its own next to a repeated container',
        () {
      final Map<String, dynamic> empty = <String, dynamic>{};
      final DecodeOptions options = _decoding(
        {'E': empty},
        listLimit: 2,
        comma: true,
      ).copyWith(parameterLimit: double.infinity);

      for (final String part in ['a=1,2,3', 'a=E']) {
        expect(
          () => QS.decode('e=E&f=E&${_times(part, 110000)}', options),
          returnsNormally,
          reason: part,
        );
      }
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

    test('exactly 100,000 entries, and not 101,000', () {
      final List<String> list = _list(1000);

      for (final int listLimit in [20, 10000000]) {
        final DecodeOptions options =
            _decoding({'L': list}, listLimit: listLimit);

        expect(QS.decode(_times('a=L', 100), options)['a'], hasLength(100000));
        expect(() => QS.decode(_times('a=L', 101), options), _throwsMergeLimit);
      }
    });

    test('a list 95 times with comma, and not 102 times', () {
      final DecodeOptions options = _decoding({'L': _list(1000)}, comma: true);

      expect(() => QS.decode(_times('a=L', 95), options), returnsNormally);
      expect(() => QS.decode(_times('a=L', 102), options), _throwsMergeLimit);
    });

    for (final (String name, String query) in [
      ('a', _times('a=M', 150)),
      ('a[]', _times('a[]=M', 150)),
      ('a after a value', 'a=1&${_times('a=M', 150)}'),
      ('a[] after a value', 'a=1&${_times('a[]=M', 150)}'),
      ('a[] after a[]', 'a[]=1&${_times('a[]=M', 150)}'),
      ('a and a[]', '${_times('a=M', 40)}&${_times('a[]=M', 40)}'),
    ]) {
      test('one map of 1,000 entries used many times: $name', () {
        for (final int listLimit in [20, 10000000]) {
          expect(
            () => QS.decode(
              query,
              _decoding({'M': _map(1000)}, listLimit: listLimit),
            ),
            returnsNormally,
          );
        }
      });
    }

    test('a long sparse list of strings that gets many values', () {
      final Map<String, dynamic> query = QS.decode(
        'b=S&c=S&a[19999]=x&a[]=y&${_keys((final int i) => 'a[$i]=v', 500)}',
        _decoding(
          {
            'S': ['s'],
          },
          listLimit: 20000,
        ),
      );
      expect(query['a'], hasLength(502));

      final Map<String, dynamic> empty = <String, dynamic>{};
      final Map<String, dynamic> map = QS.decode(
        <String, dynamic>{
          'x': empty,
          'y': empty,
          'a[999]': 'x',
          'a': 'y',
          for (int i = 0; i < 990; i++) 'a[$i]': 'v',
        },
        const DecodeOptions(listLimit: 1000),
      );
      expect(map['a'], hasLength(992));
    });

    test('long byte lists while a list repeats elsewhere', () {
      final DecodeOptions options = _decoding({
        for (int i = 0; i < 12; i++) 'B$i': Uint8List(10000),
      });

      expect(
        QS.decode(
          '${_keys((final int i) => 'a=B$i', 12)}&b=T&c=T',
          options,
        )['a'],
        hasLength(120000),
      );
    });

    test('101 long keys that hold = inside brackets', () {
      final String key = 'k' * 200;

      expect(
        QS.decode(
          _keys((final int i) => 'p$i[=$key]=L&p$i[=$key]=x', 101),
          _decoding({'L': _list(1000)}),
        ),
        hasLength(101),
      );
    });
  });

  group('decode merge limit sees a list repeated only inside', () {
    // Counting starts with the second reference, so the step after it is
    // refused at a limit of zero.
    for (final (String name, dynamic target, String key, bool lazy) in [
      ('sets that are merged into', null, '[0][0]', false),
      ('lazy iterables that are merged into', null, '[0][0]', true),
      ('sets that a map is merged into', null, '[k]', false),
      ('sets merged into a map', {'k': 'v'}, '', false),
      ('sets that join a value', 'v', '', false),
      ('sets merged into a list', ['v'], '', false),
      ('sets under a [] key', null, '[]', false),
    ]) {
      test(name, () {
        MergeBudget.factor = 0;
        MergeBudget.floor = 0;
        final List<String> list = ['x'];
        Iterable<dynamic> holder() =>
            lazy ? [list].map((final e) => e) : <dynamic>{list};
        final bool wrapped = key == '[]';

        expect(
          () => QS.decode(<String, dynamic>{
            for (final String root in ['a', 'b'])
              if (wrapped)
                '$root[]': holder()
              else if (target == null) ...{
                root: holder(),
                '$root$key': 'y',
              } else ...{
                root: switch (target) {
                  final List<dynamic> list => [...list],
                  final Map<dynamic, dynamic> map => {...map},
                  _ => target,
                },
                '[$root]': holder(),
              },
            'c': {
              'p': ['x'],
            },
            'c[p]': ['y'],
          }),
          _throwsMergeLimit,
        );
      });
    }

    test('lists', () {
      MergeBudget.factor = 0;
      MergeBudget.floor = 0;
      final List<String> list = ['x'];

      expect(
        () => QS.decode(<String, dynamic>{
          'a': [list],
          'b': [list],
          'c': {
            'p': ['x'],
          },
          'c[p]': ['y'],
        }),
        _throwsMergeLimit,
      );
    });

    test('sets that every key merges into', () {
      final List<String> list = _list(5000);

      expect(
        () => QS.decode(<String, dynamic>{
          'x': list,
          'y': list,
          'a': <dynamic>{list},
          for (int i = 0; i < 100; i++) 'a[0][k$i]': 'x',
        }),
        _throwsMergeLimit,
      );
    });

    test('sets, however long the list', () {
      final List<String> list = _list(5000);

      expect(
        () => QS.decode(<String, dynamic>{
          for (int i = 0; i < 500; i++) ...{
            'k$i': {list},
            'k$i[0][0]': 'x',
          },
        }),
        _throwsMergeLimit,
      );
    });
  });

  test('decode merge limit takes all of what it builds from a Map input', () {
    final List<String> list = ['x'];
    final MergeBudget query = MergeBudget()..built(list, 1);
    final MergeBudget structured = MergeBudget()
      ..copies = Set<Object>.identity()
      ..built(list, 1);

    expect(query.entries(list, 5), 1);
    expect(structured.entries(list, 5), 5);
  });

  group('decode merge limit counts only entries of the input in', () {
    for (final (String name, Object value) in [
      ('an empty map', const <String, dynamic>{}),
      ('an empty list', const <dynamic>[]),
      ('a map of one entry', const <String, dynamic>{'m': '1'}),
    ]) {
      test('$name that gets many keys', () {
        for (final String prefix in ['a', 'a[k]']) {
          expect(
            QS.decode(
              'a=E&b=E&${_keys((final int i) => '$prefix[k$i]=v', 900)}',
              _decoding({'E': value}),
            ),
            hasLength(2),
          );
        }
      });
    }

    test('a long list of strings that an empty lazy value is added to', () {
      for (final Object empty in [Queue<Object>(), const Iterable.empty()]) {
        final Map<String, dynamic> result = QS.decode(
          'x=E&y=E&${_times('a[]=v', 1000)}&[a]=E&'
          '${_keys((final int i) => 'a[k$i]=v', 110)}',
          _decoding({'E': empty}, listLimit: 2000),
        );
        expect(result['a'], hasLength(1110));
      }
    });

    test('a list of one entry that becomes a long sparse list', () {
      final Map<String, dynamic> result = QS.decode(
        'a=T&b=T&a[19999]=x&${_keys((final int i) => 'a[$i]=v', 500)}',
        _decoding({}, listLimit: 20000),
      );
      expect(result['a'], hasLength(502));
    });
  });

  test('decode merge limit is 100,000 or ten times the input', () {
    expect((MergeBudget.floor, MergeBudget.factor), (100000, 10));
  });

  group('decode merge limit leaves results as they were', () {
    test('for a combined list that grows past listLimit', () {
      final DecodeOptions options = _decoding(
        {
          'S': ['1', '2'],
        },
        listLimit: 4,
      );

      expect(QS.decode('a=S&a=x&a=y', options), {
        'a': ['1', '2', 'x', 'y'],
      });
      expect(QS.decode('a=S&a=x&a=S', options), {
        'a': {'0': '1', '1': '2', '2': 'x', '3': '1', '4': '2'},
      });
      expect(QS.decode('a=S&a=S&a=x', options), {
        'a': {'0': '1', '1': '2', '2': '1', '3': '2', '4': 'x'},
      });
    });

    test('a full overflow map is refused before a lazy value is read', () {
      int reads = 0;
      final Object over = QS.decode('o[25]=x')['o'] as Object;
      final Iterable<String> lazy = Iterable<String>.generate(2, (final int i) {
        reads++;
        return 'y';
      });

      expect(
        () => QS.decode(
          'a=O&a=Y',
          _decoding({'O': over, 'Y': lazy}).copyWith(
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
      expect(reads, 0);
    });

    test('for lists that a repeated key combines', () {
      expect(
        QS.decode('a=T&a=T&a=1&a=T', _decoding({})),
        {
          'a': ['t', 't', '1', 't'],
        },
      );
      expect(
        QS.decode(
          'a[]=S&a[]=y&a[]=S',
          _decoding({
            'S': ['1', '2'],
          }),
        ),
        {
          'a': [
            ['1', '2'],
            'y',
            ['1', '2'],
          ],
        },
      );
    });

    test('for a lazy iterable with a narrow element type', () {
      final DecodeOptions options = _decoding({
        'Z': Iterable<String>.generate(1, (final int i) => 'z'),
        'S': {'m': '1'},
      });

      expect(QS.decode('a=Z&a=S&a=S', options), {
        'a': [
          'z',
          {'m': '1'},
          {'m': '1'},
        ],
      });
    });

    test('for an iterable that only its iterator can read', () {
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

    test('without changing a container of the decoder', () {
      final List<String> list = ['x'];
      final DecodeOptions options = _decoding({'S': list});

      QS.decode('a=S&a=S&a=S&b=S&b[]=S&c[y]=S', options);

      expect(list, ['x']);
    });
  });

  group('decode merge limit counts', () {
    for (final (name, input, options, visited) in _cases) {
      test(name, () {
        MergeBudget.factor = 0;
        MergeBudget.floor = visited;
        expect(() => QS.decode(input(), options()), returnsNormally);
        if (visited == 0) return;
        MergeBudget.floor = visited - 1;
        expect(() => QS.decode(input(), options()), _throwsMergeLimit);
      });
    }

    test('nothing without a repeated reference', () {
      MergeBudget.factor = 0;
      MergeBudget.floor = 0;

      expect(
        () => QS.decode(<String, dynamic>{
          'a': {
            'p': ['x'],
          },
          'a[p]': ['y'],
          'b[]': <dynamic>{'x'},
        }),
        returnsNormally,
      );
      expect(
        () => QS.decode(
          'a=S&b[]=1&a=1&b[]=2',
          _decoding({
            'S': ['x', 'v'],
          }),
        ),
        returnsNormally,
      );
    });
  });

  group('decode merge limit input size', () {
    /// The size of the input, read from the message of a limit set to it.
    int sizeOf(final Object input, [final DecodeOptions? options]) {
      MergeBudget.floor = 0;
      MergeBudget.factor = 1;
      try {
        QS.decode(input, options);
      } on RangeError catch (error) {
        return int.parse(
          RegExp(r'more than (\d+)').firstMatch('${error.message}')!.group(1)!,
        );
      }
      throw StateError('not refused');
    }

    test('has the keys and each container of the input once', () {
      final List<String> list = _list(30);

      // keys 'a[]', 'bb[]' and 'c'; one list; a map of one set of two
      expect(
        sizeOf(<String, dynamic>{
          'a[]': list,
          'bb[]': list,
          'c': {
            'k': <dynamic>{'x', 'v'},
          },
        }),
        8 + 30 + 1 + 2,
      );
    });

    test('has what the containers of the input hold', () {
      final List<String> list = _list(100);

      // keys 'a[]', 'bb[]' and 'c'; one list; below 'c' a map of two, a set
      // of one, a list of one, a map of one and seven bytes
      expect(
        sizeOf(<String, dynamic>{
          'a[]': list,
          'bb[]': list,
          'c': {
            'k': <dynamic>{
              <dynamic>[
                {'m': '1'},
              ],
            },
            't': Uint8List(7),
          },
        }),
        8 + 100 + 2 + 1 + 1 + 1 + 7,
      );
    });

    test('has what a lazy value holds, as it has what a list holds', () {
      final List<String> repeated = _list(30000);

      for (final (String name, Object Function() item) in [
        ('lists', () => _list(1000)),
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
            sizeOf(whole(lazy())),
            sizeOf(whole(list())),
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
          DecodeOptions options(final Object Function() value) => DecodeOptions(
                listLimit: 1000000,
                decoder: (final String? item, {final charset, final kind}) =>
                    switch (item) {
                  'M' => repeated,
                  'Q' => value(),
                  'W' => <String, dynamic>{'b': value()},
                  _ => item,
                },
              );
          expect(
            sizeOf(whole, options(lazy)),
            sizeOf(whole, options(list)),
            reason: '$name, $query',
          );
        }

        for (final (String query, bool comma) in [
          ('a[]y=Q', false),
          ('a=Q', true),
        ]) {
          final String whole = '$query&s=M&t=M&u=M&s[k]=1&t[k]=1&u[k]=1';
          DecodeOptions options(final Object Function() value) => DecodeOptions(
                comma: comma,
                listLimit: comma ? 1 : 20,
                decoder: (final String? item, {final charset, final kind}) =>
                    switch (item) {
                  'M' => repeated,
                  'Q' => value(),
                  _ => item,
                },
              );
          expect(
            sizeOf(whole, options(lazy)),
            sizeOf(whole, options(list)),
            reason: '$name, $query, comma: $comma',
          );
        }
      }
    });

    test('has what an overflow map of the decoder holds before it grows', () {
      final List<String> repeated = _list(30000);
      int size(final int length) {
        final Object overflow = QS.decode(
          'o[25]=L',
          DecodeOptions(
            decoder: (final String? item, {final charset, final kind}) =>
                item == 'L' ? _list(length) : item,
          ),
        )['o'] as Object;
        return sizeOf(
          'a=O&a=1&s=M&t=M&u=M&s[k]=1&t[k]=1&u[k]=1',
          DecodeOptions(
            decoder: (final String? item, {final charset, final kind}) =>
                switch (item) {
              'M' => repeated,
              'O' => overflow,
              _ => item,
            },
          ),
        );
      }

      expect(size(1000) - size(10), 990);
    });

    test('has what a lazy value makes once, though it makes it each time', () {
      final Iterable<Object> made =
          Iterable<Object>.generate(100, (_) => <String>['v']);
      final List<String> long = _list(3000);

      expect(
        sizeOf(<String, dynamic>{
          for (int i = 0; i < 4; i++) 'a$i[]': made,
          for (int i = 0; i < 8; i++) 'r$i[]': long,
        }),
        // 48 characters of keys, the value and what it holds, the long list.
        48 + 100 + 100 + 3000,
      );
    });

    test('has nothing that decode made', () {
      final List<String> long = _list(3000);

      expect(
        sizeOf(<String, dynamic>{
          // The list of the set is copied for `a[]`, and the copy for `a[k]`.
          'a': <Object>{
            ['1', '2', '3'],
          },
          'a[]': 'x',
          'a[k]': 'y',
          for (int i = 0; i < 8; i++) 'r$i[]': long,
        }),
        // 40 characters of keys, the set, its list and the long list.
        40 + 1 + 3 + 3000,
      );
    });

    test('leaves out a value that was dropped and cannot be read', () {
      final Map<String, dynamic> map = {'m': '1'};
      List<String> unreadable() => <dynamic>[1].cast<String>();
      MergeBudget.floor = 0;
      MergeBudget.factor = 1000;

      for (final (String name, Object value) in [
        ('list', unreadable()),
        ('set', <dynamic>{1}.cast<String>()),
        ('map', <String, dynamic>{'a': 1}.cast<String, String>()),
        ('view', UnmodifiableListView<String>(unreadable())),
        ('inside a list', [unreadable()]),
      ]) {
        for (final (Duplicates duplicates, String query) in [
          (Duplicates.first, 'c=1&c=C'),
          (Duplicates.last, 'c=C&c=1'),
        ]) {
          expect(
            QS.decode(
              '$query&x=M&x[k]=1&y=M&y[k]=1',
              DecodeOptions(
                duplicates: duplicates,
                decoder: (final String? item, {final charset, final kind}) =>
                    switch (item) {
                  'M' => map,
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

    test('has the further items of a string that is split', () {
      final List<String> list = _list(10);

      expect(
        sizeOf(
          <String, dynamic>{
            for (final String key in ['a', 'b', 'd', 'e']) '$key[]': list,
            'c': '1,2,3',
          },
          const DecodeOptions(comma: true),
        ),
        13 + 10 + 2,
      );
    });

    test('has the keys and values before the first decoder container', () {
      expect(sizeOf('aaa=1&${_times('b=S', 5)}', _decoding({'S': _list(20)})),
          4 + 6 + 20);
    });

    test('has the keys, the values and each decoder container once', () {
      expect(
        sizeOf(
          'aa=S&aa=S&aa=S&b=1',
          _decoding({'S': _list(30)}),
        ),
        3 + 4 + 30,
      );
    });

    test('has the items of a comma value of a query string', () {
      expect(
        sizeOf(
          'b=1,2,3&${_times('a=S', 4)}&c',
          _decoding({'S': _list(30)}, listLimit: 100, comma: true),
        ),
        // Three keys, six values and two further items, and the list.
        3 + 6 + 2 + 30,
      );
    });

    test('has a lazy iterable once it is read', () {
      expect(
        sizeOf(
          'a=S&a=S&a=S',
          _decoding({
            'S': Iterable<String>.generate(30, (final int i) => '$i'),
          }),
        ),
        1 + 3 + 30,
      );
    });

    test('has a lazy iterable that comma turns into an overflow map', () {
      expect(
        sizeOf(
          'a=S&b=S&c=S&d=S',
          _decoding(
            {
              'S': Iterable<String>.generate(30, (final int i) => '$i'),
            },
            listLimit: 2,
            comma: true,
          ),
        ),
        4 + 4 + 30,
      );
    });

    test('has a lazy iterable whose entries are turned into text', () {
      expect(
        sizeOf(
          'b=T&c=T&a=Y&${_times('a=T', 60)}&${_times('d=S', 4)}',
          _decoding(
            {
              'S': _list(300),
              'Y': Iterable<String>.generate(30, (final int i) => '$i'),
            },
            listLimit: 100,
            entities: true,
          ),
        ),
        4 + 67 + 1 + 30 + 300,
      );
    });

    test('has an overflow map of the decoder as it was given', () {
      final Object over = QS.decode('o[25]=x')['o'] as Object;
      MergeBudget.floor = 100;
      MergeBudget.factor = 1;

      // 113 values and few other entries, and 330 are counted. The map grows to
      // more than that.
      expect(
        () => QS.decode(
          'b=T&c=T&a=O&${_times('a=S', 110)}',
          _decoding({
            'O': over,
            'S': ['x', 'v', 'u'],
          }),
        ),
        _throwsMergeLimit,
      );
    });

    test('has the keys that are not read yet, so that their place is all one',
        () {
      final DecodeOptions options =
          _decoding({'L': _list(5000)}, listLimit: 10000000);
      final String pairs = _times('a=L', 25);
      final String key = 'k' * 20000;

      expect(QS.decode('$key=v&$pairs', options)['a'], hasLength(125000));
      expect(QS.decode('$pairs&$key=v', options)['a'], hasLength(125000));
    });

    test('has each key that is not read yet once, and not the sentinel', () {
      expect(
        sizeOf(
          '${_times('a=S', 5)}&bbbb=1&bbbb=2&utf8=%E2%9C%93&[c=]=3',
          _decoding({'S': _list(30)}).copyWith(charsetSentinel: true),
        ),
        // 'a', 'bbbb' and '[c=]', the values and the list
        9 + 8 + 30,
      );
    });

    test('takes the keys that are not read yet without decoding them', () {
      final List<String> keys = [];
      final List<String> list = _list(60000);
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
      final List<String> list = _list(5000);
      final List<String> large = _list(20000);
      final DecodeOptions options = DecodeOptions(
        listLimit: 10000000,
        decoder: (value, {charset, kind}) =>
            switch (value) { 'L' => list, 'B' => large, _ => value },
      );
      final String pairs = _times('a=L', 25);

      expect(QS.decode('b=B&$pairs', options)['a'], hasLength(125000));
      expect(() => QS.decode('$pairs&b=B', options), _throwsMergeLimit);
    });

    test('lets through what a large input allows', () {
      final DecodeOptions options =
          _decoding({'L': _list(20000)}, listLimit: 10000000);

      expect(QS.decode(_times('a=L', 6), options)['a'], hasLength(120000));
      expect(() => QS.decode(_times('a=L', 11), options), _throwsMergeLimit);
    });
  });
}
