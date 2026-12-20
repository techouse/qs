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
  });
}
