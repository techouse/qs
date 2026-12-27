import 'dart:collection' show HashMap, LinkedHashMap, MapBase, SplayTreeMap;

import 'package:qs_dart/qs_dart.dart';
import 'package:qs_dart/src/models/undefined.dart';
import 'package:qs_dart/src/utils.dart';
import 'package:test/test.dart';

String _fresh(final String s) => String.fromCharCodes(s.codeUnits);

final class _CountingMap<K, V> extends MapBase<K, V> {
  _CountingMap(this._inner);

  final Map<K, V> _inner;
  int keyScans = 0;
  int keyVisits = 0;

  void resetCounts() {
    keyScans = 0;
    keyVisits = 0;
  }

  @override
  int get length => _inner.length;

  @override
  bool containsKey(final Object? key) => _inner.containsKey(key);

  @override
  V? operator [](final Object? key) => _inner[key];

  @override
  void operator []=(final K key, final V value) {
    _inner[key] = value;
  }

  @override
  void clear() => _inner.clear();

  @override
  Iterable<K> get keys => _CountingKeys<K>(this, _inner.keys);

  @override
  V? remove(final Object? key) => _inner.remove(key);
}

final class _CountingKeys<K> extends Iterable<K> {
  _CountingKeys(this._owner, this._inner);

  final _CountingMap<K, dynamic> _owner;
  final Iterable<K> _inner;

  @override
  Iterator<K> get iterator {
    _owner.keyScans++;
    return _CountingIterator<K>(_owner, _inner.iterator);
  }
}

final class _CountingIterator<K> implements Iterator<K> {
  _CountingIterator(this._owner, this._inner);

  final _CountingMap<K, dynamic> _owner;
  final Iterator<K> _inner;

  @override
  K get current => _inner.current;

