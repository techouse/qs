import 'dart:collection' show LinkedHashMap;

import 'package:qs_dart/src/models/undefined.dart';
import 'package:qs_dart/src/utils.dart';
import 'package:test/test.dart';

Map<String, dynamic> _makePureIdentityOverflow(
  final int k, {
  required final bool removeAll,
}) {
  final Map<String, dynamic> raw = LinkedHashMap<String, dynamic>.identity();
  final Map<String, dynamic> map =
      Utils.copyInputValue(raw, Map<Object, Object>.identity())
          as Map<String, dynamic>;
  final BigInt base = Utils.maxSafeArrayIndex + BigInt.one;
  final Set<BigInt> genIndices = <BigInt>{};
  final Set<String> genRefs = Set<String>.identity();
  for (int i = 0; i < k; i++) {
    final BigInt idx = base + BigInt.from(i);
    final String key = idx.toString();
    genIndices.add(idx);
    genRefs.add(key);
    map[key] = (removeAll || i.isEven) ? const Undefined() : 'keep_$i';
  }
  Utils.markOverflowBigInt(
    map,
    base + BigInt.from(k - 1),
    generatedIndices: genIndices,
    generatedKeyRefs: genRefs,
  );
  return map;
}

void main() {
  group('Stage D4 (DART-M2): linear generated-key cleanup in compact', () {
    test(
        'preserves surviving duplicate generated refs and ignores explicit spelling',
        () {
      final BigInt idx = Utils.maxSafeArrayIndex + BigInt.one;
      final String gen1 = idx.toString();
      final String gen2 = String.fromCharCodes(gen1.codeUnits);
      final String explicit = String.fromCharCodes(gen1.codeUnits);

      if (identical(gen1, gen2)) {
        // JS runtimes intern identical strings; verify single-ref cleanup there.
        final Map<String, dynamic> m = Utils.copyInputValue(
          LinkedHashMap<String, dynamic>.identity(),
          Map<Object, Object>.identity(),
        ) as Map<String, dynamic>;
        m[gen1] = const Undefined();
        m['9007199254740991'] = 'canonical';
        Utils.markOverflowBigInt(
          m,
          idx,
          generatedIndices: <BigInt>{idx},
          generatedKeyRefs: Set<String>.identity()..add(gen1),
        );
        Utils.compact(m);
        expect(m, equals(<String, dynamic>{'9007199254740991': 'canonical'}));
        expect(Utils.getOverflowGeneratedIndices(m), isNull);
        expect(Utils.getOverflowGeneratedKeyRefs(m), isNull);
        return;
      }

      // Case 1: removing explicit spelling leaves generated ref & index intact.
      final Map<String, dynamic> m1 = Utils.copyInputValue(
        LinkedHashMap<String, dynamic>.identity(),
        Map<Object, Object>.identity(),
      ) as Map<String, dynamic>;
      m1[gen1] = 'gen_value';
      m1[explicit] = const Undefined();
      Utils.markOverflowBigInt(
        m1,
        idx,
        generatedIndices: <BigInt>{idx},
        generatedKeyRefs: Set<String>.identity()..add(gen1),
      );
      Utils.compact(m1);
      expect(m1.length, equals(1));
      expect(m1[gen1], equals('gen_value'));
      expect(Utils.getOverflowGeneratedIndices(m1), equals(<BigInt>{idx}));
      expect(Utils.getOverflowGeneratedKeyRefs(m1), contains(gen1));

      // Case 2: two generated refs for same index; removing one preserves index.
      final Map<String, dynamic> m2 = Utils.copyInputValue(
        LinkedHashMap<String, dynamic>.identity(),
        Map<Object, Object>.identity(),
      ) as Map<String, dynamic>;
      m2[gen1] = const Undefined();
      m2[gen2] = 'second_gen';
      Utils.markOverflowBigInt(
        m2,
        idx,
        generatedIndices: <BigInt>{idx},
        generatedKeyRefs: Set<String>.identity()
          ..add(gen1)
          ..add(gen2),
      );
      Utils.compact(m2);
      expect(m2.length, equals(1));
      expect(m2[gen2], equals('second_gen'));
      expect(Utils.getOverflowGeneratedIndices(m2), equals(<BigInt>{idx}));
      expect(Utils.getOverflowGeneratedKeyRefs(m2), hasLength(1));
      expect(Utils.getOverflowGeneratedKeyRefs(m2), contains(gen2));

      // Case 3: removing final generated ref clears both metadata sets.
      m2[gen2] = const Undefined();
      Utils.compact(m2);
      expect(m2, isEmpty);
      expect(Utils.getOverflowGeneratedIndices(m2), isNull);
      expect(Utils.getOverflowGeneratedKeyRefs(m2), isNull);
    });

    test('cleans generated keys accurately on standard overflow maps', () {
      final BigInt idx1 = Utils.maxSafeArrayIndex + BigInt.one;
      final BigInt idx2 = Utils.maxSafeArrayIndex + BigInt.two;
      final Map<dynamic, dynamic> m = <dynamic, dynamic>{
        '9007199254740991': 'canonical',
        42: const Undefined(),
        idx1.toString(): const Undefined(),
        idx2.toString(): 'kept',
      };
      Utils.markOverflowBigInt(
        m,
        idx2,
        generatedIndices: <BigInt>{idx1, idx2},
      );

      final Map<String, dynamic> root = <String, dynamic>{'m': m};
      Utils.compact(root);
      expect(
        m,
        equals(<dynamic, dynamic>{
          '9007199254740991': 'canonical',
          idx2.toString(): 'kept',
        }),
      );
      expect(Utils.getOverflowGeneratedIndices(m), equals(<BigInt>{idx2}));
    });

    test(
        'cleans generated keys linearly across owned, borrowed, and Set paths with work instrumentation',
        () {
      // Owned path: all removed
      final Map<String, dynamic> m500 =
          _makePureIdentityOverflow(500, removeAll: true);
      Utils.debugDecodeWork = 0;
      Utils.compact(m500);
      final int work500All = Utils.debugDecodeWork;
      expect(m500, isEmpty);
      expect(Utils.getOverflowGeneratedIndices(m500), isNull);
      expect(Utils.getOverflowGeneratedKeyRefs(m500), isNull);

      final Map<String, dynamic> m2000 =
          _makePureIdentityOverflow(2000, removeAll: true);
      Utils.debugDecodeWork = 0;
      Utils.compact(m2000);
      final int work2000All = Utils.debugDecodeWork;
      expect(m2000, isEmpty);
      expect(Utils.getOverflowGeneratedIndices(m2000), isNull);
      expect(Utils.getOverflowGeneratedKeyRefs(m2000), isNull);

      // Assert work instrumentation genuinely accounts for key cleanup (> k)
      // AND scales linearly (<= 5x for 4x input size).
      expect(work500All, greaterThanOrEqualTo(1000));
      expect(work2000All, greaterThanOrEqualTo(4000));
      expect(work2000All, lessThanOrEqualTo(work500All * 5));

      // Owned path: half removed (exercises surviving-ref single-pass rebuild)
      final Map<String, dynamic> h500 =
          _makePureIdentityOverflow(500, removeAll: false);
      Utils.debugDecodeWork = 0;
      Utils.compact(h500);
      final int work500Half = Utils.debugDecodeWork;
      expect(h500, hasLength(250));
      expect(Utils.getOverflowGeneratedIndices(h500), hasLength(250));
      expect(Utils.getOverflowGeneratedKeyRefs(h500), hasLength(250));

      final Map<String, dynamic> h2000 =
          _makePureIdentityOverflow(2000, removeAll: false);
      Utils.debugDecodeWork = 0;
      Utils.compact(h2000);
      final int work2000Half = Utils.debugDecodeWork;
      expect(h2000, hasLength(1000));
      expect(Utils.getOverflowGeneratedIndices(h2000), hasLength(1000));
      expect(Utils.getOverflowGeneratedKeyRefs(h2000), hasLength(1000));

      expect(work500Half, greaterThanOrEqualTo(1000));
      expect(work2000Half, lessThanOrEqualTo(work500Half * 5));

      // Borrowed COW path: half removed
      final Map<String, dynamic> b2000 =
          _makePureIdentityOverflow(2000, removeAll: false);
      final Map<String, dynamic> bRoot = <String, dynamic>{'child': b2000};
      final Set<Object> copied = Set<Object>.identity()..add(bRoot);
      Utils.debugDecodeWork = 0;
      Utils.compact(bRoot, null, copied);
      final int workBorrowed2000 = Utils.debugDecodeWork;
      final Map<dynamic, dynamic> bOut =
          bRoot['child'] as Map<dynamic, dynamic>;
      expect(identical(bOut, b2000), isFalse);
      expect(bOut, hasLength(1000));
      expect(Utils.getOverflowGeneratedIndices(bOut), hasLength(1000));
      expect(Utils.getOverflowGeneratedKeyRefs(bOut), hasLength(1000));
      // Original borrowed map untouched.
      expect(b2000, hasLength(2000));
      expect(Utils.getOverflowGeneratedIndices(b2000), hasLength(2000));
      expect(workBorrowed2000, greaterThanOrEqualTo(5000));
      expect(workBorrowed2000, lessThan(20000));

      // _compactForSet COW path: half removed
      final Map<String, dynamic> s2000 =
          _makePureIdentityOverflow(2000, removeAll: false);
      Utils.debugDecodeWork = 0;
      final Set<dynamic> sOut =
          Utils.merge(<dynamic>{s2000}, <dynamic>[]) as Set<dynamic>;
      final int workSet2000 = Utils.debugDecodeWork;
      final Map<dynamic, dynamic> sCopy = sOut.single as Map<dynamic, dynamic>;
      expect(identical(sCopy, s2000), isFalse);
      expect(sCopy, hasLength(1000));
      expect(Utils.getOverflowGeneratedIndices(sCopy), hasLength(1000));
      expect(s2000, hasLength(2000));
      expect(workSet2000, greaterThanOrEqualTo(5000));
      expect(workSet2000, lessThan(20000));
    });

    test(
        'repeated equal-spelling distinct refs reconcile accurately with linear loop work (Astra Low 3 control)',
        () {
      final BigInt idx = Utils.maxSafeArrayIndex + BigInt.one;
      final String probe1 = idx.toString();
      final String probe2 = String.fromCharCodes(probe1.codeUnits);
      if (identical(probe1, probe2)) return;

      // Note: On Dart VM, identical-text String instances share a single
      // content-based `identityHashCode` bucket, so this control verifies
      // linear explicit cleanup loop work and exact metadata reconciliation
      // rather than asserting O(1) VM hash-bucket distribution.
      const int k = 128;
      final Map<String, dynamic> map =
          LinkedHashMap<String, dynamic>.identity();
      final Set<String> refs = Set<String>.identity();
      final List<String> kept = <String>[];
      for (int i = 0; i < k; i++) {
        final String key = String.fromCharCodes(probe1.codeUnits);
        refs.add(key);
        if (i.isEven) {
          map[key] = const Undefined();
        } else {
          map[key] = 'v_$i';
          kept.add(key);
        }
      }
      Utils.markOverflowBigInt(
        map,
        idx,
        generatedIndices: <BigInt>{idx},
        generatedKeyRefs: refs,
      );

      Utils.debugDecodeWork = 0;
      Utils.compact(map);
      expect(Utils.debugDecodeWork, equals(k * 2));
      expect(map.length, equals(k ~/ 2));
      expect(Utils.getOverflowGeneratedIndices(map), equals(<BigInt>{idx}));
      final Set<String> liveRefs = Utils.getOverflowGeneratedKeyRefs(map)!;
      expect(liveRefs.length, equals(k ~/ 2));
      for (final String key in kept) {
        expect(liveRefs.contains(key), isTrue);
      }
    });
  });
}
