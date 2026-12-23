import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:qs_dart/qs_dart.dart';
import 'package:test/test.dart';

/// Long enough for a list to be recorded (see `_CommaCache.minWork`).
const int _long = 100;

/// Visits enough for a recorded list to be reused: the first repeat starts the
/// cache afresh, the list is recorded again, and one more walk pays for the
/// check that reuse needs.
const int _visits = 6;

List<dynamic> _makeDag(final int depth, [final dynamic leaf = 'x']) {
  List<dynamic> node = <dynamic>[leaf];
  for (int i = 0; i < depth; i++) {
    node = <dynamic>[node, node];
  }
  return node;
}

class _CountingList<E> extends ListBase<E> {
  _CountingList(this._inner);

  final List<E> _inner;
  int reads = 0;

  @override
  int get length => _inner.length;

  @override
  set length(final int value) => _inner.length = value;

  @override
  E operator [](final int index) {
    reads++;
    return _inner[index];
  }

  @override
  void operator []=(final int index, final E value) => _inner[index] = value;
}

class _MutatingList<E> extends ListBase<E> {
  _MutatingList(this._inner, this._onRead);

  final List<E> _inner;
  final void Function() _onRead;
  bool _ran = false;

  @override
  int get length => _inner.length;

  @override
  set length(final int value) => _inner.length = value;

  @override
  E operator [](final int index) {
    if (!_ran) {
      _ran = true;
      _onRead();
    }
    return _inner[index];
  }

  @override
  void operator []=(final int index, final E value) => _inner[index] = value;
}

class _MutatingToString {
  _MutatingToString(this._onToString);

  final void Function() _onToString;

  @override
  String toString() {
    _onToString();
    return 'tok';
  }
}

class _SpoofingUnmodifiableListView<E> extends UnmodifiableListView<E> {
  _SpoofingUnmodifiableListView(super.source, this._onRuntimeType);

  final void Function() _onRuntimeType;
  int runtimeTypeReads = 0;

  @override
  Type get runtimeType {
    runtimeTypeReads++;
    _onRuntimeType();
    return <dynamic>[].runtimeType;
  }
}

