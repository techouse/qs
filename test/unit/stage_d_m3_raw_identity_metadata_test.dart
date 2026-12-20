import 'dart:collection' show HashMap, LinkedHashMap, SplayTreeMap;

import 'package:qs_dart/qs_dart.dart';
import 'package:qs_dart/src/models/undefined.dart';
import 'package:qs_dart/src/utils.dart';
import 'package:test/test.dart';

String _fresh(final String s) => String.fromCharCodes(s.codeUnits);

void main() {
  group('Stage D5 (DART-M3): raw Map.identity() metadata preservation', () {
    final BigInt idx = Utils.maxSafeArrayIndex + BigInt.one; // 9007199254740992
    final String kProbe1 = idx.toString();
    final String kProbe2 = _fresh(kProbe1);
    final bool hasDistinctStrings = !identical(kProbe1, kProbe2);

    test(
        'copyMap, copyInputValue, and QS.decode drop stale generated metadata on raw Map.identity()',
        () {
      if (!hasDistinctStrings) {
        // JS runtimes intern equal strings; test removed-key cleanup on JS.
        final String kGen = idx.toString();
        final Map<String, dynamic> raw = Map<String, dynamic>.identity()
          ..['other'] = 1;
        Utils.markOverflowBigInt(
          raw,
          idx,
          generatedIndices: <BigInt>{idx},
          generatedKeyRefs: Set<String>.identity()..add(kGen),
        );
        final Map<dynamic, dynamic> copied = Utils.copyMap(raw);
        expect(Utils.getOverflowGeneratedIndices(copied), isNull);
        expect(Utils.getOverflowGeneratedKeyRefs(copied), isNull);
        return;
      }

      for (final Map<dynamic, dynamic> Function() factory
          in <Map<dynamic, dynamic> Function()>[
        () => Map<String, dynamic>.identity(),
        () => HashMap<String, dynamic>.identity(),
        () => Map<dynamic, dynamic>.identity(),
      ]) {
        final String kGen = _fresh(idx.toString());
        final String kExp = _fresh(idx.toString());
        expect(identical(kGen, kExp), isFalse);

        final Map<dynamic, dynamic> raw = factory()
          ..[kExp] = 'explicit'
          ..['other'] = 1;
        Utils.markOverflowBigInt(
          raw,
          idx,
          generatedIndices: <BigInt>{idx},
          generatedKeyRefs: Set<String>.identity()..add(kGen),
        );

        // 1. Utils.copyMap
        final Map<dynamic, dynamic> copied = Utils.copyMap(raw);
        expect(copied[kExp], equals('explicit'));
        expect(copied['other'], equals(1));
        expect(Utils.isOverflow(copied), isTrue);
        expect(Utils.getOverflowGeneratedIndices(copied), isNull);
        expect(Utils.getOverflowGeneratedKeyRefs(copied), isNull);

        // 2. Utils.copyInputValue
        final Map<dynamic, dynamic> deepCopy = Utils.copyInputValue(
          raw,
          Map<Object, Object>.identity(),
        ) as Map<dynamic, dynamic>;
        expect(Utils.getOverflowGeneratedIndices(deepCopy), isNull);
        expect(Utils.getOverflowGeneratedKeyRefs(deepCopy), isNull);

        // 3. Public QS.decode structured input with shared alias
        final Map<String, dynamic> decoded = QS.decode(<String, dynamic>{
          'a': raw,
          'b': raw,
        });
        final Map<dynamic, dynamic> decodedA =
            decoded['a'] as Map<dynamic, dynamic>;
        final Map<dynamic, dynamic> decodedB =
            decoded['b'] as Map<dynamic, dynamic>;
        expect(identical(decodedA, decodedB), isTrue);
        expect(decodedA[kExp], equals('explicit'));
        expect(Utils.getOverflowGeneratedIndices(decodedA), isNull);
        expect(Utils.getOverflowGeneratedKeyRefs(decodedA), isNull);
      }
    });

    test(
        'preserves ONLY generated ref when raw Map.identity() holds both generated and explicit equal keys',
        () {
      if (!hasDistinctStrings) return;

      final String kGen = _fresh(idx.toString());
      final String kExp = _fresh(idx.toString());
      final Map<String, dynamic> raw = Map<String, dynamic>.identity()
        ..['0'] = 'zero'
        ..[kGen] = 'generated'
        ..[kExp] = 'explicit';
      Utils.markOverflowBigInt(
        raw,
        idx,
        generatedIndices: <BigInt>{idx},
        generatedKeyRefs: Set<String>.identity()..add(kGen),
      );

      // copyMap keeps ONLY kGen in generatedKeyRefs, never kExp.
      final Map<dynamic, dynamic> copied = Utils.copyMap(raw);
      expect(copied.length, equals(3));
      expect(Utils.getOverflowGeneratedIndices(copied), equals(<BigInt>{idx}));
      final Set<String> refs = Utils.getOverflowGeneratedKeyRefs(copied)!;
      expect(refs, hasLength(1));
      expect(identical(refs.single, kGen), isTrue);
      expect(refs.contains(kExp), isFalse);

      // Scalar-first merge shifts '0' -> '1' and kGen -> next free, leaving kExp unshifted.
      final Map<dynamic, dynamic> shifted =
          Utils.merge('head', raw) as Map<dynamic, dynamic>;
      expect(shifted['0'], equals('head'));
      expect(shifted['1'], equals('zero'));
      expect(shifted[kExp], equals('explicit'));
      final BigInt nextIdx = idx + BigInt.one;
      final String nextKey = shifted.keys
          .cast<String>()
          .singleWhere((final String k) => k == nextIdx.toString());
      expect(shifted[nextKey], equals('generated'));
      expect(
        Utils.getOverflowGeneratedIndices(shifted),
        equals(<BigInt>{nextIdx}),
      );
      expect(
        identical(Utils.getOverflowGeneratedKeyRefs(shifted)!.single, nextKey),
        isTrue,
      );

      // Map-map merge preserves ONLY kGen as generated.
      final Map<dynamic, dynamic> merged =
          Utils.merge(raw, <String, dynamic>{'extra': 'v'})
              as Map<dynamic, dynamic>;
      expect(merged['extra'], equals('v'));
      expect(
        identical(Utils.getOverflowGeneratedKeyRefs(merged)!.single, kGen),
        isTrue,
      );
    });

    test(
        'direct Utils.compact on raw Map.identity() respects generatedKeyRefs (M2+M3)',
        () {
      if (!hasDistinctStrings) return;

      final String kGen = _fresh(idx.toString());
      final String kExp = _fresh(idx.toString());
      final Map<String, dynamic> raw = Map<String, dynamic>.identity()
        ..[kGen] = 'kept_gen'
        ..[kExp] = const Undefined();
      Utils.markOverflowBigInt(
        raw,
        idx,
        generatedIndices: <BigInt>{idx},
        generatedKeyRefs: Set<String>.identity()..add(kGen),
      );

      // Removing explicit Undefined key MUST NOT wipe kGen's provenance.
      Utils.compact(raw);
      expect(raw.length, equals(1));
      expect(raw[kGen], equals('kept_gen'));
      expect(Utils.getOverflowGeneratedIndices(raw), equals(<BigInt>{idx}));
      expect(
        identical(Utils.getOverflowGeneratedKeyRefs(raw)!.single, kGen),
        isTrue,
      );

      // Removing kGen now clears both metadata sets.
      raw[kGen] = const Undefined();
      Utils.compact(raw);
      expect(raw, isEmpty);
      expect(Utils.getOverflowGeneratedIndices(raw), isNull);
      expect(Utils.getOverflowGeneratedKeyRefs(raw), isNull);
    });

    test(
        'Utils.combine and Utils.merge on raw Map.identity() skip occupied index text and record generatedKeyRefs',
        () {
      if (!hasDistinctStrings) return;

      final String kExp = _fresh(idx.toString());
      final Map<String, dynamic> raw = Map<String, dynamic>.identity()
        ..['9007199254740991'] = 'boundary'
        ..[kExp] = 'explicit';
      Utils.markOverflowBigInt(raw, Utils.maxSafeArrayIndex);

      final Map<dynamic, dynamic> combined =
          Utils.combine(raw, 'appended') as Map<dynamic, dynamic>;
      final BigInt expectedIdx = idx + BigInt.one; // 9007199254740993
      expect(combined.length, equals(3));
      expect(combined[kExp], equals('explicit'));
      final String appendedKey = combined.keys
          .cast<String>()
          .singleWhere((final String k) => k == expectedIdx.toString());
      expect(combined[appendedKey], equals('appended'));
      expect(
        Utils.getOverflowGeneratedIndices(combined),
        equals(<BigInt>{expectedIdx}),
      );
      expect(
        identical(
          Utils.getOverflowGeneratedKeyRefs(combined)!.single,
          appendedKey,
        ),
        isTrue,
      );

      // Raw broad identity map marked as conflict also skips occupied index text.
      final String kConflict = _fresh('1');
      final Map<dynamic, dynamic> rawConflict = Map<dynamic, dynamic>.identity()
        ..['0'] = 'zero'
        ..[kConflict] = 'occupied';
      Utils.markConflict(rawConflict, BigInt.zero);
      final Map<dynamic, dynamic> mergedConflict =
          Utils.merge(rawConflict, 'next') as Map<dynamic, dynamic>;
      expect(mergedConflict.length, equals(3));
      expect(mergedConflict[kConflict], equals('occupied'));
      expect(
        mergedConflict.entries
            .singleWhere((final MapEntry<dynamic, dynamic> e) => e.key == '2')
            .value,
        equals('next'),
      );
    });

    test(
        'custom identity map with attached generatedKeyRefs honours exact key refs',
        () {
      if (!hasDistinctStrings) return;

      final String kGen = _fresh(idx.toString());
      final String kExp = _fresh(idx.toString());
      final Map<String, dynamic> custom = LinkedHashMap<String, dynamic>(
        equals: identical,
        hashCode: identityHashCode,
      )..[kExp] = 'explicit';
      Utils.markOverflowBigInt(
        custom,
        idx,
        generatedIndices: <BigInt>{idx},
        generatedKeyRefs: Set<String>.identity()..add(kGen),
      );

      final Map<dynamic, dynamic> copied = Utils.copyMap(custom);
      expect(copied[kExp], equals('explicit'));
      expect(Utils.getOverflowGeneratedIndices(copied), isNull);
      expect(Utils.getOverflowGeneratedKeyRefs(copied), isNull);
    });

    test('ordinary maps preserve standard value-equality semantics untouched',
        () {
      final String kGen = _fresh(idx.toString());
      final Map<String, dynamic> plain = <String, dynamic>{
        kGen: 'gen',
        'other': 'v',
      };
      Utils.markOverflowBigInt(plain, idx, generatedIndices: <BigInt>{idx});

      final Map<dynamic, dynamic> copied = Utils.copyMap(plain);
      expect(copied[_fresh(idx.toString())], equals('gen'));
      expect(Utils.getOverflowGeneratedIndices(copied), equals(<BigInt>{idx}));
      expect(Utils.getOverflowGeneratedKeyRefs(copied), isNull);

      // Value equality still applies on copied ordinary map.
      copied[_fresh(idx.toString())] = 'updated';
      expect(copied.length, equals(2));
      expect(copied[kGen], equals('updated'));
    });

    test(
        'merging large SplayTreeMap source stays linear (no per-key identity scan)',
        () {
      final SplayTreeMap<String, dynamic> src = SplayTreeMap<String, dynamic>();
      for (int i = 0; i < 1000; i++) {
        src['k$i'] = i;
      }
      final Map<String, dynamic> target = <String, dynamic>{'init': 0};
      Utils.debugDecodeWork = 0;
      final Map<dynamic, dynamic> merged =
          Utils.merge(target, src) as Map<dynamic, dynamic>;
      expect(merged.length, equals(1001));
      expect(Utils.debugDecodeWork, lessThan(5000));
    });

    test(
        'reused vs copied raw identity map does not collapse explicit replacements after external delete (Astra M2)',
        () {
      if (!hasDistinctStrings) return;

      for (final bool runCompact in <bool>[true, false]) {
        for (final bool reuse in <bool>[false, true]) {
          final Map<String, dynamic> m = Utils.markOverflowBigInt(
            Map<String, dynamic>.identity(),
            Utils.maxSafeArrayIndex,
          );
          Utils.combine(m, 'generated');
          final String key = m.keys.single;
          m.remove(key);
          m[_fresh(key)] = 'explicit';
          if (runCompact) {
            Utils.compact(m);
            expect(Utils.getOverflowGeneratedIndices(m), isNull);
            expect(Utils.getOverflowGeneratedKeyRefs(m), isNull);
          }

          final Map<dynamic, dynamic> r = Utils.merge(
            m,
            <String, dynamic>{_fresh(key): 'other'},
            const DecodeOptions(),
            null,
            true,
            reuse ? (Set<Object>.identity()..add(m)) : null,
            Map<Object, Object>.identity(),
          ) as Map<dynamic, dynamic>;
          expect(r.length, equals(2),
              reason: 'runCompact=$runCompact reuse=$reuse');
          expect(r.values.toList(), equals(<dynamic>['explicit', 'other']));

          // Even if the source reuses the original deleted `key` reference
          // without an intervening compact, it must not collapse into the
          // explicit replacement key in `m`.
          if (!runCompact) {
            final Map<String, dynamic> m2 = Utils.markOverflowBigInt(
              Map<String, dynamic>.identity(),
              Utils.maxSafeArrayIndex,
            );
            Utils.combine(m2, 'generated');
            final String deletedGen = m2.keys.single;
            m2.remove(deletedGen);
            m2[_fresh(deletedGen)] = 'explicit';
            final Map<dynamic, dynamic> r2 = Utils.merge(
              m2,
              <String, dynamic>{deletedGen: 'other'},
              const DecodeOptions(),
              null,
              true,
              reuse ? (Set<Object>.identity()..add(m2)) : null,
              Map<Object, Object>.identity(),
            ) as Map<dynamic, dynamic>;
            expect(r2.length, equals(2));
            expect(r2.values.toList(), equals(<dynamic>['explicit', 'other']));
          }
        }
      }
    });

    test(
        'explicit replacement alongside genuine generated key preserves distinctness and merges genuine key (Astra M2)',
        () {
      if (!hasDistinctStrings) return;

      for (final bool reuse in <bool>[false, true]) {
        final Map<String, dynamic> m = Utils.markOverflowBigInt(
          Map<String, dynamic>.identity(),
          Utils.maxSafeArrayIndex,
        );
        Utils.combine(m, 'gen1');
        Utils.combine(m, 'gen2');
        final List<String> keys = m.keys.toList();
        final String k1 = keys[0];
        final String k2 = keys[1];

        // Replace k1 with an explicit key, keep k2 genuine.
        m.remove(k1);
        final String k1Exp = _fresh(k1);
        m[k1Exp] = 'explicit1';
        Utils.compact(m);
        expect(
          Utils.getOverflowGeneratedIndices(m),
          equals(<BigInt>{idx + BigInt.one}),
        );
        expect(
          identical(Utils.getOverflowGeneratedKeyRefs(m)!.single, k2),
          isTrue,
        );

        final Map<dynamic, dynamic> merged = Utils.merge(
          m,
          <String, dynamic>{
            _fresh(k1): 'other1',
            _fresh(k2): 'merged2',
          },
          const DecodeOptions(),
          null,
          true,
          reuse ? (Set<Object>.identity()..add(m)) : null,
          Map<Object, Object>.identity(),
        ) as Map<dynamic, dynamic>;

        // k1Exp and fresh(k1) stay separate; k2 merges with fresh(k2).
        expect(merged.length, equals(3), reason: 'reuse=$reuse');
        expect(merged[k1Exp], equals('explicit1'));
        expect(merged[k2], equals(<dynamic>['gen2', 'merged2']));
      }
    });

    test(
        'owned compaction prunes externally deleted duplicate generated refs and orphan indices (Astra M2)',
        () {
      if (!hasDistinctStrings) return;

      final BigInt orphanIdx = idx + BigInt.two;
      final String kGen1 = _fresh(idx.toString());
      final String kGen2 = _fresh(idx.toString());
      final Map<String, dynamic> m = Map<String, dynamic>.identity()
        ..[kGen1] = 'g1'
        ..[kGen2] = const Undefined();
      Utils.markOverflowBigInt(
        m,
        orphanIdx,
        generatedIndices: <BigInt>{idx, orphanIdx},
        generatedKeyRefs: Set<String>.identity()
          ..add(kGen1)
          ..add(kGen2),
      );
      // Externally delete kGen1 before compacting kGen2.
      m.remove(kGen1);
      Utils.compact(m);
      expect(m, isEmpty);
      expect(Utils.getOverflowGeneratedIndices(m), isNull);
      expect(Utils.getOverflowGeneratedKeyRefs(m), isNull);

      // Index-only raw identity input also reconciles symmetrically on owned
      // compaction and copyMap.
      final Map<String, dynamic> indexOnly = Map<String, dynamic>.identity()
        ..[_fresh(idx.toString())] = 'explicit';
      Utils.markOverflowBigInt(indexOnly, idx, generatedIndices: <BigInt>{idx});
      Utils.compact(indexOnly);
      expect(Utils.getOverflowGeneratedIndices(indexOnly), isNull);
      expect(Utils.getOverflowGeneratedKeyRefs(indexOnly), isNull);
    });

    test(
        'ordinary String and dynamic maps ignore attached generatedKeyRefs including unmodifiable sets (Astra Low 1)',
        () {
      final String kA = _fresh(idx.toString());
      final String kB = _fresh(idx.toString());

      for (final Map<dynamic, dynamic> Function() factory
          in <Map<dynamic, dynamic> Function()>[
        () => <String, dynamic>{},
        () => <dynamic, dynamic>{},
      ]) {
        final Map<dynamic, dynamic> plain = factory()
          ..['0'] = 'first'
          ..[kA] = 'gen';
        Utils.markOverflowBigInt(
          plain,
          idx,
          generatedIndices: <BigInt>{idx},
          generatedKeyRefs: Set<String>.identity()..add(kA),
        );
        expect(Utils.getOverflowGeneratedIndices(plain), equals(<BigInt>{idx}));
        expect(Utils.getOverflowGeneratedKeyRefs(plain), isNull);

        plain.remove(kA);
        plain[kB] = 'new';

        // Ordinary maps stay value-based: 'new' shifts to idx + 1.
        final Map<dynamic, dynamic> shifted =
            Utils.merge('head', plain) as Map<dynamic, dynamic>;
        expect(shifted['0'], equals('head'));
        expect(shifted['1'], equals('first'));
        expect(shifted[(idx + BigInt.one).toString()], equals('new'));

        // copyMap and QS.decode retain the value-based generated index.
        final Map<dynamic, dynamic> copied = Utils.copyMap(plain);
        expect(
            Utils.getOverflowGeneratedIndices(copied), equals(<BigInt>{idx}));
        expect(Utils.getOverflowGeneratedKeyRefs(copied), isNull);
        final Map<dynamic, dynamic> decoded =
            QS.decode(<String, dynamic>{'a': plain})['a']
                as Map<dynamic, dynamic>;
        expect(
            Utils.getOverflowGeneratedIndices(decoded), equals(<BigInt>{idx}));

        // Unmodifiable generatedKeyRefs on an ordinary map does not throw during compact.
        final Map<dynamic, dynamic> unmodTest = factory()
          ..[kA] = const Undefined()
          ..['keep'] = 1;
        Utils.markOverflowBigInt(
          unmodTest,
          idx,
          generatedIndices: <BigInt>{idx},
          generatedKeyRefs: Set<String>.unmodifiable(<String>[kA]),
        );
        final Map<String, dynamic> root = <String, dynamic>{'m': unmodTest};
        Utils.compact(root);
        expect(unmodTest, equals(<dynamic, dynamic>{'keep': 1}));
        expect(Utils.getOverflowGeneratedIndices(unmodTest), isNull);
      }
    });

    test(
        'caller-supplied value-equality or unmodifiable generatedKeyRefs are normalized to identity sets (Astra Low 2)',
        () {
      final String kA = _fresh(idx.toString());
      final String kB = _fresh(idx.toString());

      // Unmodifiable set on identity map works cleanly on both VM and JS.
      final Map<String, dynamic> unmodId = Map<String, dynamic>.identity()
        ..[kA] = const Undefined()
        ..['keep'] = 'ok';
      Utils.markOverflowBigInt(
        unmodId,
        idx,
        generatedIndices: <BigInt>{idx},
        generatedKeyRefs: Set<String>.unmodifiable(<String>[kA]),
      );
      Utils.compact(unmodId);
      expect(unmodId, equals(<String, dynamic>{'keep': 'ok'}));
      expect(Utils.getOverflowGeneratedIndices(unmodId), isNull);
      expect(Utils.getOverflowGeneratedKeyRefs(unmodId), isNull);

      if (!hasDistinctStrings) return;

      // Value-equality Set {kA} must NOT match kB by value.
      final Map<String, dynamic> raw1 = Map<String, dynamic>.identity()
        ..[kA] = 'gen'
        ..[kB] = const Undefined();
      Utils.markOverflowBigInt(
        raw1,
        idx,
        generatedIndices: <BigInt>{idx},
        generatedKeyRefs: <String>{kA},
      );
      Utils.compact(raw1);
      expect(raw1.length, equals(1));
      expect(raw1[kA], equals('gen'));
      expect(Utils.getOverflowGeneratedIndices(raw1), equals(<BigInt>{idx}));
      expect(
        identical(Utils.getOverflowGeneratedKeyRefs(raw1)!.single, kA),
        isTrue,
      );

      // Deleting kA and leaving kB explicit: copyMap & scalar shift must not
      // misclassify kB as generated even when caller passed value-equality {kA}.
      final Map<String, dynamic> raw2 = Map<String, dynamic>.identity()
        ..['0'] = 'first'
        ..[kB] = 'explicit';
      Utils.markOverflowBigInt(
        raw2,
        idx,
        generatedIndices: <BigInt>{idx},
        generatedKeyRefs: <String>{kA},
      );
      final Map<dynamic, dynamic> copied = Utils.copyMap(raw2);
      expect(Utils.getOverflowGeneratedIndices(copied), isNull);
      expect(Utils.getOverflowGeneratedKeyRefs(copied), isNull);

      final Map<dynamic, dynamic> shifted =
          Utils.merge('head', raw2) as Map<dynamic, dynamic>;
      expect(shifted[kB], equals('explicit'));
      expect(Utils.getOverflowGeneratedIndices(shifted), isNull);
    });

    test(
        'closure-based custom identity map drains refs cleanly without resurrecting orphan indices (Opus L1)',
        () {
      if (!hasDistinctStrings) return;

      final BigInt idx2 = idx + BigInt.one;
      final String kGen1 = _fresh(idx.toString());
      final String kExp2 = _fresh(idx2.toString());
      final Map<String, dynamic> custom = LinkedHashMap<String, dynamic>(
        equals: (final String a, final String b) => identical(a, b),
        hashCode: (final String k) => identityHashCode(k),
      )
        ..[kGen1] = const Undefined()
        ..[kExp2] = 'explicit';

      Utils.markOverflowBigInt(
        custom,
        idx2,
        generatedIndices: <BigInt>{idx, idx2},
        generatedKeyRefs: Set<String>.identity()..add(kGen1),
      );

      // Compacting removes kGen1 and drains generatedKeyRefs; orphan idx2
      // MUST NOT survive to resurrect under value matching.
      Utils.compact(custom);
      expect(custom.length, equals(1));
      expect(custom[kExp2], equals('explicit'));
      expect(Utils.getOverflowGeneratedIndices(custom), isNull);
      expect(Utils.getOverflowGeneratedKeyRefs(custom), isNull);

      final Map<dynamic, dynamic> copied = Utils.copyMap(custom);
      expect(copied[kExp2], equals('explicit'));
      expect(Utils.getOverflowGeneratedIndices(copied), isNull);
      expect(Utils.getOverflowGeneratedKeyRefs(copied), isNull);
    });
  });
}
