// Tests for how the COMMA walk reuses shared lists (Stage E DART-M13): each
// rule that keeps a reused list correct has a test that fails without it.
// Expected values were recorded on the Stage D baseline (9c1104ca).
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data' show Uint8List;

import 'package:qs_dart/qs_dart.dart';
import 'package:test/test.dart';

/// A list that runs [_hook] once, the first time index [_at] is read.
class _HookList extends ListBase<dynamic> {
  _HookList(this._inner, this._at, this._hook);

  final List<dynamic> _inner;
  final int _at;
  final void Function() _hook;
  bool _ran = false;

  @override
  int get length => _inner.length;

  @override
  set length(final int value) => _inner.length = value;

  @override
  dynamic operator [](final int index) {
    if (index == _at && !_ran) {
      _ran = true;
      _hook();
    }
    return _inner[index];
  }

  @override
  void operator []=(final int index, final dynamic value) =>
      _inner[index] = value;
}

/// A view that counts how often its type is read.
class _HookView extends UnmodifiableListView<dynamic> {
  _HookView(super.source);

  int typeReads = 0;

  @override
  Type get runtimeType {
    typeReads++;
    return super.runtimeType;
  }
}

/// Counts how often its elements and its type are read, and fails when that gets out of
/// hand, so that a test ends quickly if lists are not reused. It passes for a built-in list (the
/// limit described at `_CommaCache._builtInListTypes`), so it can be reused.
class _CountingList extends ListBase<dynamic> {
  _CountingList(this._inner);

  static int reads = 0;
  static int typeReads = 0;

  final List<dynamic> _inner;

  @override
  Type get runtimeType {
    typeReads++;
    return _inner.runtimeType;
  }

  @override
  int get length => _inner.length;

  @override
  set length(final int value) => _inner.length = value;

  @override
  dynamic operator [](final int index) {
    if (++reads > 200000) throw StateError('too many reads');
    return _inner[index];
  }

  @override
  void operator []=(final int index, final dynamic value) =>
      _inner[index] = value;
}

/// A set that passes for a built-in one and runs [_hook] when it is read for
/// the [_at]th time.
class _HookSet extends SetBase<dynamic> {
  _HookSet(this._inner, this._at, this._hook);

  final Set<dynamic> _inner;
  final int _at;
  final void Function() _hook;
  int _readings = 0;

  @override
  Type get runtimeType => <dynamic>{}.runtimeType;

  @override
  Iterator<dynamic> get iterator {
    if (++_readings == _at) _hook();
    return _inner.iterator;
  }

  @override
  int get length => _inner.length;

  @override
  bool add(final dynamic value) => _inner.add(value);

  @override
  bool contains(final Object? element) => _inner.contains(element);

  @override
  dynamic lookup(final Object? element) => _inner.lookup(element);

  @override
  bool remove(final Object? value) => _inner.remove(value);

  @override
  Set<dynamic> toSet() => _inner.toSet();
}

/// Runs [_hook] each time it is turned into text.
class _HookText {
  _HookText(this._hook);

  final void Function() _hook;

  @override
  String toString() {
    _hook();
    return 'u';
  }
}

/// A date that runs [_hook] when it is serialized.
class _HookDate implements DateTime {
  _HookDate(this._hook);

  final void Function() _hook;

  @override
  String toIso8601String() {
    _hook();
    return 'H';
  }

  @override
  dynamic noSuchMethod(final Invocation invocation) =>
      super.noSuchMethod(invocation);
}

/// A charset that passes for UTF-8 and runs [_hook] whenever it is compared.
class _HookCharset extends Encoding {
  _HookCharset(this._hook);

  final void Function() _hook;

  @override
  bool operator ==(final Object other) {
    _hook();
    return identical(other, utf8);
  }

  @override
  int get hashCode => utf8.hashCode;

  @override
  String get name => utf8.name;

  @override
  Converter<List<int>, String> get decoder => utf8.decoder;

  @override
  Converter<String, List<int>> get encoder => utf8.encoder;
}