void main() {
  group('Stage E DART-M13: COMMA shared-sublist preprocessing', () {
    test('clean shared DAG preserves identity', () {
      // stage_e_comma_sharing_test.dart counts the reads. Deeper lists here
      // would never finish if nothing was reused.
      final List<dynamic> dag = _makeDag(18);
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

      // Typed List<Object> and fixed-length List.filled DAGs do too.
      List<Object> objDag = List<Object>.filled(1, 'x');
      for (int i = 0; i < 18; i++) {
        objDag = List<Object>.filled(2, objDag);
      }
      received = null;
      final String outObj = QS.encode(
        {
          'a': [objDag]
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
      expect(outObj, equals('a=.'));
      expect(identical(received, objDag), isTrue);
    });

    test('wide shared child and equal non-identical lists preserve identity',
        () {
      final List<dynamic> child = List<dynamic>.filled(40, 'x');
      final List<dynamic> wide = List<dynamic>.filled(40, child);
      final String expected =
          'a=${List<String>.filled(40, List<String>.filled(40, 'x').join('%2C')).join(',')}';
      expect(
        QS.encode(
          {'a': wide},
          const EncodeOptions(
            listFormat: ListFormat.comma,
            encodeValuesOnly: true,
          ),
        ),
        equals(expected),
      );

      final List<dynamic> e1 = <dynamic>['x', 'y'];
      final List<dynamic> e2 = <dynamic>['x', 'y'];
      final List<dynamic> seen = <dynamic>[];
      final String outEq = QS.encode(
        {
          'a': [e1, e2]
        },
        EncodeOptions(
          listFormat: ListFormat.comma,
          encodeValuesOnly: true,
          encoder: (final dynamic v,
              {final Encoding? charset, final Format? format}) {
            seen.add(v);
            return '.';
          },
        ),
      );
      expect(outEq, equals('a=.,.'));
      expect(identical(seen[0], e1), isTrue);
      expect(identical(seen[1], e2), isTrue);
      expect(identical(seen[0], seen[1]), isFalse);
    });

    test('depth limits are enforced identically on cached clean subgraphs', () {
      // The shallow uses come often enough for [bigLeaf] to be reused.
      final List<dynamic> bigLeaf = List<dynamic>.filled(_long, 'k');
      final List<dynamic> shallowThenDeep = <dynamic>[
        for (int i = 0; i < _visits; i++) <dynamic>[bigLeaf],
        <dynamic>[
          <dynamic>[
            <dynamic>[bigLeaf],
          ],
        ],
      ];
      final List<dynamic> deepThenShallow = <dynamic>[
        <dynamic>[
          <dynamic>[
            <dynamic>[bigLeaf],
          ],
        ],
        for (int i = 0; i < _visits; i++) <dynamic>[bigLeaf],
      ];

      // Exact boundary: depth 5 throws, depth 6 succeeds for both orderings.
      for (final List<dynamic> input in [shallowThenDeep, deepThenShallow]) {
        expect(
          () => QS.encode(
            {
              'a': [input]
            },
            const EncodeOptions(listFormat: ListFormat.comma, depth: 5),
          ),
          throwsRangeError,
        );
        final String ok = QS.encode(
          {
            'a': [input]
          },
          const EncodeOptions(listFormat: ListFormat.comma, depth: 6),
        );
        expect(ok, startsWith('a=k%2Ck'));
      }

      // Empty lists do NOT contribute extra non-empty depth.
      final List<dynamic> manyEmpties =
          List<dynamic>.generate(_long, (_) => <dynamic>[]);
      final List<dynamic> emptyNested = <dynamic>[
        for (int i = 0; i < _visits; i++) <dynamic>[manyEmpties],
        <dynamic>[
          <dynamic>[
            <dynamic>[manyEmpties],
          ],
        ],
      ];
      expect(
        () => QS.encode(
          {
            'a': [emptyNested]
          },
          const EncodeOptions(listFormat: ListFormat.comma, depth: 5),
        ),
        throwsRangeError,
      );
      expect(
        QS.encode(
          {
            'a': [emptyNested]
          },
          const EncodeOptions(listFormat: ListFormat.comma, depth: 6),
        ),
        startsWith('a=%2C'),
      );

      // Reused top-level shared element at depth boundary.
      final List<dynamic> bigChain = <dynamic>[
        <dynamic>[bigLeaf],
      ];
      expect(
        () => QS.encode(
          {'a': List<dynamic>.filled(_visits, bigChain)},
          const EncodeOptions(listFormat: ListFormat.comma, depth: 3),
        ),
        throwsRangeError,
      );
      expect(
        QS.encode(
          {'a': List<dynamic>.filled(_visits, bigChain)},
          const EncodeOptions(listFormat: ListFormat.comma, depth: 4),
        ),
        contains(','),
      );

      // Depth vs cycle interaction: non-empty cycle still checked at entry depth.
      final List<dynamic> cyc = <dynamic>['x'];
      cyc.add(cyc);
      expect(
        () => QS.encode(
          {
            'a': [cyc]
          },
          const EncodeOptions(listFormat: ListFormat.comma, depth: 1),
        ),
        throwsRangeError,
      );
      expect(
        QS.encode(
          {
            'a': [cyc]
          },
          const EncodeOptions(
            listFormat: ListFormat.comma,
            depth: 2,
            encodeValuesOnly: true,
          ),
        ),
        equals('a=x%2C'),
      );
    });

    test('shared subgraph with DateTime invokes callback per logical visit',
        () {
      final DateTime d = DateTime.utc(2026, 1, 1);
      final List<dynamic> dag = _makeDag(6, d); // 2^6 = 64
      int calls = 0;
      final String out = QS.encode(
        {
          'a': [dag]
        },
        EncodeOptions(
          listFormat: ListFormat.comma,
          encodeValuesOnly: true,
          serializeDate: (_) => 'D${++calls}',
          encoder: (final dynamic _,
                  {final Encoding? charset, final Format? format}) =>
              '.',
        ),
      );
      expect(out, equals('a=.'));
      expect(calls, equals(64));
    });

    test(
        'Astra counterexample: mutating sibling invalidates cache (small & reused)',
        () {
      final DateTime d1 = DateTime.utc(2026, 1, 1);
      final DateTime d2 = DateTime.utc(2027, 1, 1);

      // Empty s (< threshold)
      for (final bool nested in [false, true]) {
        final List<dynamic> s = <dynamic>[];
        final List<int> years = <int>[];
        final String out = QS.encode(
          {
            'a': nested
                ? [
                    s,
                    [d1],
                    s
                  ]
                : [s, d1, s]
          },
          EncodeOptions(
            listFormat: ListFormat.comma,
            encodeValuesOnly: true,
            serializeDate: (final DateTime dt) {
              years.add(dt.year);
              if (years.length == 1) s.add(d2);
              return 'T${years.length}';
            },
          ),
        );
        expect(years, equals([2026, 2027]));
        expect(out, equals('a=,T1,T2'));
      }

      // A long s, reused before the date is reached.
      final List<dynamic> bigS =
          List<dynamic>.filled(_long, 'k', growable: true);
      final List<int> bigYears = <int>[];
      final String bigOut = QS.encode(
        {
          'a': [
            <dynamic>[...List<dynamic>.filled(_visits, bigS), d1, bigS],
          ],
        },
        EncodeOptions(
          listFormat: ListFormat.comma,
          encodeValuesOnly: true,
          serializeDate: (final DateTime dt) {
            bigYears.add(dt.year);
            if (bigYears.length == 1) bigS.add(d2);
            return 'C${bigYears.length}';
          },
        ),
      );
      expect(bigYears, equals([2026, 2027]));
      expect(bigOut,
          endsWith('C1%2C${List<String>.filled(_long, 'k').join('%2C')}%2CC2'));
    });

    test(
        'callback mutations: remove, replace, cycle, deepen, ancestor, throw, reentrant, custom encoder, custom toString',
        () {
      final DateTime d1 = DateTime.utc(2026, 1, 1);
      final DateTime d2 = DateTime.utc(2027, 1, 1);

      // 1. Remove element from reused sibling
      final List<dynamic> sRm =
          List<dynamic>.filled(_long, 'a', growable: true);
      final String outRm = QS.encode(
        {
          'a': [...List<dynamic>.filled(_visits, sRm), d1, sRm]
        },
        EncodeOptions(
          listFormat: ListFormat.comma,
          encodeValuesOnly: true,
          serializeDate: (_) {
            sRm.removeLast();
            return 'R';
          },
        ),
      );
      expect(
        outRm,
        equals(
          'a=${List<String>.filled(_visits, List<String>.filled(_long, 'a').join('%2C')).join(',')},R,${List<String>.filled(_long - 1, 'a').join('%2C')}',
        ),
      );

      // 2. Replace nested container with date-holding list
      final List<dynamic> sRep = List<dynamic>.generate(
        _long,
        (final int i) => i == 0 ? <dynamic>['clean'] : 'k',
      );
      int repCalls = 0;
      final String outRep = QS.encode(
        {
          'a': [
            <dynamic>[...List<dynamic>.filled(_visits, sRep), d1, sRep],
          ],
        },
        EncodeOptions(
          listFormat: ListFormat.comma,
          encodeValuesOnly: true,
          serializeDate: (_) {
            repCalls++;
            if (repCalls == 1) sRep[0] = <dynamic>[d2];
            return 'P$repCalls';
          },
        ),
      );
      expect(repCalls, equals(2));
      expect(outRep, contains('P1%2CP2'));

      // 3. Introduce a cycle into reused sibling (already rendered: a cycle
      // added to a list that is still to be rendered never ends)
      final List<dynamic> sCyc =
          List<dynamic>.filled(_long, 'x', growable: true);
      final String outCyc = QS.encode(
        {
          'a': [...List<dynamic>.filled(_visits, sCyc), d1, sCyc],
        },
        EncodeOptions(
          listFormat: ListFormat.comma,
          encodeValuesOnly: true,
          serializeDate: (_) {
            sCyc.add(sCyc);
            return 'Y';
          },
        ),
      );
      expect(outCyc, endsWith('x%2C'));

      // 4. Deepen previously reused sibling past depth limit
      final List<dynamic> sDeep =
          List<dynamic>.filled(_long, 'x', growable: true);
      expect(
        () => QS.encode(
          {
            'a': [
              <dynamic>[...List<dynamic>.filled(_visits, sDeep), d1, sDeep],
            ],
          },
          EncodeOptions(
            listFormat: ListFormat.comma,
            depth: 4,
            serializeDate: (_) {
              sDeep.add(<dynamic>[
                <dynamic>[
                  <dynamic>['too_deep'],
                ],
              ]);
              return 'D';
            },
          ),
        ),
        throwsRangeError,
      );

      // 5. Mutate active ancestor element (preserves Dart's post-callback copy semantics)
      final List<dynamic> anc = <dynamic>['orig', d1, 'tail'];
      final String outAnc = QS.encode(
        {
          'a': [anc]
        },
        EncodeOptions(
          listFormat: ListFormat.comma,
          encodeValuesOnly: true,
          serializeDate: (_) {
            anc[0] = 'MUTATED';
            return 'A';
          },
        ),
      );
      expect(outAnc, equals('a=MUTATED%2CA%2Ctail'));

      // 6. Exception propagates cleanly
      expect(
        () => QS.encode(
          {
            'a': [
              <dynamic>[d1]
            ]
          },
          EncodeOptions(
            listFormat: ListFormat.comma,
            serializeDate: (_) => throw StateError('boom'),
          ),
        ),
        throwsStateError,
      );

      // 7. Re-entrant QS.encode inside serializeDate has isolated cache
      final List<dynamic> innerDag = _makeDag(18);
      String? innerOut;
      final String outerOut = QS.encode(
        {
          'a': [
            <dynamic>[d1]
          ]
        },
        EncodeOptions(
          listFormat: ListFormat.comma,
          encodeValuesOnly: true,
          serializeDate: (_) {
            innerOut = QS.encode(
              {
                'b': [innerDag]
              },
              EncodeOptions(
                listFormat: ListFormat.comma,
                encodeValuesOnly: true,
                encoder: (final dynamic _,
                        {final Encoding? charset, final Format? format}) =>
                    'N',
              ),
            );
            return 'OUTER';
          },
        ),
      );
      expect(outerOut, equals('a=OUTER'));
      expect(innerOut, equals('b=N'));

      // 8. Custom encoder mutating a sibling in Dart's interleaved outer loop,
      // where the elements share no cache
      final List<dynamic> sEnc =
          List<dynamic>.filled(_long, 'k', growable: true);
      int encDateCalls = 0;
      bool encMutated = false;
      final List<dynamic> encSeen = <dynamic>[];
      QS.encode(
        {
          'a': [sEnc, 'trigger', sEnc]
        },
        EncodeOptions(
          listFormat: ListFormat.comma,
          encodeValuesOnly: true,
          serializeDate: (_) => 'ED${++encDateCalls}',
          encoder: (final dynamic v,
              {final Encoding? charset, final Format? format}) {
            encSeen.add(v);
            if (!encMutated && v == 'trigger') {
              encMutated = true;
              sEnc.add(d2);
            }
            return '.';
          },
        ),
      );
      expect(encDateCalls, equals(1));
      expect((encSeen[2] as List<dynamic>).last, equals('ED1'));

      // 9. Custom toString() mutating reused sibling in default _joinedText outer
      // loop
      final List<dynamic> sStr =
          List<dynamic>.filled(_long, 'k', growable: true);
      int strDateCalls = 0;
      bool strMutated = false;
      final _MutatingToString mutObj = _MutatingToString(() {
        if (!strMutated) {
          strMutated = true;
          sStr.add(d2);
        }
      });
      final String outStr = QS.encode(
        {
          'a': [...List<dynamic>.filled(_visits, sStr), mutObj, sStr]
        },
        EncodeOptions(
          listFormat: ListFormat.comma,
          encodeValuesOnly: true,
          serializeDate: (_) => 'SD${++strDateCalls}',
        ),
      );
      expect(strDateCalls, equals(1));
      expect(outStr, endsWith('%2CSD1'));
    });

    test(
        'custom List, UnmodifiableListView, Set, Uint8List, lazy Iterable, and ByteBuffer preserve exact semantics',
        () {
      // Custom ListBase is never cached and taints parent.
      final _CountingList<dynamic> cl =
          _CountingList<dynamic>(List<dynamic>.filled(_long, 'x'));
      final List<dynamic> parent = <dynamic>[cl];
      QS.encode(
        {'a': List<dynamic>.filled(_visits, parent)},
        EncodeOptions(
          listFormat: ListFormat.comma,
          encodeValuesOnly: true,
          encoder: (final dynamic _,
                  {final Encoding? charset, final Format? format}) =>
              '.',
        ),
      );
      expect(cl.reads, greaterThanOrEqualTo(_visits * _long));

      // UnmodifiableListView wrapping custom list is never cached.
      final _CountingList<dynamic> wrapped =
          _CountingList<dynamic>(List<dynamic>.filled(_long, 'x'));
      final UnmodifiableListView<dynamic> view =
          UnmodifiableListView<dynamic>(wrapped);
      QS.encode(
        {'a': List<dynamic>.filled(_visits, view)},
        EncodeOptions(
          listFormat: ListFormat.comma,
          encodeValuesOnly: true,
          encoder: (final dynamic _,
                  {final Encoding? charset, final Format? format}) =>
              '.',
        ),
      );
      expect(wrapped.reads, greaterThanOrEqualTo(_visits * _long));

      // Mutating custom List invalidates previously reused sibling without
      // serializeDate.
      final DateTime d2 = DateTime.utc(2027, 1, 1);
      final List<dynamic> sib =
          List<dynamic>.filled(_long, 'k', growable: true);
      final _MutatingList<dynamic> mutList =
          _MutatingList<dynamic>(<dynamic>['m'], () => sib.add(d2));
      int mutCalls = 0;
      final String outMut = QS.encode(
        {
          'a': [
            <dynamic>[...List<dynamic>.filled(_visits, sib), mutList, sib],
          ],
        },
        EncodeOptions(
          listFormat: ListFormat.comma,
          encodeValuesOnly: true,
          serializeDate: (_) => 'M${++mutCalls}',
        ),
      );
      expect(mutCalls, equals(1));
      expect(outMut, endsWith('%2CM1'));

      // Lazy sync* Iterable runs on every visit.
      int yields = 0;
      Iterable<dynamic> gen() sync* {
        yields++;
        yield 'x';
        yields++;
        yield 'y';
      }

      final Iterable<dynamic> lazy = gen();
      QS.encode(
        {
          'a': [lazy, lazy]
        },
        EncodeOptions(
          listFormat: ListFormat.comma,
          encodeValuesOnly: true,
          encoder: (final dynamic _,
                  {final Encoding? charset, final Format? format}) =>
              '.',
        ),
      );
      expect(yields, equals(4));

      // Set and ByteBuffer work cleanly alongside recorded lists.
      final Set<dynamic> s = <dynamic>{'x', 'y'};
      final ByteBuffer buf = Uint8List.fromList(utf8.encode('hi')).buffer;
      final List<dynamic> bufList = List<dynamic>.filled(_long, buf);
      expect(
        QS.encode(
          {
            'a': [s, bufList, bufList]
          },
          const EncodeOptions(
            listFormat: ListFormat.comma,
            encodeValuesOnly: true,
          ),
        ),
        startsWith('a=x%2Cy,hi%2Chi'),
      );
    });

    test('indirect cycles and deep narrow chains stay iterative', () {
      final List<dynamic> ca = <dynamic>['a'];
      final List<dynamic> cb = <dynamic>['b'];
      ca.add(cb);
      cb.add(ca);
      expect(
        QS.encode(
          {
            'a': [ca, ca]
          },
          const EncodeOptions(
            listFormat: ListFormat.comma,
            encodeValuesOnly: true,
          ),
        ),
        equals('a=a%2Cb%2C,a%2Cb%2C'),
      );

      List<dynamic> deep = <dynamic>['z'];
      for (int i = 0; i < 3000; i++) {
        deep = <dynamic>[deep];
      }
      expect(
        QS.encode(
          {
            'a': [deep]
          },
          const EncodeOptions(
            listFormat: ListFormat.comma,
            encodeValuesOnly: true,
          ),
        ),
        equals('a=z'),
      );

      // UnmodifiableListView overriding runtimeType must be rejected BEFORE runtimeType is read!
      final List<dynamic> sibSpoof =
          List<dynamic>.filled(_long, 'k', growable: true);
      final DateTime dSpoof = DateTime.utc(2027, 1, 1);
      final _SpoofingUnmodifiableListView<dynamic> spoofer =
          _SpoofingUnmodifiableListView<dynamic>(
        <dynamic>['m'],
        () => sibSpoof.add(dSpoof),
      );
      final String outSpoof = QS.encode(
        {
          'a': [
            ...List<dynamic>.filled(_visits, sibSpoof),
            spoofer,
            sibSpoof,
          ]
        },
        const EncodeOptions(
          listFormat: ListFormat.comma,
          encodeValuesOnly: true,
        ),
      );
      expect(spoofer.runtimeTypeReads, equals(0));
      expect(outSpoof, isNot(contains('2027')));

      // Multiple DAG elements under custom encoder still memoize each DAG internally
      // while observing mutations performed by the custom encoder between elements!
      final List<dynamic> dagA = _makeDag(18);
      final List<dynamic> sibEnc =
          List<dynamic>.filled(_long, 's', growable: true);
      int encSteps = 0;
      final List<dynamic> seenEnc = <dynamic>[];
      final String outMultiEnc = QS.encode(
        {
          'a': [dagA, sibEnc, sibEnc]
        },
        EncodeOptions(
          listFormat: ListFormat.comma,
          encodeValuesOnly: true,
          serializeDate: (_) => 'E_DATE',
          encoder: (final dynamic v,
              {final Encoding? charset, final Format? format}) {
            seenEnc.add(v);
            encSteps++;
            if (encSteps == 2) {
              sibEnc.add(dSpoof);
            }
            return '.';
          },
        ),
      );
      expect(outMultiEnc, equals('a=.,.,.'));
      expect(identical(seenEnc[0], dagA), isTrue);
      expect(identical(seenEnc[1], sibEnc), isTrue);
      expect(identical(seenEnc[2], sibEnc), isFalse);
      expect((seenEnc[2] as List<dynamic>).last, equals('E_DATE'));

      // Reuse after the cache has started:
      // 1) Reused child depth-boundary enforcement
      final List<dynamic> cachedLeaf = List<dynamic>.filled(_long, 'k');
      final List<dynamic> cachedShallowThenDeep = <dynamic>[
        for (int i = 0; i < _visits; i++) <dynamic>[cachedLeaf],
        <dynamic>[
          <dynamic>[
            <dynamic>[cachedLeaf],
          ],
        ],
      ];
      expect(
        () => QS.encode(
          {
            'a': [cachedShallowThenDeep]
          },
          const EncodeOptions(listFormat: ListFormat.comma, depth: 5),
        ),
        throwsRangeError,
      );

      // 2) Reused child with an element that runs code when rendered: it runs at
      // every use
      int nonInertStrCalls = 0;
      final List<dynamic> nonInertLeaf = List<dynamic>.filled(
        _long,
        'x',
        growable: true,
      )..add(_MutatingToString(() => nonInertStrCalls++));
      final String outNonInert = QS.encode(
        {
          'a': [
            <dynamic>[
              ...List<dynamic>.filled(_visits, nonInertLeaf),
              <dynamic>[nonInertLeaf],
            ],
          ],
        },
        const EncodeOptions(
          listFormat: ListFormat.comma,
          encodeValuesOnly: true,
        ),
      );
      expect(outNonInert, contains('tok'));
      expect(nonInertStrCalls, equals(_visits + 1));

      // 3) Nested untrusted custom list met after reuse invalidates the cache
      final List<dynamic> cachedBeforeMut =
          List<dynamic>.filled(_long, 'k', growable: true);
      final _MutatingList<dynamic> nestedMut = _MutatingList<dynamic>(
        <dynamic>['m'],
        () => cachedBeforeMut.add(dSpoof),
      );
      final String outNestedMut = QS.encode(
        {
          'a': [
            <dynamic>[
              ...List<dynamic>.filled(_visits, cachedBeforeMut),
              nestedMut,
              cachedBeforeMut,
            ],
          ],
        },
        const EncodeOptions(
          listFormat: ListFormat.comma,
          encodeValuesOnly: true,
        ),
      );
      expect(outNestedMut, endsWith('2027-01-01T00%3A00%3A00.000Z'));

      // 4) Default ISO-8601 serialization without custom serializeDate (top-level and nested)
      final String outDefaultDates = QS.encode(
        {
          'a': [
            DateTime.utc(2026, 1, 1),
            <dynamic>[DateTime.utc(2026, 1, 2)],
          ],
        },
        const EncodeOptions(
          listFormat: ListFormat.comma,
          encodeValuesOnly: true,
        ),
      );
      expect(
        outDefaultDates,
        equals('a=2026-01-01T00%3A00%3A00.000Z,2026-01-02T00%3A00%3A00.000Z'),
      );
    });
  });
}
