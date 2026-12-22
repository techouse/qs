// Regression tests for the Stage E3a DART-M13 recheck (H1, M1, M2, L1).
// Expected values were recorded on the Stage D baseline (9c1104ca).
import 'dart:collection';
import 'dart:convert';

import 'package:qs_dart/qs_dart.dart';
import 'package:test/test.dart';

/// A list whose element getter runs [_mutate] once, the first time index 3
/// is read.
class _ReadHookList extends ListBase<dynamic> {
  _ReadHookList(this._inner, this._mutate);

  final List<dynamic> _inner;
  final void Function() _mutate;
  bool _fired = false;

  @override
  int get length => _inner.length;

  @override
  set length(final int value) => _inner.length = value;

  @override
  dynamic operator [](final int index) {
    if (index == 3 && !_fired) {
      _fired = true;
      _mutate();
    }
    return _inner[index];
  }

  @override
  void operator []=(final int index, final dynamic value) =>
      _inner[index] = value;
}

/// Counts element reads; optionally reports another list's runtime type.
class _ReadCountingList extends ListBase<dynamic> {
  _ReadCountingList(this._inner);

  final List<dynamic> _inner;
  int reads = 0;

  @override
  int get length => _inner.length;

  @override
  set length(final int value) => _inner.length = value;

  @override
  dynamic operator [](final int index) {
    reads++;
    return _inner[index];
  }

  @override
  void operator []=(final int index, final dynamic value) =>
      _inner[index] = value;
}

/// A list whose `isEmpty` mutates [_target] from its second call on.
class _IsEmptyHookList extends ListBase<dynamic> {
  _IsEmptyHookList(this._inner, this._target);

  final List<dynamic> _inner;
  final List<dynamic> _target;
  int isEmptyCalls = 0;

  @override
  bool get isEmpty {
    if (++isEmptyCalls == 2) _target[0] = 'new';
    return _inner.isEmpty;
  }

  @override
  int get length => _inner.length;

  @override
  set length(final int value) => _inner.length = value;

  @override
  dynamic operator [](final int index) => _inner[index];

  @override
  void operator []=(final int index, final dynamic value) =>
      _inner[index] = value;
}

/// A list whose `runtimeType` getter has a side effect, or throws.
class _RuntimeTypeHookList extends ListBase<dynamic> {
  _RuntimeTypeHookList(this._inner, {this.throws = false});

  final List<dynamic> _inner;
  final bool throws;
  int runtimeTypeCalls = 0;

  @override
  Type get runtimeType {
    runtimeTypeCalls++;
    if (throws) throw StateError('runtimeType');
    _inner[0] = 'changed';
    return super.runtimeType;
  }

  @override
  int get length => _inner.length;

  @override
  set length(final int value) => _inner.length = value;

  @override
  dynamic operator [](final int index) => _inner[index];

  @override
  void operator []=(final int index, final dynamic value) =>
      _inner[index] = value;
}

EncodeOptions _identityOptions(final Object item) => EncodeOptions(
      listFormat: ListFormat.comma,
      encodeValuesOnly: true,
      encoder: (final dynamic v,
              {final Encoding? charset, final Format? format}) =>
          identical(v, item) ? 'original' : 'copy',
    );