void main() {
  final DateTime date = DateTime.utc(2027);

  // Long enough that the third use is already reused.
  List<dynamic> shared([final int length = 100]) =>
      List<dynamic>.filled(length, 'x', growable: true);

  late int dates;
  late EncodeOptions options;

  setUp(() {
    dates = 0;
    options = EncodeOptions(
      listFormat: ListFormat.comma,
      encode: false,
      serializeDate: (_) => 'D${++dates}',
    );
  });

  /// Encodes [items], the last of which is a shared list that user code gave
  /// a date after it was reused, and expects that date to be serialized.
  void expectDateSeen(final List<dynamic> items, [final bool encode = false]) {
    final String out =
        QS.encode({'a': items}, options.copyWith(encode: encode));
    expect(out, endsWith(encode ? '%2CD1' : ',D1'));
    expect(dates, equals(1));
  }

  group('an iterable that is read again for rendering', () {
    final Map<String, Iterable<dynamic> Function(void Function())> iterables =
        <String, Iterable<dynamic> Function(void Function())>{
      'Iterable.generate': (final void Function() hook) =>
          Iterable<dynamic>.generate(1, (_) {
            hook();
            return 'u';
          }),
      'map': (final void Function() hook) =>
          <dynamic>['u'].map<dynamic>((final dynamic value) {
            hook();
            return value;
          }),
      'sync*': (final void Function() hook) {
        Iterable<dynamic> generate() sync* {
          hook();
          yield 'u';
        }

        return generate();
      },
    };

    for (final String name in iterables.keys) {
      // The first reading prepares the item, the second one renders it.
      List<dynamic> items(final dynamic added) {
        final List<dynamic> s = shared();
        int readings = 0;
        final Iterable<dynamic> lazy = iterables[name]!(() {
          if (++readings == 2) s.add(added);
        });
        return <dynamic>[
          <dynamic>[lazy, s, s, s, s],
          s,
        ];
      }

      test('$name: a date it adds is serialized', () {
        expectDateSeen(items(date));
        dates = 0;
        expect(
          QS.encode({'a': items(date)}, options.copyWith(encode: true)),
          endsWith('%2CD1'),
        );
        for (final bool encode in <bool>[false, true]) {
          final String out = QS.encode(
            {'a': items(date)},
            EncodeOptions(listFormat: ListFormat.comma, encode: encode),
          );
          expect(
              Uri.decodeComponent(out), endsWith(',2027-01-01T00:00:00.000Z'));
        }
      });

      test('$name: lists it adds count for the depth limit', () {
        final List<dynamic> deep = <dynamic>[
          <dynamic>[
            <dynamic>[1]
          ]
        ];
        expect(
          () => QS.encode({'a': items(deep)}, options.copyWith(depth: 4)),
          throwsRangeError,
        );
        expect(
          QS.encode({'a': items(deep)}, options.copyWith(depth: 5)),
          endsWith('x,1'),
        );
      });
    }
  });

  group('a shared list changed after it was reused', () {
    late List<dynamic> s;

    setUp(() => s = shared());

    test('by the comma list itself', () {
      expectDateSeen(
        _HookList(<dynamic>[s, s, s, s, 0, s], 4, () => s.add(date)),
      );
    });

    test('by a list around it', () {
      expectDateSeen(<dynamic>[
        _HookList(<dynamic>[s, s, s, s, 0, s], 4, () => s.add(date)),
      ]);
    });

    test('by a list next to it', () {
      expectDateSeen(<dynamic>[
        <dynamic>[
          ...List<dynamic>.filled(9, s),
          _HookList(<dynamic>[0], 0, () => s.add(date)),
          s,
        ],
      ]);
    });

    for (final bool encode in <bool>[false, true]) {
      test('by a set that passes for a built-in one, encode: $encode', () {
        for (final int at in <int>[3, 5, 8]) {
          s = shared();
          dates = 0;
          final _HookSet set = _HookSet(
            <dynamic>{for (int i = 0; i < 40; i++) 'v$i'},
            at,
            () => s.add(date),
          );
          expectDateSeen(<dynamic>[
            ...List<dynamic>.filled(4, shared()),
            <dynamic>[...List<dynamic>.filled(10, set), s],
          ], encode);
        }
      });

      test('by the text of an element, encode: $encode', () {
        expectDateSeen(
          <dynamic>[s, s, s, s, _HookText(() => s.add(date)), s],
          encode,
        );
      });

      test('by the text of a map, encode: $encode', () {
        expectDateSeen(<dynamic>[
          s,
          s,
          s,
          s,
          <String, dynamic>{'k': _HookText(() => s.add(date))},
          s,
        ], encode);
      });

      test('by the text of a nested element, encode: $encode', () {
        expectDateSeen(<dynamic>[
          <dynamic>[
            s,
            s,
            s,
            s,
            <dynamic>[_HookText(() => s.add(date))]
          ],
          s,
        ], encode);
      });

      test('by the text of a nested element after a repeat, encode: $encode',
          () {
        expectDateSeen(<dynamic>[
          List<dynamic>.filled(9, s),
          <dynamic>[
            ...List<dynamic>.filled(9, s),
            <dynamic>[_HookText(() => s.add(date))]
          ],
          s,
        ], encode);
      });
    }

    test('by a date, without a serializer', () {
      String encode(final List<dynamic> items) => QS.encode(
            {'a': items},
            const EncodeOptions(listFormat: ListFormat.comma, encode: false),
          );
      expect(
        encode(<dynamic>[s, s, s, s, _HookDate(() => s.add(date)), s]),
        endsWith('x,H,${'x,' * 100}2027-01-01T00:00:00.000Z'),
      );
      s = shared();
      expect(
        encode(<dynamic>[
          <dynamic>[s, s, s, s, _HookDate(() => s.add(date)), 'y', s],
        ]),
        endsWith(',H,y,${'x,' * 100}2027-01-01T00:00:00.000Z'),
      );
    });

    test('by a date serializer that hides the change from the open list', () {
      final List<dynamic> open = <dynamic>[s, date, ...shared()];
      final String out = QS.encode(
        {
          'a': <dynamic>[
            <dynamic>[...List<dynamic>.filled(9, shared()), open, open],
          ],
        },
        options.copyWith(serializeDate: (_) {
          final String text = 'D${++dates}';
          if (dates == 1) {
            s.add(date);
            open[1] = text; // the result is now what the list holds
          }
          return text;
        }),
      );
      expect(dates, equals(2));
      expect(
          out, endsWith('x,D2,D1,${List<String>.filled(100, 'x').join(',')}'));
    });

    test('by a custom encoder', () {
      final List<dynamic> received = <dynamic>[];
      QS.encode(
        {
          'a': <dynamic>[s, s, s, s, 't', s]
        },
        options.copyWith(
          encode: true,
          encodeValuesOnly: true,
          encoder: (final dynamic value,
              {final Encoding? charset, final Format? format}) {
            received.add(value);
            if (value == 't') s.add(date);
            return '.';
          },
        ),
      );
      expect(received.take(4), everyElement(same(s)));
      expect((received.last as List<dynamic>).last, equals('D1'));
    });

    test('by a charset object', () {
      // The change comes at a later comparison each time. Every use of the
      // list that is prepared after it has to serialize the date.
      int comparisons = 0;
      for (int at = 1; at == 1 || comparisons >= at - 1; at++) {
        s = shared();
        comparisons = 0;
        dates = 0;
        final String out = QS.encode(
          {
            'a': <dynamic>[s, s, s, 't', s, s]
          },
          options.copyWith(
            encode: true,
            charset: _HookCharset(() {
              if (++comparisons == at) s.add(date);
            }),
          ),
        );
        expect(out, isNot(contains('2027')), reason: 'change at $at');
      }
      expect(comparisons, greaterThan(6));
    });
  });

  test('a list with a date or a cycle in it is prepared at every use', () {
    final List<dynamic> dated = <dynamic>[...shared(), date];
    final List<dynamic> cyclic = shared();
    cyclic.add(cyclic);
    for (final List<dynamic> list in <List<dynamic>>[dated, cyclic]) {
      final List<dynamic> received = <dynamic>[];
      QS.encode(
        {
          'a': <dynamic>[List<dynamic>.filled(5, list)]
        },
        options.copyWith(
          encode: true,
          encodeValuesOnly: true,
          encoder: (final dynamic value,
              {final Encoding? charset, final Format? format}) {
            received.addAll(value as List<dynamic>);
            return '.';
          },
        ),
      );
      expect(
        received.map((final dynamic copy) => (copy as List<dynamic>).last),
        equals(identical(list, dated)
            ? <String>['D1', 'D2', 'D3', 'D4', 'D5']
            : List<String>.filled(5, '')),
      );
    }
  });

  group('number of reads', () {
    /// Prepares [item] alone, without turning it into text.
    void prepare(final dynamic item) {
      QS.encode(
        {
          'a': <dynamic>[item]
        },
        options.copyWith(
          encode: true,
          encodeValuesOnly: true,
          encoder: (final dynamic value,
                  {final Encoding? charset, final Format? format}) =>
              '.',
        ),
      );
    }

    int readsOf(final dynamic item) {
      _CountingList.reads = 0;
      prepare(item);
      return _CountingList.reads;
    }

    /// Every level holds the one below it twice.
    dynamic dag(final int depth) {
      dynamic node = 'x';
      for (int i = 0; i < depth; i++) {
        node = _CountingList(<dynamic>[node, node]);
      }
      return node;
    }

    // Without any reuse, a depth of 16 takes 131,070 reads.
    test('stays linear for lists that share sublists', () {
      expect(readsOf(dag(16)), lessThan(5000));
      expect(readsOf(dag(200)), lessThan(80000));
    });

    test('stays linear next to byte lists and typed lists', () {
      final dynamic shared = dag(16);
      expect(
        readsOf(<dynamic>[
          shared,
          Uint8List.fromList(<int>[1]),
          <List<int>>[
            <int>[1]
          ],
          <Map<String, dynamic>>[],
          List<Object>.filled(1, 'x'),
          <Iterable<Object?>?>[null],
          <List<dynamic>?>[null],
          shared,
        ]),
        lessThan(5000),
      );
    });

    test('is one per use for the elements of the comma list', () {
      _CountingList.reads = 0;
      QS.encode(
          {'a': List<dynamic>.filled(200, _CountingList(shared()))}, options);
      // 20,000 of them turn the elements into text.
      expect(_CountingList.reads, inInclusiveRange(20000, 22000));
    });

    test('stays linear after a million small lists', () {
      final _CountingList s = _CountingList(shared());
      expect(
        readsOf(<dynamic>[
          s,
          s,
          List<dynamic>.filled(1 << 20, const <dynamic>[]),
          ...List<dynamic>.filled(100, s),
        ]),
        lessThan(1000),
      );
    });

    test('types are only checked when repeated work has paid for it', () {
      int typeReadsOf(final dynamic item) {
        _CountingList.typeReads = 0;
        prepare(item);
        return _CountingList.typeReads;
      }

      final List<dynamic> s = shared();
      final List<dynamic> small =
          List<dynamic>.filled(2000, _CountingList(<dynamic>['a']));
      expect(typeReadsOf(<dynamic>[s, s, s, ...small, s]), equals(0));
      // The repeats pay for the first 2000 types, but not for the next ones.
      expect(
        typeReadsOf(<dynamic>[
          s,
          s,
          ...small,
          ...List<dynamic>.filled(400, s),
          ...small,
          s,
        ]),
        equals(2000),
      );

      // One type that is not built in is enough to stop for good.
      final List<dynamic> repeats = List<dynamic>.filled(9, s);
      final _CountingList custom =
          _CountingList(_HookList(<dynamic>['a'], 0, () {}));
      expect(
        typeReadsOf(<dynamic>[
          for (int i = 0; i < 5; i++) ...<dynamic>[...repeats, custom],
        ]),
        equals(1),
      );
    });

    test('includes every use of an iterable that is not built in', () {
      int readings = 0;
      final List<dynamic> s = shared();
      final Iterable<dynamic> lazy =
          Iterable<dynamic>.generate(1, (_) => ++readings);
      final List<dynamic> repeats = List<dynamic>.filled(50, s);

      // Read before the first list is repeated, inside an open list.
      final List<dynamic> open = <dynamic>[lazy, s, s, ...shared()];
      prepare(<dynamic>[open, repeats, open, repeats, open, open]);
      expect(readings, equals(4));

      // The same inside a list that is finished by then.
      readings = 0;
      final List<dynamic> before = <dynamic>[lazy, ...shared()];
      prepare(<dynamic>[before, repeats, before, repeats, before]);
      expect(readings, equals(3));

      // Read after that, and followed by a million small lists.
      readings = 0;
      final List<dynamic> later = <dynamic>[lazy, ...shared()];
      prepare(<dynamic>[
        repeats,
        later,
        List<dynamic>.filled(1 << 20, const <dynamic>[]),
        repeats,
        later,
        repeats,
        later,
      ]);
      expect(readings, equals(3));

      // Read as the very list at which duplicates are removed. The item,
      // `small`, its elements and `later` are noted before it, so `small` has
      // to be three shorter than `_CommaCache._limit`. The lengths next to that
      // one are tried too.
      for (final int below in <int>[2, 3, 4]) {
        readings = 0;
        final List<dynamic> small =
            List<dynamic>.filled((1 << 20) - below, const <dynamic>[]);
        prepare(<dynamic>[s, s, small, later, repeats, later, repeats, later]);
        expect(readings, equals(3), reason: '$below below the limit');
      }
    });
  });

  test('an unmodifiable view is not asked for its type', () {
    final List<dynamic> s = shared();
    final _HookView view = _HookView(<dynamic>['v']);
    final String out = QS.encode({
      'a': <dynamic>[...List<dynamic>.filled(9, s), view, s, s, s, s]
    }, options);
    expect(out, contains('x,v,x'));
    expect(view.typeReads, equals(0));
  });

  group('depth of a reused list', () {
    test('counts where it is reused, and for the lists around it', () {
      final List<dynamic> s = <dynamic>[
        ...shared(1000),
        <dynamic>['y'],
      ];
      final List<dynamic> around = <dynamic>[s, ...shared()];
      // Lists on the longest path: item, wrapper, wrapper, around, s, ['y'].
      final List<dynamic> item = <dynamic>[
        ...List<dynamic>.filled(6, s),
        around,
        around,
        <dynamic>[
          <dynamic>[around]
        ],
      ];
      expect(
        () => QS.encode(
          {
            'a': <dynamic>[item]
          },
          options.copyWith(depth: 6),
        ),
        throwsRangeError,
      );
      expect(
        QS.encode(
          {
            'a': <dynamic>[item]
          },
          options.copyWith(depth: 7),
        ),
        endsWith('x'),
      );
    });

    test('is not needed for an empty list', () {
      final List<dynamic> pad = shared(1000);
      final List<dynamic> empty = <dynamic>[];
      final List<dynamic> empties = List<dynamic>.filled(20, empty);
      List<dynamic> item(final dynamic last) => <dynamic>[
            pad,
            pad,
            pad,
            empties,
            empties,
            <dynamic>[last],
          ];
      String encode(final dynamic last, final int depth) => QS.encode(
            {
              'a': <dynamic>[item(last)]
            },
            options.copyWith(depth: depth),
          );

      // Lists on the longest path: item, wrapper, empties.
      expect(() => encode(empties, 3), throwsRangeError);
      expect(encode(empties, 4), endsWith('x${',' * 60}'));
    });
  });
}
