import 'dart:collection' show IterableBase, Queue;

import 'package:qs_dart/qs_dart.dart';
import 'package:qs_dart/src/models/undefined.dart';
import 'package:qs_dart/src/utils.dart';
import 'package:test/test.dart';

final class _CyclicIterable extends IterableBase<dynamic> {
  final List<dynamic> items = <dynamic>[];

  @override
  Iterator<dynamic> get iterator => items.iterator;
}

void main() {
  group('qs v6.17.1 U11 & F03 structured-input copy and map key-policy parity',
      () {
    test(
        'F03.8a: caller containers are never mutated and isolated self-cycle is preserved',
        () {
      final nestedList = <dynamic>[const Undefined(), 'kept'];
      final nestedMap = <String, dynamic>{'x': '1', 'drop': const Undefined()};
      final input = <String, dynamic>{
        'a': nestedMap,
        '[a][y]': '2',
        'b': nestedList,
      };
      final out = QS.decode(input);
      expect(
        out,
        equals({
          'a': {'x': '1', 'y': '2'},
          'b': ['kept'],
        }),
      );
      expect(nestedMap, equals({'x': '1', 'drop': const Undefined()}));
      expect(nestedList, equals([const Undefined(), 'kept']));

      // Isolated map self-cycle copied & preserved without aliasing.
      final cyclic = <String, dynamic>{};
      cyclic['self'] = cyclic;
      final res = QS.decode(<String, dynamic>{'a': cyclic});
      final copied = res['a'] as Map;
      expect(copied, isNot(same(cyclic)));
      expect(copied['self'], same(copied));
      expect(cyclic['self'], same(cyclic));
    });

    test(
        'D6 (6b64e77 safety exception): meeting cycles terminate cleanly without mutating inputs while DAG shared refs still merge',
        () {
      // Meeting map self-cycles.
      final c1 = <String, dynamic>{'x': '1'};
      c1['self'] = c1;
      final c2 = <String, dynamic>{'y': '2'};
      c2['self'] = c2;

      final mergedMaps = QS.decode(<String, dynamic>{'a': c1, '[a]': c2});
      final mergedA = mergedMaps['a'] as Map;
      expect(mergedA['x'], equals('1'));
      expect(mergedA['y'], equals('2'));
      expect(mergedA['self'], isA<Map>());
      expect(c1.keys.toList(), equals(['x', 'self']));
      expect(c2.keys.toList(), equals(['y', 'self']));

      // Mutual 2-step cycles meeting.
      final a1 = <String, dynamic>{'k': '1'};
      final b1 = <String, dynamic>{'m': '1'};
      a1['next'] = b1;
      b1['next'] = a1;
      final a2 = <String, dynamic>{'k': '2'};
      final b2 = <String, dynamic>{'m': '2'};
      a2['next'] = b2;
      b2['next'] = a2;
      final mergedMutual = QS.decode(<String, dynamic>{'a': a1, '[a]': a2});
      expect((mergedMutual['a'] as Map)['k'], equals(['1', '2']));
      expect(
          ((mergedMutual['a'] as Map)['next'] as Map)['m'], equals(['1', '2']));

      // Meeting cyclic lists.
      final l1 = <dynamic>[];
      l1.add(l1);
      final l2 = <dynamic>[];
      l2.add(l2);
      final mergedLists = QS.decode(<String, dynamic>{'a': l1, '[a]': l2});
      expect(mergedLists['a'], isA<List>());
      expect(l1.length, equals(1));
      expect(l2.length, equals(1));

      // Cross-type cyclic Map + List and List + Map meeting.
      final mCycle = <String, dynamic>{};
      mCycle['0'] = mCycle;
      final lCycle = <dynamic>[];
      lCycle.add(lCycle);
      final mapPlusList =
          QS.decode(<String, dynamic>{'a': mCycle, '[a]': lCycle});
      expect(mapPlusList['a'], isA<Map>());
      final listPlusMap =
          QS.decode(<String, dynamic>{'a': lCycle, '[a]': mCycle});
      expect(listPlusMap['a'], isA<Map>());

      // Non-cyclic shared-reference DAG diamond preserves alias identity and
      // merges both branches into the shared copied map, matching Node qs v6.17.1.
      final shared1 = <String, dynamic>{'x': '1'};
      final shared2 = <String, dynamic>{'y': '2'};
      final dag = QS.decode(<String, dynamic>{
        'a': <String, dynamic>{'p': shared1, 'q': shared1},
        '[a]': <String, dynamic>{'p': shared2, 'q': shared2},
      });
      final dagA = dag['a'] as Map<dynamic, dynamic>;
      expect(identical(dagA['p'], dagA['q']), isTrue);
      expect(
        dag,
        equals({
          'a': {
            'p': {
              'x': '1',
              'y': ['2', '2'],
            },
            'q': {
              'x': '1',
              'y': ['2', '2'],
            },
          },
        }),
      );
      expect(shared1, equals({'x': '1'}));
      expect(shared2, equals({'y': '2'}));

      // Cyclic non-List Iterables (Queue and custom IterableBase) terminate cleanly.
      final Queue<dynamic> selfQueue = Queue<dynamic>();
      selfQueue.add(selfQueue);
      final queueSelfMerged =
          QS.decode(<String, dynamic>{'a': selfQueue, '[a]': selfQueue});
      expect(queueSelfMerged['a'], isA<List<dynamic>>());

      final Queue<dynamic> qCycle = Queue<dynamic>();
      final Map<String, dynamic> mWithQueue = <String, dynamic>{'0': qCycle};
      qCycle.add(mWithQueue);
      final mapQueueMerged =
          QS.decode(<String, dynamic>{'a': mWithQueue, '[a]': qCycle});
      expect(mapQueueMerged['a'], isA<Map<dynamic, dynamic>>());
      final queueMapMerged =
          QS.decode(<String, dynamic>{'a': qCycle, '[a]': mWithQueue});
      expect(queueMapMerged['a'], isA<Map<dynamic, dynamic>>());

      final _CyclicIterable customCycle = _CyclicIterable();
      customCycle.items.add(customCycle);
      final customMerged =
          QS.decode(<String, dynamic>{'a': customCycle, '[a]': customCycle});
      expect(customMerged['a'], isA<List<dynamic>>());
    });

    test('nested comma groups enforce list limits and materialize eager lists',
        () {
      // Nested comma group merged with nested indexed slot enforces strict limit.
      expect(
        () => QS.decode(
          'a[0]=1,2&a[0][0]=3',
          const DecodeOptions(
            comma: true,
            listLimit: 2,
            throwOnLimitExceeded: true,
          ),
        ),
        throwsA(isA<RangeError>()),
      );
      expect(
        QS.decode(
          'a[0]=1,2&a[0][0]=3',
          const DecodeOptions(comma: true, listLimit: 2),
        ),
        equals({
          'a': [
            {'0': '1', '1': '2', '2': '3'},
          ],
        }),
      );

      // parseLists=false comma group merged with a[]=3 enforces strict & soft limits.
      expect(
        () => QS.decode(
          'a[0]=1,2&a[]=3',
          const DecodeOptions(
            comma: true,
            parseLists: false,
            listLimit: 2,
            throwOnLimitExceeded: true,
          ),
        ),
        throwsA(isA<RangeError>()),
      );
      expect(
        QS.decode(
          'a[0]=1,2&a[]=3',
          const DecodeOptions(
            comma: true,
            parseLists: false,
            listLimit: 2,
          ),
        ),
        equals({
          'a': {
            '0': {'0': '1', '1': '2', '2': '3'},
          },
        }),
      );

      // listLimit=0 soft overflow for a[]=1,2&a[0]=3 matches Node v6.17.2.
      expect(
        QS.decode(
          'a[]=1,2&a[0]=3',
          const DecodeOptions(comma: true, listLimit: 0),
        ),
        equals({
          'a': {
            '0': ['1', '2'],
            '1': '3',
          },
        }),
      );

      // Flat comma decode produces an actual List (not lazy MappedListIterable).
      final decoded = QS.decode('a=1,2', const DecodeOptions(comma: true));
      expect(decoded['a'], isA<List<dynamic>>());
    });

    test(
        'structured-input map merges preserve shared references and self-cycles',
        () {
      final shared = <String, dynamic>{'k': '1'};
      final outShared = QS.decode(<String, dynamic>{
        'a': shared,
        'b': shared,
        'a[extra]': 'y',
      });
      expect(identical(outShared['a'], outShared['b']), isTrue);
      expect((outShared['b'] as Map<dynamic, dynamic>)['extra'], equals('y'));
      expect(shared.containsKey('extra'), isFalse);

      final cyclic = <String, dynamic>{'k': '1'};
      cyclic['self'] = cyclic;
      final outCyclic = QS.decode(<String, dynamic>{
        'a': cyclic,
        'a[extra]': 'y',
      });
      final aCyclic = outCyclic['a'] as Map<dynamic, dynamic>;
      expect(identical(aCyclic['self'], aCyclic), isTrue);
      expect((aCyclic['self'] as Map<dynamic, dynamic>)['extra'], equals('y'));
      expect(cyclic.containsKey('extra'), isFalse);

      final sharedLegacy = <String, dynamic>{'k': '1'};
      final outLegacy = QS.decode(
        <String, dynamic>{
          'a': sharedLegacy,
          'b': sharedLegacy,
          '[a]': 'flag',
        },
        const DecodeOptions(strictMerge: false),
      );
      expect(identical(outLegacy['a'], outLegacy['b']), isTrue);
      expect((outLegacy['b'] as Map<dynamic, dynamic>)['flag'], isTrue);
      expect(sharedLegacy.containsKey('flag'), isFalse);

      // Self-merge on the same copied map must not throw ConcurrentModificationError.
      final selfMap = <String, dynamic>{'k': '1'};
      final outSelf =
          QS.decode(<String, dynamic>{'a': selfMap, '[a]': selfMap});
      expect(
        outSelf['a'],
        equals({
          'k': ['1', '1'],
        }),
      );
      expect(selfMap, equals({'k': '1'}));
    });

    test('aliased map/list merges, live source reads, and key-policy widening',
        () {
      // 1. Self-referential top-level input must not invalidate outer iteration.
      final topSelf = <String, dynamic>{};
      topSelf['a'] = topSelf;
      topSelf['a[x]'] = 'y';
      final outTopSelf = QS.decode(topSelf);
      expect(outTopSelf.keys.toList(), equals(['a']));
      final topA = outTopSelf['a'] as Map<dynamic, dynamic>;
      expect(topA['x'], equals('y'));
      expect(topA['a[x]'], equals('y'));
      expect(identical(topA['a'], topA), isTrue);
      expect(topSelf.containsKey('x'), isFalse);

      // 2. Acyclic aliased map merge must not throw ConcurrentModificationError.
      final sharedNested = <String, dynamic>{
        'x': <String, dynamic>{'added': 'v'},
      };
      final outNested = QS.decode(<String, dynamic>{
        'a[x]': sharedNested,
        '[a]': sharedNested,
      });
      expect(
        outNested,
        equals({
          'a': {
            'x': {
              'x': {'added': 'v'},
              'added': 'v',
            },
          },
        }),
      );
      expect(
        sharedNested,
        equals({
          'x': {'added': 'v'},
        }),
      );

      // 3. Aliased map merge reads live updates to later source entries (matching Node).
      final liveShared = <String, dynamic>{
        'first': <String, dynamic>{'second': 'mutated'},
        'second': 'old',
      };
      final outLive = QS.decode(<String, dynamic>{
        'a[first]': liveShared,
        '[a]': liveShared,
      });
      expect(
        outLive,
        equals({
          'a': {
            'first': {
              'first': {'second': 'mutated'},
              'second': ['old', 'mutated'],
            },
            'second': ['old', 'mutated'],
          },
        }),
      );
      expect(liveShared['second'], equals('old'));

      // 4. Aliased source list growth does not visit newly appended elements.
      final sharedList = <dynamic>[
        <dynamic>['v'],
      ];
      final outList = QS.decode(<String, dynamic>{
        'a[0]': sharedList,
        '[a]': sharedList,
      });
      expect(
        outList,
        equals({
          'a': [
            [
              ['v'],
              'v',
            ],
          ],
        }),
      );
      expect(
        sharedList,
        equals([
          ['v'],
        ]),
      );

      // 5. Widening a copied map's key policy preserves aliases and self-cycles.
      final wideningShared = <String, dynamic>{'k': '1'};
      wideningShared['self'] = wideningShared;
      final markerKey = Object();
      final right = Map<Object, dynamic>.identity()..[markerKey] = 'z';
      final outWidened = QS.decode(<String, dynamic>{
        'a': wideningShared,
        'b': wideningShared,
        '[a]': right,
      });
      final widenedA = outWidened['a'] as Map<dynamic, dynamic>;
      final widenedB = outWidened['b'] as Map<dynamic, dynamic>;
      expect(identical(widenedA, widenedB), isTrue);
      expect(identical(widenedA, widenedA['self']), isTrue);
      expect(widenedA['k'], equals('1'));
      expect(widenedA[markerKey], equals('z'));
      expect(wideningShared.containsKey(markerKey), isFalse);

      // Chained widening (standard -> hybrid -> pureIdentity) also preserves aliases.
      final chainShared = <String, dynamic>{'k': '1'};
      chainShared['self'] = chainShared;
      final objKey = Object();
      final hybridRight = Map<Object, dynamic>.identity()..[objKey] = 'h';
      final pureRight = Map<String, dynamic>.identity()..['p'] = 'id';
      final outChained = QS.decode(<String, dynamic>{
        'a': chainShared,
        'b': chainShared,
        '[a]': hybridRight,
        '[b]': pureRight,
      });
      final chainedA = outChained['a'] as Map<dynamic, dynamic>;
      expect(identical(chainedA, outChained['b']), isTrue);
      expect(identical(chainedA, chainedA['self']), isTrue);
      expect(chainedA[objKey], equals('h'));
      expect(chainedA['p'], equals('id'));
    });

    test(
        'top-level identity maps, active-cycle widening, live overflow metadata, and map+list live reads',
        () {
      // 1. Top-level identity map with equal-text distinct keys retains all entries on VM.
      final k1 = String.fromCharCodes('a[leaf]'.codeUnits);
      final k2 = String.fromCharCodes('a[leaf]'.codeUnits);
      final idInput = Map<String, dynamic>.identity()
        ..[k1] = 'one'
        ..[k2] = 'two';
      final idOut = QS.decode(idInput);
      if (idInput.length == 2) {
        expect(
          idOut,
          equals({
            'a': {
              'leaf': ['one', 'two'],
            },
          }),
        );
      } else {
        // Under dart2js, JS strings share primitive identity so idInput has 1 entry.
        expect(
          idOut,
          equals({
            'a': {'leaf': 'two'},
          }),
        );
      }

      // 2. Widening inside an active meeting cycle migrates ancestor active pairs too.
      final tCycle = <String, dynamic>{'v': 'left'};
      tCycle['w'] = tCycle;
      tCycle['self'] = tCycle;
      final marker = Object();
      final sCycle = <String, dynamic>{
        'w': Map<Object, dynamic>.identity()..[marker] = 'z',
        'v': 'right',
      };
      sCycle['self'] = sCycle;
      final outCycle = QS.decode(<String, dynamic>{'a': tCycle, '[a]': sCycle});
      final aCycle = outCycle['a'] as Map<dynamic, dynamic>;
      expect(aCycle['v'], equals(['left', 'right']));
      expect(aCycle[marker], equals('z'));
      expect(identical(aCycle['self'], aCycle), isTrue);
      expect(identical(aCycle['w'], aCycle), isTrue);

      // 3. Resumed ancestor merge preserves live overflow maxIndex updated during widening.
      final tOv = QS.decode('a[20]=x')['a'] as Map<String, dynamic>;
      tOv['self'] = tOv;
      final objKey = Object();
      final rhs = Map<Object, dynamic>.identity()
        ..[objKey] = 'm'
        ..['100'] = 'y';
      final outOv = QS.decode(<String, dynamic>{
        'a': tOv,
        '[a]': <String, dynamic>{'self': rhs},
        'alias': tOv,
        '[alias]': 'tail',
      });
      final aOv = outOv['a'] as Map<dynamic, dynamic>;
      expect(identical(aOv, outOv['alias']), isTrue);
      expect(identical(aOv['self'], aOv), isTrue);
      final Map<dynamic, dynamic> byValue = Map<dynamic, dynamic>.of(aOv);
      expect(byValue['20'], equals('x'));
      expect(byValue['100'], equals('y'));
      expect(byValue[objKey], equals('m'));
      expect(byValue['101'], equals('tail'));
      expect(byValue.containsKey('21'), isFalse);

      // 4. Map-target / list-source merge reads live list updates (matching Node v6.17.1).
      final listSource = <dynamic>[
        <String, dynamic>{
          'm': <dynamic>[
            null,
            <String, dynamic>{'x': 'new'},
          ],
        },
        <dynamic>['old'],
      ];
      final outMixed = QS.decode(<String, dynamic>{
        'a': <String, dynamic>{
          '0': <String, dynamic>{'m': listSource},
        },
        '[a]': listSource,
      });
      final mixedA = outMixed['a'] as Map<dynamic, dynamic>;
      expect(mixedA['1'], equals({'0': 'old', 'x': 'new'}));
      expect(listSource[1], equals(['old']));
    });

    test(
        'deferred overflow promotion, pre-widening key snapshot, writeback key, and live source provenance',
        () {
      // 1. Plain target with self-cycle at '20' merged with 'a[20]=tail' must not
      // pre-mark target as overflow before merging the colliding entry (matches Node).
      final self20 = <String, dynamic>{};
      self20['20'] = self20;
      final outSelf20 = QS.decode(<String, dynamic>{
        'a': self20,
        'a[20]': 'tail',
      });
      final aSelf20 = outSelf20['a'] as Map<dynamic, dynamic>;
      expect(aSelf20.keys.toList(), equals(['20']));
      final slot20 = aSelf20['20'] as List<dynamic>;
      expect(slot20.length, equals(2));
      expect(identical(slot20[0], aSelf20), isTrue);
      expect(slot20[1], equals('tail'));
      expect(Utils.isOverflow(aSelf20), isTrue);

      // 2a. Pre-widening key snapshot keeps generated 9007199254740992 slot merged with
      // later non-identity key without splitting into 3 entries on VM.
      final genTarget = QS.decode('a[9007199254740991]=cap&a=generated')['a']
          as Map<String, dynamic>;
      genTarget['w'] = genTarget;
      final expKey = String.fromCharCodes('9007199254740992'.codeUnits);
      final laterKey = String.fromCharCodes('9007199254740992'.codeUnits);
      final rhsPure = Map<String, dynamic>.identity()..[expKey] = 'explicit';
      final srcWithWiden = <String, dynamic>{
        'w': rhsPure,
        laterKey: 'later',
      };
      final outGenSplit = QS.decode(<String, dynamic>{
        'a': genTarget,
        '[a]': srcWithWiden,
      });
      final aGenSplit = outGenSplit['a'] as Map<dynamic, dynamic>;
      final matchingEntries = aGenSplit.entries
          .where((final e) => e.key == '9007199254740992')
          .toList();
      if (!identical(expKey, laterKey)) {
        // Dart VM: distinct String objects produce exactly 2 entries ([generated, later] and explicit).
        expect(matchingEntries.length, equals(2));
        expect(
          matchingEntries.map((final e) => e.value).toList(),
          unorderedEquals([
            ['generated', 'later'],
            'explicit',
          ]),
        );
      } else {
        // dart2js: JS strings share primitive identity.
        expect(matchingEntries.length, equals(1));
        expect(
            matchingEntries.single.value, ['generated', 'explicit', 'later']);
      }

      // 2b. Map+List merge with child widening to pure identity merges canonical key '1'
      // into the pre-existing slot instead of creating a 3rd entry on VM.
      final kOrig1 = String.fromCharCodes('1'.codeUnits);
      final kExp1 = String.fromCharCodes('1'.codeUnits);
      final mapListTarget = <String, dynamic>{kOrig1: 'left'};
      mapListTarget['0'] = mapListTarget;
      final listSrcWiden = <dynamic>[
        Map<String, dynamic>.identity()..[kExp1] = 'explicit',
        'later',
      ];
      final outMapListWiden = QS.decode(<String, dynamic>{
        'a': mapListTarget,
        '[a]': listSrcWiden,
      });
      final aMapListWiden = outMapListWiden['a'] as Map<dynamic, dynamic>;
      final ones =
          aMapListWiden.entries.where((final e) => e.key == '1').toList();
      if (!identical(kOrig1, kExp1)) {
        expect(ones.length, equals(2));
        expect(
          ones.map((final e) => e.value).toList(),
          unorderedEquals([
            ['left', 'later'],
            'explicit',
          ]),
        );
      } else {
        expect(ones.length, equals(1));
        expect(ones.single.value, ['left', 'explicit', 'later']);
      }

      // 3. Suspended child writeback keeps original stored key ref on pure-identity widening.
      final sk1 = String.fromCharCodes('self'.codeUnits);
      final sk2 = String.fromCharCodes('self'.codeUnits);
      final wbTarget = <String, dynamic>{};
      wbTarget[sk1] = wbTarget;
      final wbChildRhs = Map<String, dynamic>.identity()..[sk2] = 'retained';
      final outWb = QS.decode(<String, dynamic>{
        'a': wbTarget,
        '[a]': <String, dynamic>{sk2: wbChildRhs},
      });
      final aWb = outWb['a'] as Map<dynamic, dynamic>;
      if (!identical(sk1, sk2)) {
        expect(aWb.length, equals(2));
        expect(identical(aWb[sk1], aWb), isTrue);
        expect(aWb[sk2], equals('retained'));
      } else {
        expect(aWb.length, equals(1));
        expect(aWb[sk1], same(aWb));
      }

      // 4. Live source reads carry generated overflow provenance updated by a child merge.
      final capOv = QS.decode('a[9007199254740991]=cap&a=generated')['a']
          as Map<String, dynamic>;
      final liveProvSrc = Utils.markOverflow(
        <String, dynamic>{
          'first': capOv,
          '9007199254740992': 'old',
        },
        21,
      );
      final liveProvTarget = Utils.markOverflow(
        <String, dynamic>{'first': liveProvSrc},
        21,
      );
      final outLiveProv = QS.decode(<String, dynamic>{
        'a': liveProvTarget,
        '[a]': liveProvSrc,
      });
      final liveProvA = outLiveProv['a'] as Map<dynamic, dynamic>;
      // Node qs 6.17.2 keeps `old` (a named-key overflow merge does not append).
      expect(liveProvA['9007199254740992'], equals('old'));
      // The colliding generated value is appended one level down, where the
      // child merge put it, and the outer map generated nothing.
      final liveProvFirst = liveProvA['first'] as Map<dynamic, dynamic>;
      expect(liveProvFirst['9007199254740993'], equals('generated'));
      expect(
        Utils.getOverflowGeneratedIndices(liveProvFirst),
        equals(<BigInt>{BigInt.parse('9007199254740993')}),
      );
      expect(Utils.getOverflowGeneratedIndices(liveProvA), isNull);
      // `liveProvA` holds no `0` slot, so the scalar goes first and nothing shifts.
      final shifted = Utils.merge('s', liveProvA) as Map<dynamic, dynamic>;
      expect(shifted['0'], equals('s'));
      expect(shifted['9007199254740992'], equals('old'));

      // 5. A container the source shares with the target is appended to under
      // one key and read live under the next, with its generated slots.
      final sharedOv = QS.decode('a[9007199254740991]=cap&a=generated')['a']
          as Map<String, dynamic>;
      final outShared = QS.decode(<String, dynamic>{
        'a': <String, dynamic>{'p': sharedOv},
        '[a]': <String, dynamic>{'p': 'z', 'q': sharedOv},
      })['a'] as Map<dynamic, dynamic>;
      final readLive = outShared['q'] as Map<dynamic, dynamic>;
      expect(readLive, same(outShared['p']));
      expect(readLive['9007199254740993'], equals('z'));
      expect(
        Utils.getOverflowGeneratedIndices(readLive),
        equals(<BigInt>{
          BigInt.parse('9007199254740992'),
          BigInt.parse('9007199254740993'),
        }),
      );
      // the caller's map is untouched
      expect(sharedOv.length, equals(2));
    });
  });
}