void main() {
  group('Stage E3a recheck H1: activation under an untrusted open ancestor',
      () {
    List<dynamic> shared() => List<dynamic>.filled(20, 'x', growable: true);

    test('ancestor getter appending a date after a child was memoised', () {
      final List<dynamic> s = shared();
      final _ReadHookList p = _ReadHookList(
          <dynamic>[s, s, s, 0, s], () => s.add(DateTime.utc(2027)));
      int calls = 0;
      final String out = QS.encode(
        {
          'a': [p]
        },
        EncodeOptions(
          listFormat: ListFormat.comma,
          encode: false,
          serializeDate: (_) => 'D${++calls}',
        ),
      );
      expect(calls, equals(1));
      expect(out.split(',').last, equals('D1'));
    });

    test('custom encoder sees a prepared copy (direct ancestor)', () {
      final List<dynamic> s = shared();
      int calls = 0;
      final _ReadHookList p = _ReadHookList(
          <dynamic>[s, s, s, 0, s], () => s.add(DateTime.utc(2027)));
      final EncodeOptions base = _identityOptions(p);
      final String out = QS.encode(
        {
          'a': [p]
        },
        base.copyWith(serializeDate: (_) => 'D${++calls}'),
      );
      expect(calls, equals(1));
      expect(out, equals('a=copy'));
    });

    test('untrusted ancestor wrapped in UnmodifiableListView or a plain list',
        () {
      for (final bool view in <bool>[true, false]) {
        final List<dynamic> s = shared();
        int calls = 0;
        final _ReadHookList p = _ReadHookList(
            <dynamic>[s, s, s, 0, s], () => s.add(DateTime.utc(2027)));
        final List<Object?> outer;
        if (view) {
          outer = UnmodifiableListView<Object?>(<Object?>[p]);
        } else {
          outer = <Object>[p];
        }
        final String out = QS.encode(
          {
            'a': [outer]
          },
          _identityOptions(outer).copyWith(serializeDate: (_) => 'D${++calls}'),
        );
        expect(calls, equals(1), reason: 'view=$view');
        expect(out, equals('a=copy'), reason: 'view=$view');
      }
    });

    test('ancestor getter deepening a memoised child still hits depth limit',
        () {
      final List<dynamic> s = shared();
      final _ReadHookList p = _ReadHookList(<dynamic>[s, s, s, 0, s], () {
        s.add(<dynamic>[
          <dynamic>[
            <dynamic>[1]
          ]
        ]);
      });
      expect(
        () => QS.encode(
          {
            'a': [p]
          },
          _identityOptions(p).copyWith(depth: 5),
        ),
        throwsA(isA<RangeError>()),
      );
    });

    test('ancestor getter introducing a cycle into a memoised child', () {
      final List<dynamic> s = shared();
      final _ReadHookList p =
          _ReadHookList(<dynamic>[s, s, s, 0, s], () => s.add(s));
      final String out = QS.encode(
        {
          'a': [p]
        },
        _identityOptions(p),
      );
      expect(out, equals('a=copy'));
    });

    test('trusted ancestors keep the linear depth-40 path', () {
      List<dynamic> node = <dynamic>['x'];
      for (int i = 0; i < 40; i++) {
        node = <dynamic>[node, node];
      }
      final List<dynamic> outer = <dynamic>[node];
      expect(
        QS.encode(
          {
            'a': [outer]
          },
          _identityOptions(outer),
        ),
        equals('a=original'),
      );
    });
  });

  group('Stage E3a recheck M1: user-defined lists are walked every visit', () {
    test('a ListBase reached after activation keeps every element read', () {
      final _ReadCountingList custom =
          _ReadCountingList(List<dynamic>.filled(20, 's'));
      final List<dynamic> f = List<dynamic>.filled(20, 'f');
      final List<dynamic> y = <dynamic>[custom];
      final String out = QS.encode(
        {
          'a': [
            <dynamic>[f, f, y, y, y]
          ]
        },
        EncodeOptions(
          listFormat: ListFormat.comma,
          encodeValuesOnly: true,
          encoder: (final dynamic v,
                  {final Encoding? charset, final Format? format}) =>
              '.',
        ),
      );
      expect(out, equals('a=.'));
      // 3 visits x 20 elements x 2 reads (walk + accept).
      expect(custom.reads, equals(120));
    });
  });

  group('Stage E3a recheck M2: no new observable getters on unshared input',
      () {
    test('nested ListBase isEmpty is queried exactly once', () {
      final List<dynamic> target = <dynamic>['x'];
      final _IsEmptyHookList list = _IsEmptyHookList(<dynamic>['a'], target);
      final String out = QS.encode(
        {
          'a': [list, target]
        },
        const EncodeOptions(listFormat: ListFormat.comma),
      );
      expect(out, equals('a=a,x'));
      expect(list.isEmptyCalls, equals(1));
    });

    test('outer ListBase runtimeType is never queried', () {
      final _RuntimeTypeHookList list = _RuntimeTypeHookList(<dynamic>['old']);
      final String out = QS.encode(
        {'a': list},
        const EncodeOptions(listFormat: ListFormat.comma),
      );
      expect(out, equals('a=old'));
      expect(list.runtimeTypeCalls, equals(0));
    });

    test('throwing runtimeType on outer or nested unshared lists is unused',
        () {
      final _RuntimeTypeHookList outer =
          _RuntimeTypeHookList(<dynamic>['o', 'p'], throws: true);
      expect(
        QS.encode(
          {'a': outer},
          const EncodeOptions(listFormat: ListFormat.comma),
        ),
        equals('a=o,p'),
      );
      final _RuntimeTypeHookList nested =
          _RuntimeTypeHookList(<dynamic>['n'], throws: true);
      expect(
        QS.encode(
          {
            'a': [
              nested,
              <dynamic>['m']
            ]
          },
          const EncodeOptions(listFormat: ListFormat.comma),
        ),
        equals('a=n,m'),
      );
      expect(outer.runtimeTypeCalls + nested.runtimeTypeCalls, equals(0));
    });
  });

  group('Stage E3a recheck M3: lazy render cycle tracking', () {
    test('cycle added by an iterator during rendering is cut like eager', () {
      final List<dynamic> t = <dynamic>['t'];
      int runs = 0;
      Iterable<dynamic> gen() sync* {
        if (++runs == 2) t.add(t);
        yield 'g';
      }

      final String out = QS.encode(
        {
          'a': [
            <dynamic>[gen(), t]
          ]
        },
        const EncodeOptions(listFormat: ListFormat.comma),
      );
      expect(out, equals('a=g%2Ct%2C'));
      expect(runs, equals(2));
    });

    test('acyclic deepening during rendering keeps the full text', () {
      final List<dynamic> t = <dynamic>['t'];
      int runs = 0;
      Iterable<dynamic> gen() sync* {
        if (++runs == 2) {
          t.add(<dynamic>[
            <dynamic>[
              <dynamic>['d']
            ]
          ]);
        }
        yield 'g';
      }

      final String out = QS.encode(
        {
          'a': [
            <dynamic>[gen(), t]
          ]
        },
        const EncodeOptions(listFormat: ListFormat.comma),
      );
      expect(out, equals('a=g%2Ct%2Cd'));
      expect(runs, equals(2));
    });
  });

  group('Stage E3a recheck M3: switch from the plain to the memoised walk', () {
    List<dynamic> shared() => List<dynamic>.filled(20, 's', growable: true);
    final String text = List<String>.filled(20, 's').join(',');

    String encode(final List<dynamic> a, {final int? depth}) => QS.encode(
          {'a': a},
          EncodeOptions(
            listFormat: ListFormat.comma,
            encode: false,
            serializeDate: (final DateTime d) => 'D${d.year}',
          ).copyWith(depth: depth),
        );

    test('changes made to an open list before the switch are kept', () {
      final List<dynamic> s = shared();
      final List<dynamic> open = <dynamic>['h'];
      open.addAll(<dynamic>[open, s, s, open, s, 't']);
      expect(
        encode(<dynamic>[
          <dynamic>[open, 'z']
        ]),
        equals('a=h,,$text,$text,,$text,t,z'),
      );
      expect(open[1], same(open));
    });

    test('a date after the switch is serialized on every visit', () {
      final List<dynamic> s = shared();
      final List<dynamic> dated = <dynamic>[s, DateTime.utc(2027)];
      expect(
        encode(<dynamic>[
          <dynamic>[s, s, dated, dated],
          dated,
        ]),
        equals('a=$text,$text,$text,D2027,$text,D2027,$text,D2027'),
      );
    });

    test('depth limits hold for open, cached and new lists', () {
      final List<dynamic> s = shared();
      final List<dynamic> nested = <dynamic>[
        s,
        s,
        <dynamic>[
          s,
          <dynamic>[s]
        ]
      ];
      final List<dynamic> fresh = <dynamic>[
        s,
        s,
        <dynamic>[
          <dynamic>[
            <dynamic>['n']
          ]
        ]
      ];
      for (final List<dynamic> list in <List<dynamic>>[nested, fresh]) {
        expect(
          () => encode(<dynamic>[list], depth: 4),
          throwsA(isA<RangeError>()),
        );
        expect(
          encode(<dynamic>[list], depth: 5),
          equals(encode(<dynamic>[list])),
        );
      }
    });

    test('a repeated element shares its cache with later siblings', () {
      final List<dynamic> s = shared();
      expect(encode(<dynamic>[s, s, s, 'x', s]),
          equals('a=$text,$text,$text,x,$text'));
    });
  });

  group('Stage E3a recheck L1: nullable generic built-in lists', () {
    test('nullable element-type DAGs keep exact output and identity', () {
      dynamic iterDag = <dynamic>['x'];
      dynamic listDag = <dynamic>['x'];
      for (int i = 0; i < 40; i++) {
        iterDag = <Iterable<Object?>?>[iterDag, iterDag];
        listDag = <List<dynamic>?>[listDag, listDag];
      }
      for (final dynamic dag in <dynamic>[iterDag, listDag]) {
        dynamic received;
        final String out = QS.encode(
          {
            'a': [dag]
          },
          EncodeOptions(
            listFormat: ListFormat.comma,
            encodeValuesOnly: true,
            encoder: (final dynamic v,
                {final Encoding? charset, final Format? format}) {
              received = v;
              return '.';
            },
          ),
        );
        expect(out, equals('a=.'));
        expect(identical(received, dag), isTrue);
      }
    });
  });
}
