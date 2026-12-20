import 'dart:collection' show HashMap, LinkedHashMap, SplayTreeMap;

import 'package:qs_dart/qs_dart.dart';
import 'package:qs_dart/src/models/sparse_list.dart';
import 'package:qs_dart/src/models/undefined.dart';
import 'package:qs_dart/src/utils.dart';
import 'package:test/test.dart';

enum _Color { blue }

final class _CountingIterable<T> extends Iterable<T> {
  _CountingIterable(this._items);

  final List<T> _items;
  int iteratorCalls = 0;

  @override
  Iterator<T> get iterator {
    iteratorCalls++;
    return _items.iterator;
  }
}

final class _ThrowingIterable extends Iterable<dynamic> {
  @override
  Iterator<dynamic> get iterator => throw StateError('boom-iterator');
}

final class _EqualBox {
  _EqualBox(this.label);

  final String label;

  @override
  bool operator ==(Object other) => other is _EqualBox && other.label == label;

  @override
  int get hashCode => label.hashCode;

  @override
  String toString() => 'Box($label)';
}

void main() {
  group('Stage D0 merge engine characterisation', () {
    group('source-first overlapping dispatch & lazy iterables', () {
      test('Undefined source is a no-op across all target shapes', () {
        final Map<String, dynamic> mapTarget = <String, dynamic>{'a': 1};
        final List<dynamic> listTarget = <dynamic>[1, 2];
        final Set<dynamic> setTarget = <dynamic>{'x'};
        final SparseList sparseTarget = SparseList(5)..put(3, 'v');

        expect(Utils.merge(null, const Undefined()), isNull);
        expect(Utils.merge('s', const Undefined()), equals('s'));
        expect(identical(Utils.merge(mapTarget, const Undefined()), mapTarget),
            isTrue);
        expect(
            identical(Utils.merge(listTarget, const Undefined()), listTarget),
            isTrue);
        expect(identical(Utils.merge(setTarget, const Undefined()), setTarget),
            isTrue);
        expect(
            identical(
                Utils.merge(sparseTarget, const Undefined()), sparseTarget),
            isTrue);
      });

      test('null source merges as a real value across target shapes', () {
        expect(Utils.merge(null, null), equals(<dynamic>[null, null]));
        expect(Utils.merge('a', null), equals(<dynamic>['a', null]));
        expect(Utils.merge(<dynamic>['a'], null), equals(<dynamic>['a', null]));
        expect(Utils.merge(<dynamic>{'a'}, null), equals(<dynamic>{'a', null}));
        expect(
          Utils.merge(<String, dynamic>{'a': 1}, null),
          equals(<dynamic>[
            <String, dynamic>{'a': 1},
            null,
          ]),
        );
      });

      test('single-use non-List Iterable consumed once across target shapes',
          () {
        final _CountingIterable<dynamic> src1 =
            _CountingIterable<dynamic>(<dynamic>['b', const Undefined(), 'c']);
        final dynamic r1 = Utils.merge(<dynamic>['a'], src1);
        expect(src1.iteratorCalls, equals(1));
        expect(r1, equals(<dynamic>['a', 'b', 'c']));

        final _CountingIterable<dynamic> src2 =
            _CountingIterable<dynamic>(<dynamic>['x', const Undefined(), 'y']);
        final dynamic r2 = Utils.merge('head', src2);
        expect(src2.iteratorCalls, equals(1));
        expect(r2, equals(<dynamic>['head', 'x', 'y']));

        final _CountingIterable<dynamic> src3 =
            _CountingIterable<dynamic>(<dynamic>['p', 'q']);
        final dynamic r3 = Utils.merge(<String, dynamic>{'0': 'zero'}, src3);
        expect(src3.iteratorCalls, equals(1));
        expect(
          r3,
          equals(<String, dynamic>{
            '0': <dynamic>['zero', 'p'],
            '1': 'q',
          }),
        );

        final _CountingIterable<dynamic> tgt4 =
            _CountingIterable<dynamic>(<dynamic>['t0', 't1']);
        final dynamic r4 = Utils.merge(tgt4, <String, dynamic>{'1': 's1'});
        expect(tgt4.iteratorCalls, equals(1));
        expect(
          r4,
          equals(<String, dynamic>{
            '0': 't0',
            '1': <dynamic>['t1', 's1'],
          }),
        );

        final _CountingIterable<dynamic> tgt5 =
            _CountingIterable<dynamic>(<dynamic>['t0']);
        final dynamic r5 = Utils.merge(tgt5, 'scalar');
        expect(tgt5.iteratorCalls, equals(0));
        expect(r5, equals(<dynamic>[tgt5, 'scalar']));
      });

      test('SparseList target with parseLists=false promotes holes to map', () {
        final SparseList sparse = SparseList(3)..put(2, 'z');
        final dynamic rScalar = Utils.merge(
          sparse,
          'tail',
          const DecodeOptions(parseLists: false),
        );
        expect(rScalar, equals(<String, dynamic>{'2': 'z', '3': 'tail'}));

        final SparseList sparse2 = SparseList(4)..put(3, 'w');
        final dynamic rList = Utils.merge(
          sparse2,
          <dynamic>[const Undefined(), 'one'],
          const DecodeOptions(parseLists: false),
        );
        expect(rList, equals(<String, dynamic>{'1': 'one', '3': 'w'}));
      });

      test('SparseList source merged into scalar shifts defined indices by 1',
          () {
        final SparseList src = SparseList(5)
          ..put(0, 'a')
          ..put(4, 'e');
        final dynamic res = Utils.merge('head', src);
        expect(res, isA<SparseList>());
        final SparseList shifted = res as SparseList;
        expect(shifted.length, equals(6));
        expect(shifted[0], equals('head'));
        expect(shifted[1], equals('a'));
        expect(shifted[5], equals('e'));
      });

      test('strictMerge=false legacy scalar merge keys and protected keys', () {
        const DecodeOptions legacy = DecodeOptions(strictMerge: false);
        final Map<String, dynamic> base = <String, dynamic>{'a': 1};

        expect(
          Utils.merge(base, 'flag', legacy),
          equals(<String, dynamic>{'a': 1, 'flag': true}),
        );
        expect(base.containsKey('flag'), isFalse);

        expect(
          Utils.merge(base, -0.0, legacy),
          equals(<String, dynamic>{'a': 1, '0': true}),
        );
        expect(
          Utils.merge(base, 2.0, legacy),
          equals(<String, dynamic>{'a': 1, '2': true}),
        );
        expect(
          Utils.merge(base, BigInt.from(99), legacy),
          equals(<String, dynamic>{'a': 1, '99': true}),
        );
        expect(
          Utils.merge(base, true, legacy),
          equals(<String, dynamic>{'a': 1, 'true': true}),
        );
        expect(
          Utils.merge(base, _Color.blue, legacy),
          equals(<String, dynamic>{'a': 1, 'blue': true}),
        );

        // Protected object keys and null/empty string leave map untouched
        expect(Utils.merge(base, '__proto__', legacy), equals(base));
        expect(Utils.merge(base, 'constructor', legacy), equals(base));
        expect(Utils.merge(base, null, legacy), equals(base));
        expect(Utils.merge(base, '', legacy), equals(base));

        // Opaque objects pair with target instead of becoming a key
        final DateTime dt = DateTime.utc(2026, 12, 20);
        expect(Utils.merge(base, dt, legacy), equals(<dynamic>[base, dt]));
      });
    });

    group('overflow, conflict, and identity-map metadata transitions', () {
      test('scalar into overflow map without key 0 preserves existing indices',
          () {
        final Map<String, dynamic> ov =
            Utils.markOverflow(<String, dynamic>{'20': 'x'}, 20);
        final dynamic res = Utils.merge('head', ov);
        expect(Utils.isOverflow(res), isTrue);
        expect(res, equals(<String, dynamic>{'0': 'head', '20': 'x'}));
        expect(Utils.getOverflowIndex(res as Map), equals(BigInt.from(20)));
      });

      test('Undefined target into overflow map clones overflow entries intact',
          () {
        final Map<String, dynamic> ov =
            Utils.markOverflow(<String, dynamic>{'0': 'a', '1': 'b'}, 1);
        final dynamic res = Utils.merge(const Undefined(), ov);
        expect(identical(res, ov), isFalse);
        expect(Utils.isOverflow(res), isTrue);
        expect(res, equals(<String, dynamic>{'0': 'a', '1': 'b'}));
      });

      test(
          'pure-identity overflow map with generated keys copied when merging into uncopied target',
          () {
        final BigInt gen1 = Utils.maxSafeArrayIndex + BigInt.one;
        final String genKey = gen1.toString();
        final String explicitDup = String.fromCharCodes(genKey.codeUnits);
        // Copy a String-keyed identity map first so `_pureIdentityMaps` marks
        // it cleanly (independent of M3), then populate and mark overflow.
        final Map<Object, Object> memo = Map<Object, Object>.identity();
        final Map<dynamic, dynamic> copiedId = Utils.copyInputValue(
          LinkedHashMap<String, dynamic>.identity(),
          memo,
        ) as Map<dynamic, dynamic>;
        copiedId[genKey] = 'genVal';
        if (!identical(genKey, explicitDup)) {
          copiedId[explicitDup] = 'explicitVal';
        }
        Utils.markOverflowBigInt(
          copiedId,
          gen1,
          generatedIndices: <BigInt>{gen1},
          generatedKeyRefs: Set<String>.identity()..add(genKey),
        );

        // Merge with an ordinary map without copiedContainers so !canReuseMap
        // triggers _extractLiveGeneratedFromTarget on a pure-identity overflow map.
        final dynamic merged = Utils.merge(
          copiedId,
          <String, dynamic>{'extra': 'v'},
        );
        expect(merged, isA<Map<dynamic, dynamic>>());
        final Map<dynamic, dynamic> out = merged as Map<dynamic, dynamic>;
        expect(Utils.isOverflow(out), isTrue);
        expect(Utils.getOverflowGeneratedIndices(out), equals(<BigInt>{gen1}));
        expect(Utils.getOverflowGeneratedKeyRefs(out)?.length, equals(1));
        expect(
          Utils.getOverflowGeneratedKeyRefs(out)!
              .any((String k) => identical(k, genKey)),
          isTrue,
        );
        expect(out['extra'], equals('v'));
      });

      test(
          'non-appendCollisions merge with higher source overflow max updates target max',
          () {
        final Map<String, dynamic> target =
            Utils.markOverflow(<String, dynamic>{'0': 'a', 'name': 'n'}, 0);
        // Make target a named overflow by merging a named key first
        final Map<String, dynamic> namedTarget =
            Utils.merge(target, <String, dynamic>{'k': 'v'})
                as Map<String, dynamic>;
        expect(Utils.isOverflow(namedTarget), isTrue);

        final BigInt gen = Utils.maxSafeArrayIndex + BigInt.from(2);
        final String genKey = gen.toString();
        final Map<String, dynamic> src = Utils.markOverflowBigInt(
          <String, dynamic>{genKey: 'g'},
          gen,
          generatedIndices: <BigInt>{gen},
        );
        final Map<dynamic, dynamic> merged =
            Utils.merge(namedTarget, src) as Map<dynamic, dynamic>;
        expect(Utils.isOverflow(merged), isTrue);
        expect(Utils.getOverflowIndex(merged), equals(gen));
        expect(Utils.getOverflowGeneratedIndices(merged), contains(gen));
      });

      test('List merged into uncopied Map with copiedContainers records copy',
          () {
        final Set<Object> copied = Set<Object>.identity();
        final Map<String, dynamic> uncopiedTarget = <String, dynamic>{'0': 'a'};
        final dynamic merged = Utils.merge(
          uncopiedTarget,
          <dynamic>['b'],
          const DecodeOptions(),
          null,
          false,
          copied,
        );
        expect(identical(merged, uncopiedTarget), isFalse);
        expect(copied.contains(merged), isTrue);
        expect(
          merged,
          equals(<String, dynamic>{
            '0': <dynamic>['a', 'b'],
          }),
        );
      });

      test('SplayTreeMap overflow and conflict appends preserve order', () {
        final SplayTreeMap<String, dynamic> tree = SplayTreeMap<String,
            dynamic>((final String a, final String b) => b.compareTo(a))
          ..['0'] = 'a'
          ..['1'] = 'b';
        Utils.markOverflow(tree, 1);
        final Map<dynamic, dynamic> ovRes =
            Utils.merge(tree, 'c') as Map<dynamic, dynamic>;
        expect(ovRes, equals(<String, dynamic>{'0': 'a', '1': 'b', '2': 'c'}));
        expect(ovRes.keys.toList(), equals(<String>['2', '1', '0']));

        final SplayTreeMap<String, dynamic> cTree = SplayTreeMap<String,
            dynamic>((final String a, final String b) => b.compareTo(a))
          ..['0'] = 'x'
          ..['1'] = 'y';
        Utils.markConflict(cTree, BigInt.one);
        final Map<dynamic, dynamic> cRes =
            Utils.merge(cTree, 'z') as Map<dynamic, dynamic>;
        expect(cRes, equals(<String, dynamic>{'0': 'x', '1': 'y', '2': 'z'}));
        expect(cRes.keys.toList(), equals(<String>['2', '1', '0']));
      });
    });

    group('cycles, widening, sparse rewiring, stack safety & exceptions', () {
      test('cyclic map/list merge terminates cleanly under trackCycles=true',
          () {
        final Map<String, dynamic> a = <String, dynamic>{'x': 1};
        a['self'] = a;
        final Map<String, dynamic> b = <String, dynamic>{'y': 2};
        b['self'] = b;

        final Map<Object, Object> memo = Map<Object, Object>.identity();
        final Set<Object> copied = Set<Object>.identity();
        final Map<Object, Object> replacements = Map<Object, Object>.identity();

        final dynamic aCopy = Utils.copyInputValue(a, memo, copied);
        final dynamic bCopy = Utils.copyInputValue(b, memo, copied);
        final Map<dynamic, dynamic> merged = Utils.merge(
          aCopy,
          bCopy,
          const DecodeOptions(),
          memo,
          true,
          copied,
          replacements,
        ) as Map<dynamic, dynamic>;

        expect(merged['x'], equals(1));
        expect(merged['y'], equals(2));
        expect(identical(merged['self'], merged), isTrue);
      });

      test(
          'live widening with pending non-String object key preserves pre-widening key identity',
          () {
        final _EqualBox boxA1 = _EqualBox('k');
        final _EqualBox boxA2 = _EqualBox('k');
        final _EqualBox boxChild1 = _EqualBox('c');
        final _EqualBox boxChild2 = _EqualBox('c');

        // Self-referential standard dynamic map: merging boxA2 -> innerSource
        // widens rootTarget itself while rootTarget's frame has pending key boxA2.
        final Map<dynamic, dynamic> rootTarget = <dynamic, dynamic>{};
        rootTarget[boxA1] = rootTarget;

        final Map<dynamic, dynamic> innerSource =
            HashMap<dynamic, dynamic>.identity()
              ..[boxChild1] = 'v1'
              ..[boxChild2] = 'v2';
        final Map<dynamic, dynamic> rootSource = <dynamic, dynamic>{
          boxA2: innerSource,
        };

        final Map<Object, Object> memo = Map<Object, Object>.identity();
        final Set<Object> copied = Set<Object>.identity();
        final Map<Object, Object> replacements = Map<Object, Object>.identity();
        final dynamic tCopy = Utils.copyInputValue(rootTarget, memo, copied);
        final dynamic sCopy = Utils.copyInputValue(rootSource, memo, copied);

        final Map<dynamic, dynamic> out = Utils.merge(
          tCopy,
          sCopy,
          const DecodeOptions(),
          memo,
          true,
          copied,
          replacements,
        ) as Map<dynamic, dynamic>;

        expect(out.length, equals(3));
        expect(out.containsKey(boxA1), isTrue);
        expect(out.containsKey(boxA2), isFalse);
        expect(identical(out[boxA1], out), isTrue);
        expect(out[boxChild1], equals('v1'));
        expect(out[boxChild2], equals('v2'));
      });

      test('aliased copied List promoted to SparseList rewires replacements',
          () {
        final List<dynamic> shared = <dynamic>['a'];
        final Map<String, dynamic> input = <String, dynamic>{
          'first': shared,
          'second': shared,
        };
        final Map<Object, Object> memo = Map<Object, Object>.identity();
        final Set<Object> copied = Set<Object>.identity();
        final Map<Object, Object> replacements = Map<Object, Object>.identity();
        final Map<String, dynamic> copy =
            Utils.copyInputValue(input, memo, copied) as Map<String, dynamic>;

        final SparseList sparseUpdate = SparseList(25)..put(24, 'far');
        final Map<String, dynamic> merged = Utils.merge(
          copy,
          <String, dynamic>{'first': sparseUpdate},
          const DecodeOptions(listLimit: 30),
          memo,
          true,
          copied,
          replacements,
        ) as Map<String, dynamic>;

        final Map<String, dynamic> compacted =
            Utils.compact(merged, replacements, copied);
        expect(identical(compacted['first'], compacted['second']), isTrue);
        expect(compacted['first'], equals(<dynamic>['a', 'far']));
      });

      test('deeply nested merge remains stack-safe at depth 1500', () {
        Map<String, dynamic> buildDeep(String leafKey, String leafVal) {
          Map<String, dynamic> cur = <String, dynamic>{leafKey: leafVal};
          for (int i = 0; i < 1500; i++) {
            cur = <String, dynamic>{'n': cur};
          }
          return cur;
        }

        final Map<String, dynamic> merged = Utils.merge(
          buildDeep('a', '1'),
          buildDeep('b', '2'),
        ) as Map<String, dynamic>;

        Map<dynamic, dynamic> cur = merged;
        for (int i = 0; i < 1500; i++) {
          cur = cur['n'] as Map<dynamic, dynamic>;
        }
        expect(cur, equals(<String, dynamic>{'a': '1', 'b': '2'}));
      });

      test(
          'strict limit and iterator exceptions do not leak state to later calls',
          () {
        const DecodeOptions strict1 = DecodeOptions(
          listLimit: 1,
          throwOnLimitExceeded: true,
        );
        expect(
          () => Utils.merge('a', 'b', strict1),
          throwsA(isA<RangeError>()),
        );
        expect(
          () => Utils.merge(<dynamic>['a'], 'b', strict1),
          throwsA(isA<RangeError>()),
        );
        expect(
          () => Utils.merge(<dynamic>['a'], <dynamic>['b'], strict1),
          throwsA(isA<RangeError>()),
        );
        expect(
          () => Utils.merge(<dynamic>['a'], _ThrowingIterable()),
          throwsA(isA<StateError>()),
        );

        // Subsequent merge starts cleanly with zero leaked state
        expect(
          Utils.merge(<String, dynamic>{'a': 1}, <String, dynamic>{'b': 2}),
          equals(<String, dynamic>{'a': 1, 'b': 2}),
        );
      });
    });
  });
}
