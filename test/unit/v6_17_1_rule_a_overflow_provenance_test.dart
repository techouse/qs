import 'package:qs_dart/qs_dart.dart';
import 'package:qs_dart/src/models/undefined.dart';
import 'package:qs_dart/src/utils.dart';
import 'package:test/test.dart';

import '../support/rule_a_helpers.dart';

void main() {
  group('qs v6.17.1 U11 & F03 structured-input copy and map key-policy parity',
      () {
    test('compacting a generated overflow hole clears only its provenance', () {
      final removedIndex = BigInt.parse('9007199254740992');
      final retainedIndex = removedIndex + BigInt.one;
      final removedKey = freshString(removedIndex.toString());
      final retainedKey = freshString(retainedIndex.toString());
      for (final identity in [false, true]) {
        final overflow = Utils.markOverflowBigInt(
          (identity ? Map<String, dynamic>.identity() : <String, dynamic>{})
            ..[removedKey] = const Undefined()
            ..[retainedKey] = 'retained',
          retainedIndex,
          generatedIndices: {removedIndex, retainedIndex},
          generatedKeyRefs: identity
              ? (Set<String>.identity()..addAll([removedKey, retainedKey]))
              : null,
        );

        final result = QS.decode({'a': overflow})['a'] as Map;
        expect(result.keys.single, same(retainedKey));
        expect(result[retainedKey], 'retained');
        expect(Utils.getOverflowGeneratedIndices(result), {retainedIndex});
        expect(Utils.getOverflowIndex(result), retainedIndex);
        if (identity) {
          expect(
            Utils.getOverflowGeneratedKeyRefs(result)!.single,
            same(retainedKey),
          );
        }
        expect(overflow[removedKey], isA<Undefined>());
        expect(
          Utils.getOverflowGeneratedIndices(overflow),
          {removedIndex, retainedIndex},
        );
      }
    });

    test('compacting the final generated hole clears the empty metadata', () {
      final index = BigInt.parse('9007199254740992');
      final key = freshString(index.toString());
      final input = Utils.markOverflowBigInt(
        Map<String, dynamic>.identity()
          ..[key] = const Undefined()
          ..['named'] = 'keep',
        index,
        generatedIndices: {index},
        generatedKeyRefs: Set<String>.identity()..add(key),
      );

      final result = QS.decode({'a': input})['a'] as Map;
      expect(result.entries.single.value, 'keep');
      expect(Utils.getOverflowIndex(result), index);
      expect(Utils.getOverflowGeneratedIndices(result), isNull);
      expect(Utils.getOverflowGeneratedKeyRefs(result), isNull);
    });

    test(
        'hybrid/standard widening object-key preservation, late overflow promotion, and live source widening',
        () {
      // 1. Hybrid -> pureIdentity widening must keep the suspended object writeback key
      // instead of overwriting an earlier equal-but-non-identical object key.
      final k1 = Box('k', 1);
      final k2 = Box('k', 2);
      final hybridTarget = Map<Object, dynamic>.identity();
      hybridTarget[k1] = 'preserved';
      hybridTarget[k2] = hybridTarget;
      final sKey = freshString('s');
      final pureRhs = Map<String, dynamic>.identity()..[sKey] = 'id';
      final outHybridToPure = QS.decode(<String, dynamic>{
        'a': hybridTarget,
        '[a]': <dynamic, dynamic>{k2: pureRhs},
        'alias': [hybridTarget],
      });
      final aHybridToPure = outHybridToPure['a'] as Map<dynamic, dynamic>;
      expect(aHybridToPure.length, equals(3));
      expect(aHybridToPure[k1], equals('preserved'));
      expect(identical(aHybridToPure[k2], aHybridToPure), isTrue);
      expect(aHybridToPure[sKey], equals('id'));
      expect((outHybridToPure['alias'] as List).single, same(aHybridToPure));

      // 2. Standard -> hybrid widening remaps a suspended equal-object writeback key
      // to the existing stored object key so no duplicate logical slot is created.
      final stdK1 = Box('std', 1);
      final stdK2 = Box('std', 2);
      final stdTarget = <dynamic, dynamic>{};
      stdTarget[stdK1] = stdTarget;
      final hybridMarker = Object();
      final hybridRhs = Map<Object, dynamic>.identity()..[hybridMarker] = 'h';
      final outStdToHybrid = QS.decode(<String, dynamic>{
        'a': stdTarget,
        '[a]': <dynamic, dynamic>{stdK2: hybridRhs},
      });
      final aStdToHybrid = outStdToHybrid['a'] as Map<dynamic, dynamic>;
      expect(aStdToHybrid.length, equals(2));
      expect(identical(aStdToHybrid[stdK1], aStdToHybrid), isTrue);
      expect(aStdToHybrid[hybridMarker], equals('h'));
      expect(aStdToHybrid.containsKey(stdK2), isFalse);

      // 3. Late overflow promotion on an already-pure-identity target still coalesces
      // later plain-source canonical numeric keys with pre-existing unique String keys.
      final k20a = freshString('20');
      final k20b = freshString('20');
      final pureTarget = Map<String, dynamic>.identity();
      pureTarget[k20a] = 'left';
      pureTarget['w'] = pureTarget;
      final ov21 = QS.decode('a[21]=x')['a'] as Map<String, dynamic>;
      final outLateOv = QS.decode(<String, dynamic>{
        'a': pureTarget,
        '[a]': <String, dynamic>{
          'w': ov21,
          k20b: 'right',
        },
      });
      final aLateOv = outLateOv['a'] as Map<dynamic, dynamic>;
      final entries20 =
          aLateOv.entries.where((final e) => e.key == '20').toList();
      expect(entries20.length, equals(1));
      expect(entries20.single.value, equals(['left', 'right']));
      expect(
        aLateOv.entries.singleWhere((final e) => e.key == '21').value,
        equals('x'),
      );
      expect(Utils.isOverflow(aLateOv), isTrue);

      // 4. Live source map widening to pure identity mid-merge stops coalescing
      // subsequent source keys into target's preExistingUniqueStringKeys.
      final target21 = freshString('21');
      final source21 = freshString('21');
      final pureTriggerKey = freshString('p');
      final pureTrigger = Map<String, dynamic>.identity()
        ..[pureTriggerKey] = 'id';
      final srcOv = Utils.markOverflow(
        <String, dynamic>{
          'first': pureTrigger,
          source21: 'fromSource',
        },
        21,
      );
      final targetOv = Utils.markOverflow(
        Map<String, dynamic>.identity()
          ..['first'] = srcOv
          ..[target21] = 'fromTarget',
        21,
      );
      final outLiveSrcWiden = QS.decode(<String, dynamic>{
        'a': targetOv,
        '[a]': srcOv,
      });
      final aLiveSrcWiden = outLiveSrcWiden['a'] as Map<dynamic, dynamic>;
      final entries21 =
          aLiveSrcWiden.entries.where((final e) => e.key == '21').toList();
      if (!identical(target21, source21)) {
        expect(entries21.length, equals(2));
        expect(aLiveSrcWiden[target21], equals('fromTarget'));
        expect(aLiveSrcWiden[source21], equals('fromSource'));
      } else {
        expect(entries21.length, equals(1));
        // Equal text collides: the source value is appended (Node qs 6.17.2).
        expect(entries21.single.value, equals('fromTarget'));
        expect(aLiveSrcWiden['22'], equals('fromSource'));
      }

      // 5. Deeply nested suspended frames sharing one pure-identity target stay O(n)
      // for non-numeric keys, numeric keys, per-frame value rewrites, and interleaved writes.
      for (final bool numeric in [false, true]) {
        const int depth = 2000;
        final sharedPure = Map<String, dynamic>.identity();
        final keys = List<String>.generate(
          depth,
          (final int i) => numeric ? '$i' : 'k$i',
        );
        dynamic nestedSrc = <String, dynamic>{'end': 'value'};
        for (final String key in keys.reversed) {
          sharedPure[key] = sharedPure;
          nestedSrc = <String, dynamic>{key: nestedSrc};
        }
        final sharedOut = QS.decode(<String, dynamic>{
          'a': sharedPure,
          '[a]': nestedSrc,
        })['a'] as Map<dynamic, dynamic>;
        expect(sharedOut.length, equals(depth + 1));
        expect(sharedOut['end'], equals('value'));
        expect(identical(sharedOut[keys.first], sharedOut), isTrue);
        expect(identical(sharedOut[keys.last], sharedOut), isTrue);
      }

      // Per-frame value-only rewrite ('0': null) and new numeric insertion before recursing.
      {
        const int depth = 2000;
        final sharedPure = Map<String, dynamic>.identity();
        sharedPure['0'] = 'keep';
        dynamic nestedSrc = <String, dynamic>{'end': true};
        late String firstKey;
        late String lastKey;
        for (int i = depth - 1; i >= 0; i--) {
          final String key = '${i + 1}';
          if (i == 0) firstKey = key;
          if (i == depth - 1) lastKey = key;
          sharedPure[key] = sharedPure;
          nestedSrc = <String, dynamic>{
            '0': null,
            '9000$i': 'pad',
            key: nestedSrc,
          };
        }
        final sharedOut = QS.decode(<String, dynamic>{
          'a': sharedPure,
          '[a]': nestedSrc,
        })['a'] as Map<dynamic, dynamic>;
        expect(sharedOut.length, equals(depth * 2 + 2));
        // A null source value is merged (not skipped) as of Node qs 6.17.2, so
        // the repeated `'0': null` rewrites accumulate behind `keep` and pass
        // the list limit into an overflow map.
        final zero = sharedOut['0'] as Map<dynamic, dynamic>;
        expect(zero['0'], equals('keep'));
        expect(zero.length, equals(depth + 1));
        expect(zero.values.skip(1).every((final v) => v == null), isTrue);
        expect(sharedOut['end'], isTrue);
        expect(identical(sharedOut[firstKey], sharedOut), isTrue);
        expect(identical(sharedOut[lastKey], sharedOut), isTrue);
      }

      // Repeated scalar appends to a pure-identity overflow map reuse the live numeric-key index.
      {
        const int depth = 2000;
        final overflow = QS.decode('a[1000000]=seed')['a'];
        final target = Map<String, dynamic>.identity();
        target['promote'] = target;
        target['append'] = target;
        var source = <String, dynamic>{'end': true};
        for (int i = depth; i > 0; i--) {
          final String key = i.toString();
          target[key] = target;
          source = <String, dynamic>{'append': 'x', key: source};
        }
        final out = QS.decode(<String, dynamic>{
          'a': target,
          '[a]': <String, dynamic>{'promote': overflow, ...source},
        })['a'] as Map<dynamic, dynamic>;
        expect(out.length, equals(2 * depth + 4));
        expect(out['end'], isTrue);
        expect(Utils.isOverflow(out), isTrue);
      }
    });

    test(
        'scalar-first map merges preserve explicit null and enforce strict listLimit',
        () {
      expect(
        QS.decode(
          'a&a[20]=b',
          const DecodeOptions(strictNullHandling: true),
        ),
        equals({
          'a': {'0': null, '20': 'b'},
        }),
      );
      expect(
        QS.decode(
          'a&a[9007199254740991]=x',
          const DecodeOptions(strictNullHandling: true),
        ),
        equals({
          'a': {'0': null, '9007199254740991': 'x'},
        }),
      );
      expect(
        QS.decode(
          'a&a[b]=x',
          const DecodeOptions(strictNullHandling: true),
        ),
        equals({
          'a': [
            null,
            {'b': 'x'},
          ],
        }),
      );
      expect(
        QS.decode(
          'a&a[b]=x',
          const DecodeOptions(strictNullHandling: true, listLimit: 1),
        ),
        equals({
          'a': {
            '0': null,
            '1': {'b': 'x'},
          },
        }),
      );
      expect(
        () => QS.decode(
          'a&a[b]=x',
          const DecodeOptions(
            strictNullHandling: true,
            listLimit: 1,
            throwOnLimitExceeded: true,
          ),
        ),
        throwsA(isA<RangeError>()),
      );
    });

    test(
        'D9 structural overflow appends, monotonic consecutive shifts, and identity provenance',
        () {
      // Occupied explicit keys at 2^53 and 2^53+1 are skipped during consecutive appends
      // and stay unshifted across consecutive scalar-first shifts.
      final Map<String, dynamic> skipped = QS.decode(
        'a[0]=w&a[9007199254740991]=x&a[9007199254740992]=e1&a[9007199254740993]=e2&a=y&[a]=z',
      );
      expect(
        skipped['a'],
        equals({
          '0': 'w',
          '9007199254740991': 'x',
          '9007199254740992': 'e1',
          '9007199254740993': 'e2',
          '9007199254740994': 'y',
          '9007199254740995': 'z',
        }),
      );

      final Map<dynamic, dynamic> shifted1 =
          Utils.merge('s1', skipped['a']) as Map<dynamic, dynamic>;
      expect(Utils.isOverflow(shifted1), isTrue);
      expect(
        shifted1,
        equals({
          '0': 's1',
          '1': 'w',
          '9007199254740992': 'e1',
          '9007199254740993': 'e2',
          '9007199254740994': 'x',
          '9007199254740995': 'y',
          '9007199254740996': 'z',
        }),
      );

      final Map<dynamic, dynamic> shifted2 =
          Utils.merge('s2', shifted1) as Map<dynamic, dynamic>;
      expect(Utils.isOverflow(shifted2), isTrue);
      expect(
        shifted2,
        equals({
          '0': 's2',
          '1': 's1',
          '2': 'w',
          '9007199254740992': 'e1',
          '9007199254740993': 'e2',
          '9007199254740995': 'x',
          '9007199254740996': 'y',
          '9007199254740997': 'z',
        }),
      );

      if (!isJs) {
        // VM pure-identity generated-key reference provenance: explicit equal-text String
        // instance stays unshifted while distinct generated key shifts monotonically.
        final String explicitKey = freshString('9007199254740992');
        final Map<dynamic, dynamic> idBase = Map<dynamic, dynamic>.identity();
        idBase['0'] = 'zero';
        idBase['9007199254740991'] = 'base';
        final Map<dynamic, dynamic> idOv = Utils.merge(
          idBase,
          QS.decode('a[9007199254740991]=base')['a'],
        ) as Map<dynamic, dynamic>;
        final Map<dynamic, dynamic> idAppended =
            Utils.merge(idOv, 'gen') as Map<dynamic, dynamic>;
        idAppended[explicitKey] = 'explicit';

        // Neutral Undefined target (direct merge & structured decode) preserves both
        // 9007199254740992 references and overflow maxIndex without relocating; next append
        // lands at 9007199254740993.
        final Map<dynamic, dynamic> neutralMerged =
            Utils.merge(const Undefined(), idAppended) as Map<dynamic, dynamic>;
        expect(Utils.isOverflow(neutralMerged), isTrue);
        expect(
          Utils.getOverflowIndex(neutralMerged),
          equals(BigInt.parse('9007199254740992')),
        );
        expect(neutralMerged[explicitKey], equals('explicit'));
        expect(
          neutralMerged.entries
              .singleWhere((final e) =>
                  e.key == '9007199254740992' && !identical(e.key, explicitKey))
              .value,
          equals('gen'),
        );
        final Map<dynamic, dynamic> neutralNext =
            Utils.merge(neutralMerged, 'next') as Map<dynamic, dynamic>;
        expect(
          neutralNext.entries
              .singleWhere((final e) => e.key == '9007199254740993')
              .value,
          equals('next'),
        );
        final Map<dynamic, dynamic> neutralShifted =
            Utils.merge('root', neutralMerged) as Map<dynamic, dynamic>;
        expect(Utils.isOverflow(neutralShifted), isTrue);
        expect(neutralShifted[explicitKey], equals('explicit'));
        expect(
          neutralShifted.entries.singleWhere((final e) => e.key == '0').value,
          equals('root'),
        );
        expect(
          neutralShifted.entries
              .singleWhere((final e) => e.key == '9007199254740993')
              .value,
          equals(['base', 'base']),
        );
        expect(
          neutralShifted.entries
              .singleWhere((final e) => e.key == '9007199254740994')
              .value,
          equals('gen'),
        );

        final Map<dynamic, dynamic> decodedNeutral = QS.decode(
          <String, dynamic>{'a': const Undefined(), '[a]': idAppended},
        )['a'] as Map<dynamic, dynamic>;
        expect(Utils.isOverflow(decodedNeutral), isTrue);
        expect(
          Utils.getOverflowIndex(decodedNeutral),
          equals(BigInt.parse('9007199254740992')),
        );
        expect(decodedNeutral[explicitKey], equals('explicit'));
        expect(
          decodedNeutral.entries
              .singleWhere((final e) =>
                  e.key == '9007199254740992' && !identical(e.key, explicitKey))
              .value,
          equals('gen'),
        );
        final Map<dynamic, dynamic> decodedNeutralNext =
            Utils.merge(decodedNeutral, 'next') as Map<dynamic, dynamic>;
        expect(
          decodedNeutralNext.entries
              .singleWhere((final e) => e.key == '9007199254740993')
              .value,
          equals('next'),
        );
        final Map<dynamic, dynamic> decodedNeutralShifted =
            Utils.merge('root', decodedNeutral) as Map<dynamic, dynamic>;
        expect(Utils.isOverflow(decodedNeutralShifted), isTrue);
        expect(decodedNeutralShifted[explicitKey], equals('explicit'));
        expect(
          decodedNeutralShifted.entries
              .singleWhere((final e) => e.key == '0')
              .value,
          equals('root'),
        );
        expect(
          decodedNeutralShifted.entries
              .singleWhere((final e) => e.key == '9007199254740993')
              .value,
          equals(['base', 'base']),
        );
        expect(
          decodedNeutralShifted.entries
              .singleWhere((final e) => e.key == '9007199254740994')
              .value,
          equals('gen'),
        );

        final Map<dynamic, dynamic> idShifted =
            Utils.merge('root', idAppended) as Map<dynamic, dynamic>;
        expect(Utils.isOverflow(idShifted), isTrue);
        expect(idShifted[explicitKey], equals('explicit'));
        expect(
          idShifted.entries.singleWhere((final e) => e.key == '0').value,
          equals('root'),
        );
        expect(
          idShifted.entries
              .singleWhere((final e) => e.key == '9007199254740993')
              .value,
          equals(['base', 'base']),
        );
        expect(
          idShifted.entries
              .singleWhere((final e) => e.key == '9007199254740994')
              .value,
          equals('gen'),
        );
      }
    });
  });
}