  @override
  bool moveNext() {
    final bool hasNext = _inner.moveNext();
    if (hasNext) _owner.keyVisits++;
    return hasNext;
  }
}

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
        }
      }

      // Even if the source reuses the original deleted `key` reference
      // without an intervening compact (with a '0' slot present), writing the
      // absent explicit key must invalidate the stale ref so compaction,
      // copyMap, and a subsequent scalar prepend keep BOTH entries explicit
      // at `idx` (Astra Recheck Medium).
      for (final bool reuse in <bool>[false, true]) {
        final Map<String, dynamic> m = Utils.markOverflowBigInt(
          Map<String, dynamic>.identity(),
          Utils.maxSafeArrayIndex,
        );
        Utils.combine(m, 'generated');
        final String deletedGen = m.keys.single;
        m.remove(deletedGen);
        m[_fresh(deletedGen)] = 'explicit';
        m['0'] = 'zero';

        final Map<String, dynamic> r = Utils.merge(
          m,
          <String, dynamic>{deletedGen: 'other'},
          const DecodeOptions(),
          null,
          true,
          reuse ? (Set<Object>.identity()..add(m)) : null,
          Map<Object, Object>.identity(),
        ) as Map<String, dynamic>;
        expect(r.length, equals(3), reason: 'reuse=$reuse');
        expect(Utils.getOverflowGeneratedIndices(r), isNull,
            reason: 'pre-compact reuse=$reuse');
        expect(Utils.getOverflowGeneratedKeyRefs(r), isNull,
            reason: 'pre-compact reuse=$reuse');

        Utils.compact(r);
        expect(Utils.getOverflowGeneratedIndices(r), isNull,
            reason: 'post-compact reuse=$reuse');
        expect(Utils.getOverflowGeneratedKeyRefs(r), isNull,
            reason: 'post-compact reuse=$reuse');

        final Map<dynamic, dynamic> copied = Utils.copyMap(r);
        expect(Utils.getOverflowGeneratedIndices(copied), isNull,
            reason: 'copyMap reuse=$reuse');

        final Map<dynamic, dynamic> prepended =
            Utils.merge('head', r) as Map<dynamic, dynamic>;
        expect(prepended['0'], equals('head'));
        expect(prepended['1'], equals('zero'));
        final List<dynamic> atIdx = prepended.entries
            .where(
                (final MapEntry<dynamic, dynamic> e) => e.key == idx.toString())
            .map((final MapEntry<dynamic, dynamic> e) => e.value)
            .toList();
        expect(atIdx, equals(<dynamic>['explicit', 'other']),
            reason: 'reuse=$reuse');
        expect(
          prepended.keys.contains((idx + BigInt.one).toString()),
          isFalse,
          reason: 'reuse=$reuse must not shift explicit entry',
        );
      }

      // Second live generated reference with the same text is preserved when a
      // deleted generated reference is written as explicit, AND a genuine
      // generated source key re-records provenance cleanly.
      for (final bool reuse in <bool>[false, true]) {
        final String a1 = _fresh(idx.toString());
        final String a2 = _fresh(idx.toString());
        final Map<String, dynamic> m = Map<String, dynamic>.identity()
          ..['0'] = 'zero'
          ..[a2] = 'gen2';
        Utils.markOverflowBigInt(
          m,
          idx,
          generatedIndices: <BigInt>{idx},
          generatedKeyRefs: Set<String>.identity()
            ..add(a1)
            ..add(a2),
        );
        // Pure-identity source writes deleted a1 explicitly alongside live a2.
        final Map<String, dynamic> src = Map<String, dynamic>.identity()
          ..[a1] = 'explicit_other';
        final Map<String, dynamic> r = Utils.merge(
          m,
          src,
          const DecodeOptions(),
          null,
          true,
          reuse ? (Set<Object>.identity()..add(m)) : null,
          Map<Object, Object>.identity(),
        ) as Map<String, dynamic>;
        Utils.compact(r);
        expect(Utils.getOverflowGeneratedIndices(r), equals(<BigInt>{idx}));
        expect(
          identical(Utils.getOverflowGeneratedKeyRefs(r)!.single, a2),
          isTrue,
        );
        final Map<dynamic, dynamic> prepended =
            Utils.merge('head', r) as Map<dynamic, dynamic>;
        expect(prepended[a1], equals('explicit_other'));
        expect(
          prepended.entries
              .singleWhere((final MapEntry<dynamic, dynamic> e) =>
                  e.key == (idx + BigInt.one).toString())
              .value,
          equals('gen2'),
        );

        // Genuine generated source key control: a1 is genuinely generated in
        // `genSrc`, so merging it into reused `mGen` keeps `a1` generated.
        final Map<String, dynamic> mGen = Utils.markOverflowBigInt(
          Map<String, dynamic>.identity(),
          Utils.maxSafeArrayIndex,
        );
        Utils.combine(mGen, 'old_gen');
        final String oldKey = mGen.keys.single;
        mGen.remove(oldKey);
        mGen[_fresh(oldKey)] = 'explicit';
        mGen['0'] = 'zero';
        final Map<String, dynamic> genSrc = Map<String, dynamic>.identity()
          ..[oldKey] = 'from_source_gen';
        Utils.markOverflowBigInt(
          genSrc,
          idx,
          generatedIndices: <BigInt>{idx},
          generatedKeyRefs: Set<String>.identity()..add(oldKey),
        );
        final Map<String, dynamic> rGen = Utils.merge(
          mGen,
          genSrc,
          const DecodeOptions(),
          null,
          true,
          reuse ? (Set<Object>.identity()..add(mGen)) : null,
          Map<Object, Object>.identity(),
        ) as Map<String, dynamic>;
        Utils.compact(rGen);
        expect(Utils.getOverflowGeneratedIndices(rGen), equals(<BigInt>{idx}));
        expect(
          identical(Utils.getOverflowGeneratedKeyRefs(rGen)!.single, oldKey),
          isTrue,
        );
        final Map<dynamic, dynamic> prependedGen =
            Utils.merge('head', rGen) as Map<dynamic, dynamic>;
        expect(
          prependedGen.entries
              .singleWhere((final MapEntry<dynamic, dynamic> e) =>
                  e.key == (idx + BigInt.one).toString())
              .value,
          equals('from_source_gen'),
        );
      }

      // Plain value-based reused overflow map also invalidates a stale
      // generated index on absent-key write (symmetry with copied path).
      for (final bool reuse in <bool>[false, true]) {
        final Map<String, dynamic> plain = Utils.markOverflowBigInt(
          <String, dynamic>{},
          Utils.maxSafeArrayIndex,
        );
        Utils.combine(plain, 'generated');
        final String key = plain.keys.single;
        plain.remove(key);
        plain['0'] = 'zero';
        final Map<String, dynamic> rPlain = Utils.merge(
          plain,
          <String, dynamic>{key: 'explicit_other'},
          const DecodeOptions(),
          null,
          true,
          reuse ? (Set<Object>.identity()..add(plain)) : null,
          Map<Object, Object>.identity(),
        ) as Map<String, dynamic>;
        Utils.compact(rPlain);
        expect(Utils.getOverflowGeneratedIndices(rPlain), isNull,
            reason: 'plain reuse=$reuse');
        final Map<dynamic, dynamic> prependedPlain =
            Utils.merge('head', rPlain) as Map<dynamic, dynamic>;
        expect(prependedPlain[key], equals('explicit_other'));
        expect(
          prependedPlain.containsKey((idx + BigInt.one).toString()),
          isFalse,
        );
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
        'ordinary typed, HashMap, SplayTreeMap, and exotic value-equality maps ignore attached generatedKeyRefs (Astra Low 1 & Opus L1)',
        () {
      final String kA = _fresh(idx.toString());
      final String kB = _fresh(idx.toString());

      for (final Map<dynamic, dynamic> Function() factory
          in <Map<dynamic, dynamic> Function()>[
        () => <String, dynamic>{},
        () => <dynamic, dynamic>{},
        () => <String, Object?>{},
        () => <String, Object>{},
        () => <String, String>{},
        () => HashMap<String, dynamic>(),
        () => SplayTreeMap<String, dynamic>(),
      ]) {
        for (final Set<String> Function() refFactory
            in <Set<String> Function()>[
          () => Set<String>.identity()..add(kA),
          () => <String>{kA},
          () => Set<String>.unmodifiable(<String>[kA]),
        ]) {
          final Map<dynamic, dynamic> plain = factory()
            ..['0'] = 'first'
            ..[kA] = 'gen';
          Utils.markOverflowBigInt(
            plain,
            idx,
            generatedIndices: <BigInt>{idx},
            generatedKeyRefs: refFactory(),
          );
          expect(
              Utils.getOverflowGeneratedIndices(plain), equals(<BigInt>{idx}));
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
          expect(Utils.getOverflowGeneratedIndices(decoded),
              equals(<BigInt>{idx}));
        }

        // Unmodifiable generatedKeyRefs on an ordinary map does not throw during compact.
        if (factory() is Map<String, String>) continue;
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

      // Exotic typed value-equality map (not in `_ordinaryValueMapTypes`) and
      // `Map.unmodifiable` also stay value-based via the read-only probe on VM.
      if (hasDistinctStrings) {
        final DateTime t0 = DateTime.utc(2026);
        final DateTime t1 = DateTime.utc(2027);
        final Map<String, DateTime> exotic = <String, DateTime>{
          '0': t0,
          kA: t1,
        };
        Utils.markOverflowBigInt(
          exotic,
          idx,
          generatedIndices: <BigInt>{idx},
          generatedKeyRefs: Set<String>.identity()..add(kA),
        );
        expect(Utils.getOverflowGeneratedKeyRefs(exotic), isNull);
        exotic.remove(kA);
        exotic[kB] = t1;
        final Map<dynamic, dynamic> shiftedExotic =
            Utils.merge('head', exotic) as Map<dynamic, dynamic>;
        expect(shiftedExotic[(idx + BigInt.one).toString()], equals(t1));

        final Map<String, dynamic> unmodPlain =
            Map<String, dynamic>.unmodifiable(<String, dynamic>{
          '0': 'first',
          kB: 'new',
        });
        Utils.markOverflowBigInt(
          unmodPlain,
          idx,
          generatedIndices: <BigInt>{idx},
          generatedKeyRefs: Set<String>.identity()..add(kA),
        );
        expect(Utils.getOverflowGeneratedKeyRefs(unmodPlain), isNull);
        expect(
          Utils.getOverflowGeneratedIndices(Utils.copyMap(unmodPlain)),
          equals(<BigInt>{idx}),
        );
      }
    });

    test(
        'markOverflowBigInt defensively copies caller sets so appends and unmodifiable sets stay isolated (Opus L2)',
        () {
      final String kA = _fresh(idx.toString());
      final Set<BigInt> callerGens = <BigInt>{idx};
      final Set<String> callerRefs = Set<String>.identity()..add(kA);
      final Map<String, dynamic> m = Map<String, dynamic>.identity()
        ..[kA] = 'first';
      Utils.markOverflowBigInt(
        m,
        idx,
        generatedIndices: callerGens,
        generatedKeyRefs: callerRefs,
      );
      Utils.combine(m, 'second');
      expect(callerGens, equals(<BigInt>{idx}));
      expect(callerRefs, hasLength(1));
      expect(
        Utils.getOverflowGeneratedIndices(m),
        equals(<BigInt>{idx, idx + BigInt.one}),
      );

      // Unmodifiable generatedIndices + generatedKeyRefs work across combine,
      // reused merge, and compact without throwing UnsupportedError.
      final Map<String, dynamic> mUnmod = Map<String, dynamic>.identity()
        ..[kA] = 'first'
        ..['hole'] = const Undefined();
      Utils.markOverflowBigInt(
        mUnmod,
        idx,
        generatedIndices: Set<BigInt>.unmodifiable(<BigInt>[idx]),
        generatedKeyRefs: Set<String>.unmodifiable(<String>[kA]),
      );
      Utils.combine(mUnmod, 'second');
      expect(
        Utils.getOverflowGeneratedIndices(mUnmod),
        equals(<BigInt>{idx, idx + BigInt.one}),
      );
      Utils.compact(mUnmod);
      expect(mUnmod.containsKey('hole'), isFalse);
      expect(
        Utils.getOverflowGeneratedIndices(mUnmod),
        equals(<BigInt>{idx, idx + BigInt.one}),
      );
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

    test(
        'reused uncached identity maps (closure LinkedHashMap & Map<String, String?>.identity) retain sticky ref mode across drain and genuine source/combine writes (Astra Recheck #2 Medium & Opus M1)',
        () {
      if (!hasDistinctStrings) return;

      for (final Map<String, dynamic> Function() factory
          in <Map<String, dynamic> Function()>[
        () => LinkedHashMap<String, dynamic>(
              equals: (final String x, final String y) => identical(x, y),
              hashCode: identityHashCode,
            ),
        () => Map<String, String?>.identity(),
      ]) {
        for (final bool reuse in <bool>[false, true]) {
          final String a = _fresh(idx.toString());
          final String b = _fresh(a);
          final Map<String, dynamic> m = factory()
            ..['0'] = 'zero'
            ..[a] = 'old'
            ..[_fresh(a)] = 'second';
          Utils.markOverflowBigInt(
            m,
            idx,
            generatedIndices: <BigInt>{idx},
            generatedKeyRefs: <String>{a},
          );
          m.remove(a);
          m[b] = 'explicit';

          final Map<String, dynamic> src = Utils.markOverflowBigInt(
            Map<String, dynamic>.identity()..[a] = 'source',
            idx,
            generatedIndices: <BigInt>{idx},
            generatedKeyRefs: <String>{a},
          );
          final Map<dynamic, dynamic> r = Utils.merge(
            m,
            src,
            const DecodeOptions(),
            null,
            true,
            reuse ? (Set<Object>.identity()..add(m)) : null,
            Map<Object, Object>.identity(),
          ) as Map<dynamic, dynamic>;

          // Confirm reuse actually reused `m` when requested (not widened).
          if (reuse) {
            expect(identical(m, r), isTrue);
          }
          final Set<String>? refsAfterMerge =
              Utils.getOverflowGeneratedKeyRefs(r);
          expect(refsAfterMerge, isNotNull, reason: 'reuse=$reuse');
          expect(refsAfterMerge, hasLength(1));
          expect(identical(refsAfterMerge!.single, a), isTrue);

          Utils.compact(r as Map<String, dynamic>);
          for (final Map<dynamic, dynamic> candidate in <Map<dynamic, dynamic>>[
            r,
            Utils.copyMap(r),
          ]) {
            final Map<dynamic, dynamic> prepended =
                Utils.merge('head', candidate) as Map<dynamic, dynamic>;
            expect(prepended['0'], equals('head'));
            expect(prepended['1'], equals('zero'));
            final List<dynamic> atIdx = prepended.entries
                .where((final MapEntry<dynamic, dynamic> e) =>
                    e.key == idx.toString())
                .map((final MapEntry<dynamic, dynamic> e) => e.value)
                .toList();
            expect(atIdx, equals(<dynamic>['second', 'explicit']));
            expect(
              prepended.entries
                  .singleWhere((final MapEntry<dynamic, dynamic> e) =>
                      e.key == (idx + BigInt.one).toString())
                  .value,
              equals('source'),
            );
            expect(
              prepended.keys.contains((idx + BigInt.two).toString()),
              isFalse,
            );
          }
        }

        // Also test direct reuse of Map<String, String?>.identity() with a
        // matching Map<String, String?>.identity() source so `canReuseMap` is
        // genuinely true (`identical(m, r) == true`).
        if (factory() is Map<String, String?>) {
          final String a = _fresh(idx.toString());
          final String b = _fresh(a);
          final Map<String, String?> m = Map<String, String?>.identity()
            ..['0'] = 'zero'
            ..[a] = 'old'
            ..[_fresh(a)] = 'second';
          Utils.markOverflowBigInt(
            m,
            idx,
            generatedIndices: <BigInt>{idx},
            generatedKeyRefs: <String>{a},
          );
          m.remove(a);
          m[b] = 'explicit';
          final Map<String, String?> src = Utils.markOverflowBigInt(
            Map<String, String?>.identity()..[a] = 'source',
            idx,
            generatedIndices: <BigInt>{idx},
            generatedKeyRefs: <String>{a},
          );
          final Map<dynamic, dynamic> r = Utils.merge(
            m,
            src,
            const DecodeOptions(),
            null,
            true,
            Set<Object>.identity()..add(m),
            Map<Object, Object>.identity(),
          ) as Map<dynamic, dynamic>;
          expect(identical(m, r), isTrue);
          expect(
            identical(Utils.getOverflowGeneratedKeyRefs(r)!.single, a),
            isTrue,
          );
          Utils.compact(r as Map<String, dynamic>);
          final Map<dynamic, dynamic> prepended =
              Utils.merge('head', r) as Map<dynamic, dynamic>;
          expect(
            prepended.entries
                .where((final MapEntry<dynamic, dynamic> e) =>
                    e.key == idx.toString())
                .map((final MapEntry<dynamic, dynamic> e) => e.value)
                .toList(),
            equals(<dynamic>['second', 'explicit']),
          );
          expect(
            prepended.entries
                .singleWhere((final MapEntry<dynamic, dynamic> e) =>
                    e.key == (idx + BigInt.one).toString())
                .value,
            equals('source'),
          );
        }

        // Opus Probe Q: after draining the final ref via invalidation, a later
        // `Utils.combine` must STILL record exact generatedKeyRefs so an equal
        // explicit twin stays unshifted.
        final String a = _fresh(idx.toString());
        final Map<String, dynamic> m2 = factory()
          ..['0'] = 'zero'
          ..[a] = 'old'
          ..[_fresh(a)] = 'twin';
        Utils.markOverflowBigInt(
          m2,
          idx,
          generatedIndices: <BigInt>{idx},
          generatedKeyRefs: <String>{a},
        );
        m2.remove(a);
        Utils.compact(m2);
        expect(Utils.getOverflowGeneratedIndices(m2), isNull);
        expect(Utils.getOverflowGeneratedKeyRefs(m2), isNull);

        Utils.combine(m2, 'later_gen');
        final BigInt nextIdx = idx + BigInt.one;
        final String nextGenKey = m2.keys
            .cast<String>()
            .singleWhere((final String k) => k == nextIdx.toString());
        expect(
          identical(Utils.getOverflowGeneratedKeyRefs(m2)!.single, nextGenKey),
          isTrue,
        );
        final String expTwin = _fresh(nextGenKey);
        m2[expTwin] = 'explicit_twin';
        final Map<dynamic, dynamic> shifted =
            Utils.merge('head', m2) as Map<dynamic, dynamic>;
        expect(shifted[expTwin], equals('explicit_twin'));
        expect(
          shifted.entries
              .singleWhere((final MapEntry<dynamic, dynamic> e) =>
                  e.key == (nextIdx + BigInt.one).toString())
              .value,
          equals('later_gen'),
        );
      }
    });

    test(
        'empty or 1-char-key exotic ordinary maps drop inconclusive refs and stay value-based (Astra Recheck #2 Low & Opus L1)',
        () {
      final String kA = _fresh(idx.toString());
      final DateTime t0 = DateTime.utc(2019);
      final DateTime t1 = DateTime.utc(2020);

      for (final Map<String, DateTime> Function() factory
          in <Map<String, DateTime> Function()>[
        () => <String, DateTime>{'0': t0},
        () => <String, DateTime>{},
      ]) {
        final Map<String, DateTime> m = factory();
        Utils.markOverflowBigInt(
          m,
          idx,
          generatedIndices: <BigInt>{idx},
          generatedKeyRefs: <String>{kA},
        );
        expect(Utils.getOverflowGeneratedKeyRefs(m), isNull);
        m['0'] = t0;
        m[_fresh(kA)] = t1;

        expect(
          Utils.getOverflowGeneratedIndices(Utils.copyMap(m)),
          equals(<BigInt>{idx}),
        );
        expect(
          Utils.getOverflowGeneratedIndices(
            QS.decode(<String, dynamic>{'a': m})['a'] as Map<dynamic, dynamic>,
          ),
          equals(<BigInt>{idx}),
        );
        final Map<dynamic, dynamic> shifted =
            Utils.merge('head', m) as Map<dynamic, dynamic>;
        expect(shifted['0'], equals('head'));
        expect(shifted['1'], equals(t0));
        expect(shifted[(idx + BigInt.one).toString()], equals(t1));
      }
    });

    test(
        'unlisted ordinary typed maps negatively cache value equality and avoid prefix rescans on append and conflict merge (Astra Recheck #3 Medium & Opus I1)',
        () {
      final DateTime v = DateTime.utc(2000);

      for (final int k in <int>[64, 256, 1024]) {
        // 1. Overflow append above maxSafeArrayIndex with integer prefix:
        // at most one bounded occupancy check before the first multi-char slot,
        // then negative caching eliminates all further key scans (linear O(k)).
        final _CountingMap<dynamic, DateTime> intAppend =
            _CountingMap<dynamic, DateTime>(
          <dynamic, DateTime>{for (int i = 0; i < k; i++) i: v},
        );
        Utils.markOverflowBigInt(intAppend, Utils.maxSafeArrayIndex);
        intAppend.resetCounts();
        Utils.combine(intAppend, List<DateTime>.filled(k, v));
        expect(Utils.getOverflowGeneratedIndices(intAppend)?.length, equals(k));
        expect(intAppend.keyScans, equals(hasDistinctStrings ? 1 : 0),
            reason: 'intAppend k=$k');
        expect(intAppend.keyVisits, equals(hasDistinctStrings ? k : 0),
            reason: 'intAppend k=$k');
        intAppend.resetCounts();
        Utils.combine(intAppend, List<DateTime>.filled(k, v));
        expect(intAppend.keyScans, equals(0), reason: 'intAppend2 k=$k');
        expect(intAppend.keyVisits, equals(0), reason: 'intAppend2 k=$k');

        // 2. Overflow append above maxSafeArrayIndex with 1-char String prefix:
        // classified on the first key during markOverflowBigInt, so combine
        // performs zero key scans (0 scans / 0 visits).
        final _CountingMap<String, DateTime> charAppend =
            _CountingMap<String, DateTime>(
          <String, DateTime>{
            for (int i = 0; i < k; i++) String.fromCharCode(256 + i): v,
          },
        );
        Utils.markOverflowBigInt(charAppend, Utils.maxSafeArrayIndex);
        charAppend.resetCounts();
        Utils.combine(charAppend, List<DateTime>.filled(k, v));
        expect(
            Utils.getOverflowGeneratedIndices(charAppend)?.length, equals(k));
        expect(charAppend.keyScans, equals(0), reason: 'charAppend k=$k');
        expect(charAppend.keyVisits, equals(0), reason: 'charAppend k=$k');
        charAppend.resetCounts();
        Utils.combine(charAppend, List<DateTime>.filled(k, v));
        expect(charAppend.keyScans, equals(0), reason: 'charAppend2 k=$k');
        expect(charAppend.keyVisits, equals(0), reason: 'charAppend2 k=$k');

        // 3. Conflict merge with integer prefix and increasing numeric keys:
        // linear key scans (no per-key prefix rescan) and actual reuse.
        final _CountingMap<dynamic, DateTime> conflictTarget =
            _CountingMap<dynamic, DateTime>(
          <dynamic, DateTime>{for (int i = 0; i < k; i++) i: v},
        );
        Utils.markConflict(conflictTarget, BigInt.zero);
        conflictTarget.resetCounts();
        final Map<String, DateTime> src = <String, DateTime>{
          for (int i = 0; i < k; i++) '${i + 10}': v,
        };
        final Map<dynamic, dynamic> merged = Utils.merge(
          conflictTarget,
          src,
          const DecodeOptions(),
          null,
          true,
          Set<Object>.identity()..add(conflictTarget),
          Map<Object, Object>.identity(),
        ) as Map<dynamic, dynamic>;
        expect(identical(conflictTarget, merged), isTrue);
        expect(conflictTarget.length, equals(k * 2));
        expect(conflictTarget.keyScans, lessThanOrEqualTo(2),
            reason: 'conflict k=$k');
        expect(conflictTarget.keyVisits, lessThanOrEqualTo(k * 2),
            reason: 'conflict k=$k');

        // 4. Repeated scalar conflict appends (merge_start.dart _setConflictIndex):
        // at most one bounded occupancy check before the first multi-char slot.
        final _CountingMap<dynamic, DateTime> scalarConflict =
            _CountingMap<dynamic, DateTime>(
          <dynamic, DateTime>{for (int i = 0; i < k; i++) i: v},
        );
        Utils.markConflict(scalarConflict, BigInt.from(10));
        scalarConflict.resetCounts();
        for (int i = 0; i < 32; i++) {
          final Map<dynamic, dynamic> out = Utils.merge(
            scalarConflict,
            v,
            const DecodeOptions(),
            null,
            true,
            Set<Object>.identity()..add(scalarConflict),
            Map<Object, Object>.identity(),
          ) as Map<dynamic, dynamic>;
          expect(identical(scalarConflict, out), isTrue);
        }
        expect(scalarConflict.keyScans, equals(hasDistinctStrings ? 1 : 0),
            reason: 'scalarConflict k=$k');
        expect(scalarConflict.keyVisits, equals(hasDistinctStrings ? k : 0),
            reason: 'scalarConflict k=$k');
      }

      // 5. Late identity classification control: an initially integer-prefix
      // uncached identity map still switches to exact ref mode on its first
      // generated key write with at most one bounded occupancy check.
      if (hasDistinctStrings) {
        for (final Map<dynamic, DateTime> Function() factory
            in <Map<dynamic, DateTime> Function()>[
          () => Map<dynamic, DateTime>.identity()..[0] = v,
          () => LinkedHashMap<dynamic, DateTime>(
                equals: (final dynamic a, final dynamic b) => identical(a, b),
                hashCode: identityHashCode,
              )..[0] = v,
        ]) {
          final _CountingMap<dynamic, DateTime> idMap =
              _CountingMap<dynamic, DateTime>(factory());
          Utils.markOverflowBigInt(idMap, Utils.maxSafeArrayIndex);
          idMap.resetCounts();

          Utils.combine(idMap, v);
          expect(idMap.keyScans, equals(1));
          expect(idMap.keyVisits, equals(1));
          final String genKey = idMap.keys
              .whereType<String>()
              .singleWhere((final String s) => s == idx.toString());
          expect(
            identical(Utils.getOverflowGeneratedKeyRefs(idMap)!.single, genKey),
            isTrue,
          );
          final DateTime vExplicit = DateTime.utc(2025);
          final String expTwin = _fresh(genKey);
          idMap['0'] = v;
          idMap[expTwin] = vExplicit;
          final Map<dynamic, dynamic> shifted =
              Utils.merge('head', idMap) as Map<dynamic, dynamic>;
          expect(shifted[expTwin], equals(vExplicit));
          expect(
            shifted.entries
                .singleWhere((final MapEntry<dynamic, dynamic> e) =>
                    e.key == (idx + BigInt.one).toString())
                .value,
            equals(v),
          );
        }
      }
    });

    test(
        'unclassified identity maps resolve late multi-char occupied slots across scalar, merge, re-mark, and combine paths (Astra Recheck #4 Medium & Opus I2)',
        () {
      final List<Map<String, String?> Function()> factories =
          <Map<String, String?> Function()>[
        () => Map<String, String?>.identity(),
        () => LinkedHashMap<String, String?>(
              equals: (final String a, final String b) => identical(a, b),
              hashCode: identityHashCode,
            ),
      ];

      for (final Map<String, String?> Function() factory in factories) {
        // 1. Astra Recheck #4 exact scalar reproducer: mark at 8, late 10,
        // append 9 (1-char), append -> must skip occupied 10 and pick 11.
        final Map<String, String?> m1 = factory()..['8'] = 'eight';
        Utils.markConflict(m1, BigInt.from(8));
        m1[_fresh('10')] = 'reserved';
        expect(identical(m1, Utils.merge(m1, 'nine')), isTrue);
        expect(identical(m1, Utils.merge(m1, 'appended')), isTrue);
        expect(m1.keys.toList(), equals(<String>['8', '10', '9', '11']));
        expect(m1.values.toList(),
            equals(<String?>['eight', 'reserved', 'nine', 'appended']));

        // 2. Reused map merge writes 9 via _applyPostKeyMetadata, then scalar
        // append must skip late 10 and pick 11.
        final Map<String, String?> m2 = factory()..['8'] = 'eight';
        Utils.markConflict(m2, BigInt.from(8));
        m2[_fresh('10')] = 'reserved';
        final Map<dynamic, dynamic> r2 = Utils.merge(
          m2,
          <String, String?>{'9': 'nine'},
          const DecodeOptions(),
          null,
          true,
          Set<Object>.identity()..add(m2),
          Map<Object, Object>.identity(),
        ) as Map<dynamic, dynamic>;
        expect(identical(m2, r2), isTrue);
        expect(identical(m2, Utils.merge(m2, 'appended')), isTrue);
        expect(m2.keys.toList(), equals(<String>['8', '10', '9', '11']));

        // 3. Explicit Utils.markConflict re-mark after late 10/12 (Opus I2):
        final Map<String, String?> m3 = factory()..['8'] = 'eight';
        Utils.markConflict(m3, BigInt.from(8));
        m3[_fresh('10')] = 'reserved';
        m3['9'] = 'nine';
        Utils.markConflict(m3, BigInt.from(9));
        expect(identical(m3, Utils.merge(m3, 'appended')), isTrue);
        expect(m3.keys.toList(), equals(<String>['8', '10', '9', '11']));

        // 4. Direct late insertion control (no intermediate 1-char update) and
        // stepping from occupied 1-char '9' into multi-char '10':
        final Map<String, String?> m4 = factory()..['9'] = 'nine';
        Utils.markConflict(m4, BigInt.from(9));
        m4[_fresh('10')] = 'reserved';
        expect(identical(m4, Utils.merge(m4, 'appended')), isTrue);
        expect(m4.keys.toList(), equals(<String>['9', '10', '11']));

        final Map<String, String?> m4b = factory()
          ..['8'] = 'eight'
          ..['9'] = 'nine';
        Utils.markConflict(m4b, BigInt.from(8));
        m4b[_fresh('10')] = 'reserved';
        expect(identical(m4b, Utils.merge(m4b, 'appended')), isTrue);
        expect(m4b.keys.toList(), equals(<String>['8', '9', '10', '11']));

        // 5. Multi-item Utils.combine and overflow-map _appendOverflow with
        // late '10' and '12': promotion during item 1 upgrades exactKeys for
        // item 2 too.
        final Map<String, String?> m5 = factory()..['8'] = 'eight';
        Utils.markOverflowBigInt(m5, BigInt.from(8));
        m5[_fresh('10')] = 'reserved10';
        m5[_fresh('12')] = 'reserved12';
        Utils.combine(m5, <String>['nine', 'eleven', 'thirteen']);
        expect(
          m5.keys.toList(),
          equals(<String>['8', '10', '12', '9', '11', '13']),
        );

        final Map<String, String?> m6 = factory()..['8'] = 'eight';
        Utils.markOverflowBigInt(m6, BigInt.from(8));
        m6[_fresh('10')] = 'reserved10';
        m6[_fresh('12')] = 'reserved12';
        final Map<String, dynamic> srcOvf = Utils.markOverflow(
          <String, dynamic>{'0': 'nine', '1': 'eleven', '2': 'thirteen'},
          2,
        );
        Utils.combine(m6, srcOvf);
        expect(
          m6.keys.toList(),
          equals(<String>['8', '10', '12', '9', '11', '13']),
        );

        // 6. Overflow scalar append (merge_start.dart:275) and reused
        // overflow-map list collision append (merge_iter.dart:110):
        final Map<String, String?> m7 = factory()..['8'] = 'eight';
        Utils.markOverflowBigInt(m7, BigInt.from(8));
        m7[_fresh('10')] = 'reserved';
        expect(identical(m7, Utils.merge(m7, 'nine')), isTrue);
        expect(identical(m7, Utils.merge(m7, 'appended')), isTrue);
        expect(m7.keys.toList(), equals(<String>['8', '10', '9', '11']));

        final Map<String, String?> m8 = factory()
          ..['0'] = 'zero'
          ..['1'] = 'one'
          ..['8'] = 'eight';
        Utils.markOverflowBigInt(m8, BigInt.from(8));
        m8[_fresh('10')] = 'reserved';
        final Map<dynamic, dynamic> r8 = Utils.merge(
          m8,
          <String>['collide0', 'collide1'],
          const DecodeOptions(),
          null,
          true,
          Set<Object>.identity()..add(m8),
          Map<Object, Object>.identity(),
        ) as Map<dynamic, dynamic>;
        expect(identical(m8, r8), isTrue);
        expect(
          m8.keys.toList(),
          equals(<String>['0', '1', '8', '10', '9', '11']),
        );
      }
    });

    test(
        'fresh non-canonical single-digit keys are never duplicated and enforce strict listLimit across conflict and combine paths (Astra Recheck #5 Medium & Opus L1)',
        () {
      final List<Map<String, String?> Function()> factories =
          <Map<String, String?> Function()>[
        () => Map<String, String?>.identity(),
        () => LinkedHashMap<String, String?>(
              equals: (final String a, final String b) => identical(a, b),
              hashCode: identityHashCode,
            ),
      ];

      for (final Map<String, String?> Function() factory in factories) {
        // 1. Astra Recheck #5 exact reproducer (with and without 'aa' sample,
        // both unlimited and strict listLimit=10 rejecting without mutation):
        for (final bool withSample in <bool>[true, false]) {
          final Map<String, String?> mLim = factory()..['7'] = 'seven';
          Utils.markConflict(mLim, BigInt.from(7));
          mLim[String.fromCharCodes(const <int>[57])] = 'reserved';
          if (withSample) {
            mLim[String.fromCharCodes(const <int>[97, 97])] = 'sample';
          }
          expect(identical(mLim, Utils.merge(mLim, 'eight')), isTrue);
          final List<String> keysBefore = mLim.keys.toList();
          final List<String?> valsBefore = mLim.values.toList();
          expect(
            () => Utils.merge(
              mLim,
              'last',
              const DecodeOptions(listLimit: 10, throwOnLimitExceeded: true),
            ),
            throwsRangeError,
          );
          expect(mLim.keys.toList(), equals(keysBefore));
          expect(mLim.values.toList(), equals(valsBefore));

          expect(identical(mLim, Utils.merge(mLim, 'last')), isTrue);
          expect(
            mLim.keys.toList(),
            equals(withSample
                ? <String>['7', '9', 'aa', '8', '10']
                : <String>['7', '9', '8', '10']),
          );
          expect(mLim.values.last, equals('last'));
        }

        // 2. Reused map merge writing '8' via _applyPostKeyMetadata, plus
        // Opus Recheck #5 L1 case (late fresh '9' on '8'-marked map) and
        // fresh '9' already present BEFORE marking:
        final Map<String, String?> mReuse = factory()..['7'] = 'seven';
        Utils.markConflict(mReuse, BigInt.from(7));
        mReuse[String.fromCharCodes(const <int>[57])] = 'reserved';
        final Map<dynamic, dynamic> rReuse = Utils.merge(
          mReuse,
          <String, String?>{'8': 'eight'},
          const DecodeOptions(),
          null,
          true,
          Set<Object>.identity()..add(mReuse),
          Map<Object, Object>.identity(),
        ) as Map<dynamic, dynamic>;
        expect(identical(mReuse, rReuse), isTrue);
        expect(
          () => Utils.merge(
            mReuse,
            'last',
            const DecodeOptions(listLimit: 10, throwOnLimitExceeded: true),
          ),
          throwsRangeError,
        );
        expect(identical(mReuse, Utils.merge(mReuse, 'last')), isTrue);
        expect(mReuse.keys.toList(), equals(<String>['7', '9', '8', '10']));

        final Map<String, String?> mL1 = factory()..['8'] = 'eight';
        Utils.markConflict(mL1, BigInt.from(8));
        mL1[String.fromCharCodes(const <int>[57])] = 'reserved';
        expect(identical(mL1, Utils.merge(mL1, 'last')), isTrue);
        expect(mL1.keys.toList(), equals(<String>['8', '9', '10']));

        final Map<String, String?> mPre = factory()
          ..['8'] = 'eight'
          ..[String.fromCharCodes(const <int>[57])] = 'reserved';
        Utils.markConflict(mPre, BigInt.from(8));
        expect(identical(mPre, Utils.merge(mPre, 'last')), isTrue);
        expect(mPre.keys.toList(), equals(<String>['8', '9', '10']));

        // 3. All 10 single digits d = 0..9 on empty-marked maps across
        // conflict scalar merge, scalar combine, iterable combine, and
        // overflow-source combine:
        for (int d = 0; d <= 9; d++) {
          final String nextExpected = (d + 1).toString();

          final Map<String, String?> mConflict = factory();
          Utils.markConflict(mConflict, BigInt.from(d - 1));
          mConflict[String.fromCharCodes(<int>[48 + d])] = 'reserved';
          expect(identical(mConflict, Utils.merge(mConflict, 'last')), isTrue);
          expect(
            mConflict.keys.toList(),
            equals(<String>['$d', nextExpected]),
          );

          final Map<String, String?> mCombScalar = factory();
          Utils.markOverflowBigInt(mCombScalar, BigInt.from(d - 1));
          mCombScalar[String.fromCharCodes(<int>[48 + d])] = 'reserved';
          Utils.combine(mCombScalar, 'last');
          expect(
            mCombScalar.keys.toList(),
            equals(<String>['$d', nextExpected]),
          );

          final Map<String, String?> mCombIter = factory();
          Utils.markOverflowBigInt(mCombIter, BigInt.from(d - 1));
          mCombIter[String.fromCharCodes(<int>[48 + d])] = 'reserved';
          Utils.combine(mCombIter, <String>['first', 'second']);
          expect(
            mCombIter.keys.toList(),
            equals(<String>['$d', nextExpected, '${d + 2}']),
          );

          final Map<String, String?> mCombOvf = factory();
          Utils.markOverflowBigInt(mCombOvf, BigInt.from(d - 1));
          mCombOvf[String.fromCharCodes(<int>[48 + d])] = 'reserved';
          final Map<String, dynamic> srcOvf = Utils.markOverflow(
            <String, dynamic>{'0': 'first', '1': 'second'},
            1,
          );
          Utils.combine(mCombOvf, srcOvf);
          expect(
            mCombOvf.keys.toList(),
            equals(<String>['$d', nextExpected, '${d + 2}']),
          );
        }
      }
    });

    test(
        'nonstandard setter that drops multi-char writes does not trigger a false-positive identity classification (Astra Recheck #4 Info & Opus I1)',
        () {
      // Start empty so markOverflowBigInt is inconclusive before the dropped write.
      final _LossyWriteMap<String, String?> lossy =
          _LossyWriteMap<String, String?>(<String, String?>{});
      Utils.markOverflowBigInt(lossy, Utils.maxSafeArrayIndex);
      Utils.combine(lossy, 'dropped');
      expect(Utils.getOverflowGeneratedKeyRefs(lossy), isNull);

      // Restore normal writes and verify value semantics remain intact.
      lossy.dropLongWrites = false;
      lossy.clear();
      lossy['0'] = 'zero';
      final String kA = _fresh(idx.toString());
      lossy[kA] = 'old';
      Utils.markOverflowBigInt(
        lossy,
        idx,
        generatedIndices: <BigInt>{idx},
        generatedKeyRefs: <String>{kA},
      );
      expect(Utils.getOverflowGeneratedKeyRefs(lossy), isNull);
      lossy.remove(kA);
      lossy[_fresh(kA)] = 'replacement';
      final Map<dynamic, dynamic> shifted =
          Utils.merge('head', lossy) as Map<dynamic, dynamic>;
      expect(shifted[(idx + BigInt.one).toString()], equals('replacement'));
    });
  });
}

final class _LossyWriteMap<K, V> extends MapBase<K, V> {
  _LossyWriteMap(this._inner);

  final Map<K, V> _inner;
  bool dropLongWrites = true;

  @override
  V? operator [](final Object? key) => _inner[key];

  @override
  void operator []=(final K key, final V value) {
    if (dropLongWrites && key is String && key.length > 1) return;
    _inner[key] = value;
  }

  @override
  void clear() => _inner.clear();

  @override
  Iterable<K> get keys => _inner.keys;

  @override
  V? remove(final Object? key) => _inner.remove(key);

  @override
  bool containsKey(final Object? key) => _inner.containsKey(key);
}
