import 'dart:collection' show LinkedHashMap;

import 'package:qs_dart/src/models/sparse_list.dart';
import 'package:qs_dart/src/models/undefined.dart';
import 'package:qs_dart/src/utils.dart';
import 'package:test/test.dart';

void main() {
  group('Stage D3 (DART-M1): _compactForSet copy-on-write ownership', () {
    test('does not mutate caller-owned mutable parent map with dirty child',
        () {
      final List<dynamic> inner = <dynamic>[const Undefined(), 1];
      final Map<String, dynamic> outer = <String, dynamic>{'d': inner};

      final dynamic merged = Utils.merge(<dynamic>{outer}, <dynamic>[]);
      expect(merged, isA<Set<dynamic>>());
      final Map<dynamic, dynamic> result =
          (merged as Set<dynamic>).single as Map<dynamic, dynamic>;

      expect(
          result,
          equals(<String, dynamic>{
            'd': <dynamic>[1]
          }));
      expect(identical(result, outer), isFalse);
      expect(identical(result['d'], inner), isFalse);

      // Caller-owned containers remain completely untouched.
      expect(identical(outer['d'], inner), isTrue);
      expect(inner, hasLength(2));
      expect(inner[0], isA<Undefined>());
      expect(inner[1], equals(1));
    });

    test('handles Map.unmodifiable parent with nested Undefined without throw',
        () {
      final List<dynamic> inner = <dynamic>[const Undefined(), 'ok'];
      final Map<String, dynamic> outer =
          Map<String, dynamic>.unmodifiable(<String, dynamic>{'d': inner});

      final dynamic merged = Utils.merge(<dynamic>{outer}, <dynamic>[]);
      final Map<dynamic, dynamic> result =
          (merged as Set<dynamic>).single as Map<dynamic, dynamic>;

      expect(
          result,
          equals(<String, dynamic>{
            'd': <dynamic>['ok']
          }));
      expect(identical(result, outer), isFalse);
      expect(inner[0], isA<Undefined>());
    });

    test(
        'handles deep unmodifiable Map and List ancestor chain without throwing',
        () {
      final List<dynamic> leaf = <dynamic>[const Undefined(), 'leaf'];
      final Map<String, dynamic> level2 =
          Map<String, dynamic>.unmodifiable(<String, dynamic>{'leaf': leaf});
      final List<dynamic> level1 =
          List<dynamic>.unmodifiable(<dynamic>['head', level2]);
      final Map<String, dynamic> root = Map<String, dynamic>.unmodifiable(
          <String, dynamic>{'branch': level1});

      final dynamic merged = Utils.merge(<dynamic>{root}, <dynamic>[]);
      final Map<dynamic, dynamic> result =
          (merged as Set<dynamic>).single as Map<dynamic, dynamic>;

      expect(
        result,
        equals(<String, dynamic>{
          'branch': <dynamic>[
            'head',
            <String, dynamic>{
              'leaf': <dynamic>['leaf'],
            },
          ],
        }),
      );
      expect(identical(result, root), isFalse);
      expect(leaf, hasLength(2));
      expect(leaf[0], isA<Undefined>());
    });

    test('handles fixed-length List containing Undefined without throwing', () {
      final List<dynamic> fixed =
          List<dynamic>.filled(3, const Undefined(), growable: false);
      fixed[1] = 'kept';

      final dynamic merged = Utils.merge(<dynamic>{fixed}, <dynamic>[]);
      final List<dynamic> result =
          (merged as Set<dynamic>).single as List<dynamic>;

      expect(result, equals(<dynamic>['kept']));
      expect(identical(result, fixed), isFalse);
      expect(fixed[0], isA<Undefined>());
      expect(fixed[2], isA<Undefined>());
    });

    test('preserves exact identity of clean containers and clean siblings', () {
      final Map<String, dynamic> cleanSibling =
          Map<String, dynamic>.unmodifiable(<String, dynamic>{'k': 'v'});
      final Map<String, dynamic> cleanRoot = <String, dynamic>{'a': 1};
      cleanRoot['self'] = cleanRoot;

      final List<dynamic> dirtyChild = <dynamic>[const Undefined(), 2];
      final Map<String, dynamic> mixedRoot = <String, dynamic>{
        'clean': cleanSibling,
        'dirty': dirtyChild,
      };

      final Set<dynamic> out =
          Utils.merge(<dynamic>{cleanRoot, mixedRoot}, <dynamic>[])
              as Set<dynamic>;
      final List<dynamic> items = out.toList();

      expect(identical(items[0], cleanRoot), isTrue);
      final Map<dynamic, dynamic> mixedOut = items[1] as Map<dynamic, dynamic>;
      expect(identical(mixedOut, mixedRoot), isFalse);
      expect(identical(mixedOut['clean'], cleanSibling), isTrue);
      expect(mixedOut['dirty'], equals(<dynamic>[2]));
      expect(dirtyChild[0], isA<Undefined>());
    });

    test('preserves shared alias identity within and across Set elements', () {
      final List<dynamic> sharedDirty = <dynamic>[const Undefined(), 'shared'];
      final Map<String, dynamic> el1 = <String, dynamic>{
        'a': sharedDirty,
        'b': sharedDirty,
      };
      final Map<String, dynamic> el2 = <String, dynamic>{
        'c': sharedDirty,
      };

      final Set<dynamic> out =
          Utils.merge(<dynamic>{el1, el2}, <dynamic>[]) as Set<dynamic>;
      final List<dynamic> items = out.toList();
      final Map<dynamic, dynamic> out1 = items[0] as Map<dynamic, dynamic>;
      final Map<dynamic, dynamic> out2 = items[1] as Map<dynamic, dynamic>;

      expect(out1['a'], equals(<dynamic>['shared']));
      expect(identical(out1['a'], out1['b']), isTrue);
      expect(identical(out1['a'], out2['c']), isTrue);
      expect(identical(out1['a'], sharedDirty), isFalse);
      expect(sharedDirty, hasLength(2));
      expect(sharedDirty[0], isA<Undefined>());
    });

    test('preserves cycles without mutating caller cyclic graphs', () {
      final Map<String, dynamic> a = <String, dynamic>{};
      final Map<String, dynamic> b = <String, dynamic>{
        'a': a,
        'hole': const Undefined(),
        'keep': 'yes',
      };
      a['b'] = b;

      final List<dynamic> listCycle = <dynamic>[];
      listCycle
        ..add(listCycle)
        ..add(const Undefined())
        ..add('tail');

      final Set<dynamic> out =
          Utils.merge(<dynamic>{a, listCycle}, <dynamic>[]) as Set<dynamic>;
      final List<dynamic> items = out.toList();
      final Map<dynamic, dynamic> aOut = items[0] as Map<dynamic, dynamic>;
      final Map<dynamic, dynamic> bOut = aOut['b'] as Map<dynamic, dynamic>;
      final List<dynamic> lOut = items[1] as List<dynamic>;

      expect(identical(aOut, a), isFalse);
      expect(identical(bOut, b), isFalse);
      expect(identical(bOut['a'], aOut), isTrue);
      expect(bOut.containsKey('hole'), isFalse);
      expect(bOut['keep'], equals('yes'));

      expect(b['hole'], isA<Undefined>());
      expect(identical(a['b'], b), isTrue);

      expect(identical(lOut, listCycle), isFalse);
      expect(lOut, hasLength(2));
      expect(identical(lOut[0], lOut), isTrue);
      expect(lOut[1], equals('tail'));
      expect(listCycle, hasLength(3));
      expect(listCycle[1], isA<Undefined>());
    });

    test(
        'materializes cyclic and nested SparseList without mutating caller containers',
        () {
      final SparseList sparse = SparseList(20);
      Utils.markConflict(sparse, BigInt.from(19));
      final Map<String, dynamic> holder = <String, dynamic>{'s': sparse};
      sparse.put(5, holder);
      sparse.put(15, <dynamic>[const Undefined(), 'nested']);

      final Map<String, dynamic> unmodParent =
          Map<String, dynamic>.unmodifiable(<String, dynamic>{'h': holder});

      final Set<dynamic> out =
          Utils.merge(<dynamic>{unmodParent}, <dynamic>[]) as Set<dynamic>;
      final Map<dynamic, dynamic> outParent =
          out.single as Map<dynamic, dynamic>;
      final Map<dynamic, dynamic> outHolder =
          outParent['h'] as Map<dynamic, dynamic>;
      final List<dynamic> outList = outHolder['s'] as List<dynamic>;

      expect(outList, isNot(isA<SparseList>()));
      expect(Utils.isConflict(outList), isTrue);
      expect(outList, hasLength(2));
      expect(identical(outList[0], outHolder), isTrue);
      expect(outList[1], equals(<dynamic>['nested']));

      // Original caller containers stay completely unmutated.
      expect(identical(holder['s'], sparse), isTrue);
      expect((sparse[15] as List<dynamic>)[0], isA<Undefined>());
    });

    test('preserves pure-identity map keys and overflow metadata on COW copy',
        () {
      final Map<String, dynamic> rawId =
          LinkedHashMap<String, dynamic>.identity();
      final Map<String, dynamic> idMap =
          Utils.copyInputValue(rawId, Map<Object, Object>.identity())
              as Map<String, dynamic>;
      final String kGen = BigInt.parse('9007199254740992').toString();
      final String kExp = String.fromCharCodes(kGen.codeUnits);
      final String keepKey = identical(kGen, kExp) ? 'keep' : kExp;
      idMap[kGen] = const Undefined();
      idMap[keepKey] = 'explicit';
      Utils.markOverflowBigInt(
        idMap,
        BigInt.parse('9007199254740992'),
        generatedIndices: <BigInt>{BigInt.parse('9007199254740992')},
        generatedKeyRefs: Set<String>.identity()..add(kGen),
      );

      final Set<dynamic> out =
          Utils.merge(<dynamic>{idMap}, <dynamic>[]) as Set<dynamic>;
      final Map<dynamic, dynamic> copy = out.single as Map<dynamic, dynamic>;

      expect(identical(copy, idMap), isFalse);
      expect(Utils.isOverflow(copy), isTrue);
      expect(Utils.getOverflowGeneratedIndices(copy), isNull);
      expect(Utils.getOverflowGeneratedKeyRefs(copy), isNull);
      expect(copy[keepKey], equals('explicit'));

      // Original map and its metadata remain untouched.
      expect(idMap[kGen], isA<Undefined>());
      expect(
        Utils.getOverflowGeneratedIndices(idMap),
        equals(<BigInt>{BigInt.parse('9007199254740992')}),
      );
    });

    test('preserves B1b nested Set positional merge without mutating caller',
        () {
      final Map<String, dynamic> m0 = <String, dynamic>{'left': 0};
      final Map<String, dynamic> m1 = <String, dynamic>{'left': 1};
      final List<dynamic> callerRow = <dynamic>[const Undefined(), m0, m1];
      final Set<dynamic> target = <dynamic>{callerRow};
      final List<dynamic> source = <dynamic>[
        <dynamic>[
          const Undefined(),
          const Undefined(),
          <String, dynamic>{'right': 1},
        ],
      ];

      final Set<dynamic> merged = Utils.merge(target, source) as Set<dynamic>;
      expect(
        merged.toList(),
        equals(<dynamic>[
          <dynamic>[
            <String, dynamic>{'left': 0},
            <String, dynamic>{'left': 1, 'right': 1},
          ],
        ]),
      );
      expect(callerRow, hasLength(3));
      expect(callerRow[0], isA<Undefined>());
      expect(m1, equals(<String, dynamic>{'left': 1}));
    });

    test('scales linearly across deep chains and shared DAGs without overflow',
        () {
      // Deep chain of 1,500 nested maps terminating in a dirty list.
      Map<String, dynamic> deep = <String, dynamic>{
        'leaf': <dynamic>[const Undefined(), 'ok'],
      };
      for (int i = 0; i < 1500; i++) {
        deep = <String, dynamic>{'n': deep};
      }

      final Set<dynamic> deepOut =
          Utils.merge(<dynamic>{deep}, <dynamic>[]) as Set<dynamic>;
      Map<dynamic, dynamic> cur = deepOut.single as Map<dynamic, dynamic>;
      Map<dynamic, dynamic> orig = deep;
      for (int i = 0; i < 1500; i++) {
        expect(identical(cur, orig), isFalse);
        cur = cur['n'] as Map<dynamic, dynamic>;
        orig = orig['n'] as Map<dynamic, dynamic>;
      }
      expect(cur['leaf'], equals(<dynamic>['ok']));
      expect((orig['leaf'] as List<dynamic>)[0], isA<Undefined>());

      // Shared large clean subgraph referenced by 500 Set elements stays linear.
      final Map<String, dynamic> bigClean = <String, dynamic>{
        for (int i = 0; i < 500; i++) 'k$i': i,
      };
      final Set<dynamic> wideSet = <dynamic>{
        for (int i = 0; i < 500; i++) <String, dynamic>{'shared': bigClean},
      };
      Utils.debugDecodeWork = 0;
      final Set<dynamic> wideOut =
          Utils.merge(wideSet, <dynamic>[]) as Set<dynamic>;
      expect(wideOut, hasLength(500));
      // 500 outer maps + 1 visit of 500-entry bigClean << 250,000 quadratic bound.
      expect(Utils.debugDecodeWork, lessThan(5000));
    });

    test(
        'sibling nested Set merges share one COW copy and scale linearly (Astra M1)',
        () {
      const int k = 512;
      final List<dynamic> sharedDirtyLeaf = <dynamic>[
        const Undefined(),
        ...List<int>.filled(k, 1),
      ];
      final Map<String, dynamic> sharedParent = <String, dynamic>{
        'x': sharedDirtyLeaf,
      };
      final Set<dynamic> nestedTarget = <dynamic>{
        for (int i = 0; i < k; i++) <dynamic>{sharedParent},
      };
      Utils.debugDecodeWork = 0;
      final Set<dynamic> nestedOut = Utils.merge(
        nestedTarget,
        List<List<dynamic>>.generate(k, (_) => <dynamic>[]),
      ) as Set<dynamic>;
      final int dirtyNestedWork = Utils.debugDecodeWork;
      final Set<Object> distinctLists = Set<Object>.identity()
        ..addAll(
          nestedOut.map<Object>(
            (final dynamic s) => ((s as Set<dynamic>).single
                as Map<dynamic, dynamic>)['x'] as Object,
          ),
        );
      expect(distinctLists, hasLength(1));
      expect(
        identical(
          (nestedOut.first as Set<dynamic>).single,
          (nestedOut.last as Set<dynamic>).single,
        ),
        isTrue,
      );
      expect(identical(sharedParent['x'], sharedDirtyLeaf), isTrue);
      expect(sharedDirtyLeaf[0], isA<Undefined>());
      // Linear in k (vs ~527k quadratic when caches were per-frame).
      expect(dirtyNestedWork, lessThan(k * 10));

      // Sibling nested Set merges sharing a clean list keep exact identity
      // and linear work.
      final List<int> sharedCleanLeaf = List<int>.filled(k, 1);
      final Set<dynamic> cleanNestedTarget = <dynamic>{
        for (int i = 0; i < k; i++) <dynamic>{sharedCleanLeaf},
      };
      Utils.debugDecodeWork = 0;
      final Set<dynamic> cleanNestedOut = Utils.merge(
        cleanNestedTarget,
        List<List<dynamic>>.generate(k, (_) => <dynamic>[]),
      ) as Set<dynamic>;
      final int cleanNestedWork = Utils.debugDecodeWork;
      expect(
        identical(
          (cleanNestedOut.first as Set<dynamic>).single,
          sharedCleanLeaf,
        ),
        isTrue,
      );
      expect(cleanNestedWork, lessThan(k * 6));
    });

    test(
        'deferred Set compaction observes end-of-merge state regardless of source-key order (Opus I1)',
        () {
      for (final bool setFirst in <bool>[true, false]) {
        final Map<String, dynamic> sharedOverflow = Utils.markOverflow(
          <String, dynamic>{'0': 'x', 'hole': const Undefined()},
          0,
        );
        final Map<String, dynamic> target = setFirst
            ? <String, dynamic>{
                's': <dynamic>{sharedOverflow},
                'm': sharedOverflow,
              }
            : <String, dynamic>{
                'm': sharedOverflow,
                's': <dynamic>{sharedOverflow},
              };
        final Map<String, dynamic> source = setFirst
            ? <String, dynamic>{'s': <dynamic>[], 'm': 'v'}
            : <String, dynamic>{'m': 'v', 's': <dynamic>[]};
        final Map<dynamic, dynamic> out =
            Utils.merge(target, source) as Map<dynamic, dynamic>;
        final Map<dynamic, dynamic> member =
            (out['s'] as Set<dynamic>).single as Map<dynamic, dynamic>;
        expect(member, equals(<String, dynamic>{'0': 'x', '1': 'v'}),
            reason: 'setFirst=$setFirst');
        // Caller's Undefined hole remains intact (COW protected).
        expect(sharedOverflow['hole'], isA<Undefined>());
      }
    });

    test(
        'COW compaction preserves conflict metadata on both Set and borrowed map paths (Opus I3)',
        () {
      final Map<String, dynamic> conflictMap = Utils.markConflict(
        <String, dynamic>{'0': 'a', 'u': const Undefined()},
        BigInt.zero,
      );
      // 1. Direct Set COW path
      final Set<dynamic> setOut =
          Utils.merge(<dynamic>{conflictMap}, <dynamic>[]) as Set<dynamic>;
      final Map<dynamic, dynamic> setCopy =
          setOut.single as Map<dynamic, dynamic>;
      expect(identical(setCopy, conflictMap), isFalse);
      expect(setCopy, equals(<String, dynamic>{'0': 'a'}));
      expect(Utils.isConflict(setCopy), isTrue);
      expect(conflictMap['u'], isA<Undefined>());

      // 2. Borrowed map COW path inside Utils.compact
      final Map<String, dynamic> root = <String, dynamic>{'c': conflictMap};
      final Set<Object> owned = Set<Object>.identity()..add(root);
      Utils.compact(root, null, owned);
      final Map<dynamic, dynamic> borrowedCopy =
          root['c'] as Map<dynamic, dynamic>;
      expect(identical(borrowedCopy, conflictMap), isFalse);
      expect(borrowedCopy, equals(<String, dynamic>{'0': 'a'}));
      expect(Utils.isConflict(borrowedCopy), isTrue);
      expect(conflictMap['u'], isA<Undefined>());
    });
  });
}
