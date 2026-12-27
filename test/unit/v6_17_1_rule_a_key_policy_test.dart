import 'dart:collection' show HashMap, LinkedHashMap, SplayTreeMap;

import 'package:qs_dart/qs_dart.dart';
import 'package:qs_dart/src/models/undefined.dart';
import 'package:qs_dart/src/utils.dart';
import 'package:test/test.dart';

import '../support/rule_a_helpers.dart';

void main() {
  group('qs v6.17.1 U11 & F03 structured-input copy and map key-policy parity',
      () {
    test('F03.1: generic non-List/non-Set Iterable retained as element 0', () {
      const iterable = SingleItemIterable<String>('x');
      final res = QS.decode(<String, dynamic>{'a': iterable, '[a]': 'y'});
      final list = res['a'] as List;
      expect(list.length, equals(2));
      expect(list[0], same(iterable));
      expect(list[1], equals('y'));
    });

    test('F03.2: identity-backed Set preserves equal-but-distinct instances',
        () {
      final b1 = Box('k', 1);
      final b2 = Box('k', 2);
      final idSet = Set<Box>.identity()
        ..add(b1)
        ..add(b2);
      final res = QS.decode(<String, dynamic>{'a': idSet});
      final outSet = res['a'] as Set;
      expect(outSet, same(idSet));
      expect(outSet.length, equals(2));
    });

    test(
        'F03.3: single-entry bracket folding copies unpacked Set and generic Iterable elements',
        () {
      final d1 = <String, dynamic>{'keep': 'v', 'drop': const Undefined()};
      final resSet = QS.decode(<String, dynamic>{
        'a[]': <dynamic>{d1},
      });
      expect(
          resSet,
          equals({
            'a': [
              {'keep': 'v'}
            ]
          }));
      expect(d1.containsKey('drop'), isTrue);

      final d2 = <String, dynamic>{'keep': 'v', 'drop': const Undefined()};
      final resIter = QS.decode(<String, dynamic>{
        'a[]': SingleItemIterable<dynamic>(d2),
      });
      expect(
          resIter,
          equals({
            'a': [
              {'keep': 'v'}
            ]
          }));
      expect(d2.containsKey('drop'), isTrue);
    });

    test(
        'F03.4: multi-entry merge unpacking leaves Set and generic Iterable caller elements untouched',
        () {
      for (final makeCollection
          in <Iterable<dynamic> Function(Map<String, dynamic>)>[
        (d) => <dynamic>{d},
        (d) => SingleItemIterable<dynamic>(d),
      ]) {
        final dMap = <String, dynamic>{
          'keep': 'v',
          'drop': const Undefined(),
        };
        final resObj = QS.decode(<String, dynamic>{
          'a': makeCollection(dMap),
          '[a]': <String, dynamic>{'1': 'y'},
        });
        expect(
          resObj,
          equals({
            'a': {
              '0': {'keep': 'v'},
              '1': 'y',
            },
          }),
        );
        expect(dMap.containsKey('drop'), isTrue);

        final dList = <String, dynamic>{'old': 'v'};
        final resList = QS.decode(<String, dynamic>{
          'a': makeCollection(dList),
          '[a]': [
            <String, dynamic>{'new': 'x'},
          ],
        });
        expect(
          resList,
          equals({
            'a': [
              {'old': 'v', 'new': 'x'},
            ],
          }),
        );
        expect(dList, equals({'old': 'v'}));
      }
    });

    test('F03.5a: value-equality LinkedHashMap<Box, int> keeps value equality',
        () {
      final customBox = LinkedHashMap<Box, int>(
        equals: (a, b) => a.v == b.v,
        hashCode: (a) => a.v.hashCode,
      )..[Box('a')] = 1;

      final copied = QS.decode(<String, dynamic>{'a': customBox})['a'] as Map;
      expect(copied, isNot(same(customBox)));
      expect(copied[Box('a')], equals(1));

      final merged = QS.decode(<String, dynamic>{
        'a': customBox,
        '[a]': <String, dynamic>{'extra': 'z'},
      })['a'] as Map;
      expect(merged[Box('a')], equals(1));
      expect(merged['extra'], equals('z'));
      expect(customBox.length, equals(1));
    });

    test(
        'F03.5b: custom LinkedHashMap<Object, int> distinguishing int/double keeps Box value equality',
        () {
      final customNum = LinkedHashMap<Object, int>(
        equals: (a, b) => a.runtimeType == b.runtimeType && a == b,
        hashCode: (a) => Object.hash(a.runtimeType, a),
      )
        ..[1] = 10
        ..[Box('a')] = 20;

      final copied = QS.decode(<String, dynamic>{'a': customNum})['a'] as Map;
      expect(copied, isNot(same(customNum)));
      expect(copied[Box('a')], equals(20));
      expect(copied[1], equals(10));

      final merged = QS.decode(<String, dynamic>{
        'a': customNum,
        '[a]': <String, dynamic>{'extra': 'z'},
      })['a'] as Map;
      expect(merged[Box('a')], equals(20));
      expect(merged[1], equals(10));
      expect(merged['extra'], equals('z'));
      expect(customNum.length, equals(2));
    });

    test(
        'F03.5c: two-entry SplayTreeMap<Box, dynamic> with equal-value keys preserves both across all merge paths',
        () {
      final b1 = Box('k', 1);
      final b2 = Box('k', 2);
      final splay = SplayTreeMap<Box, dynamic>(
        (a, b) => a.order.compareTo(b.order),
      )
        ..[b1] = 'first'
        ..[b2] = 'second';

      // Copy
      final copied = QS.decode(<String, dynamic>{'a': splay})['a'] as Map;
      expect(copied, isNot(same(splay)));
      expect(copied.length, equals(2));
      expect(copied[b1], equals('first'));
      expect(copied[b2], equals('second'));
      expect(copied[Box('k')], isNull);

      // Left-operand merge
      final leftMerge = QS.decode(<String, dynamic>{
        'a': splay,
        '[a]': <String, dynamic>{'extra': 'z'},
      })['a'] as Map;
      expect(leftMerge.length, equals(3));
      expect(leftMerge[b1], equals('first'));
      expect(leftMerge[b2], equals('second'));
      expect(leftMerge['extra'], equals('z'));

      // Right-operand plain merge
      final rightMerge = QS.decode(<String, dynamic>{
        'a': <String, dynamic>{'extra': 'z'},
        '[a]': splay,
      })['a'] as Map;
      expect(rightMerge.length, equals(3));
      expect(rightMerge[b1], equals('first'));
      expect(rightMerge[b2], equals('second'));
      expect(rightMerge['extra'], equals('z'));

      // Overflow-left merge + append
      final ovRes = QS.decode(<String, dynamic>{
        'a[21]': 'x',
        '[a]': splay,
        'a': 'y',
      })['a'] as Map;
      expect(ovRes.length, equals(4));
      expect(ovRes['21'], equals('x'));
      expect(ovRes['22'], equals('y'));
      expect(ovRes[b1], equals('first'));
      expect(ovRes[b2], equals('second'));

      // Conflict-list conversion (Iterable/ConflictList + Map)
      final conflictRes = QS.decode(<String, dynamic>{
        'a[b]': 'x',
        'a': 'y',
        '[a]': splay,
      })['a'] as Map;
      expect(conflictRes.length, equals(4));
      expect(conflictRes['0'], equals({'b': 'x'}));
      expect(conflictRes['1'], equals('y'));
      expect(conflictRes[b1], equals('first'));
      expect(conflictRes[b2], equals('second'));
      expect(splay.length, equals(2));
    });

    test(
        'F03.5d: singleton Map<Object, int>.identity() preserves identity & literal String lookup across all merge paths',
        () {
      final idObjInt = Map<Object, int>.identity()..[1] = 10;

      final copied = QS.decode(<String, dynamic>{'a': idObjInt})['a'] as Map;
      expect(copied, isNot(same(idObjInt)));
      expect(copied[1], equals(10));
      if (!isJs) {
        expect(copied[1.0], isNull);
      }

      final leftMerge = QS.decode(<String, dynamic>{
        'a': idObjInt,
        '[a]': <String, dynamic>{'extra': 'z'},
      })['a'] as Map;
      expect(leftMerge[1], equals(10));
      expect(leftMerge['extra'], equals('z'));

      final rightMerge = QS.decode(<String, dynamic>{
        'a': <String, dynamic>{'extra': 'z'},
        '[a]': idObjInt,
      })['a'] as Map;
      expect(rightMerge[1], equals(10));
      expect(rightMerge['extra'], equals('z'));

      final ovRes = QS.decode(<String, dynamic>{
        'a[21]': 'x',
        '[a]': idObjInt,
        'a': 'y',
      })['a'] as Map;
      expect(ovRes[1], equals(10));
      if (!isJs) {
        expect(ovRes[1.0], isNull);
      }
      expect(ovRes['21'], equals('x'));
      expect(ovRes['22'], equals('y'));

      final conflictRes = QS.decode(<String, dynamic>{
        'a[b]': 'x',
        'a': 'y',
        '[a]': idObjInt,
      })['a'] as Map;
      expect(conflictRes[1], equals(10));
      expect(conflictRes['0'], equals({'b': 'x'}));
      expect(conflictRes['1'], equals('y'));
    });

    test(
        'F03.5e: singleton Map<dynamic, dynamic>.identity() and Map<String, dynamic>.identity()',
        () {
      final b1 = Box('k', 1);
      final idDyn = Map<dynamic, dynamic>.identity()..[b1] = 1;
      for (final input in [
        <String, dynamic>{'a': idDyn},
        <String, dynamic>{
          'a': idDyn,
          '[a]': <String, dynamic>{'extra': 'z'}
        },
        <String, dynamic>{
          'a': <String, dynamic>{'extra': 'z'},
          '[a]': idDyn
        },
      ]) {
        final out = QS.decode(input)['a'] as Map;
        expect(out, isNot(same(idDyn)));
        expect(out[b1], equals(1));
        expect(out[Box('k')], isNull);
      }

      final s1 = freshString('key_one');
      final s2 = freshString('key_one');
      final idStr = Map<String, dynamic>.identity()..[s1] = 1;
      for (final input in [
        <String, dynamic>{'a': idStr},
        <String, dynamic>{
          'a': idStr,
          '[a]': <String, dynamic>{'extra': 'z'}
        },
        <String, dynamic>{
          'a': <String, dynamic>{'extra': 'z'},
          '[a]': idStr
        },
      ]) {
        final out = QS.decode(input)['a'] as Map;
        expect(out, isNot(same(idStr)));
        expect(out[s1], equals(1));
        if (!isJs) {
          expect(identical(s1, s2), isFalse);
          expect(out[s2], isNull);
        }
      }

      // HashMap.identity() verified type coverage as well.
      final hashId = HashMap<Object, int>.identity()..[1] = 42;
      final outHash = QS.decode(<String, dynamic>{'a': hashId})['a'] as Map;
      expect(outHash[1], equals(42));
      if (!isJs) {
        expect(outHash[1.0], isNull);
      }
    });

    test('merges boolean-valued singleton identity maps by key identity', () {
      final leftKey = freshString('singleton-key');
      final rightKey = freshString('singleton-key');

      for (final identityMap in <Map<Object?, bool?> Function()>[
        Map<String, bool>.identity,
        HashMap<String, bool>.identity,
        Map<Object?, bool?>.identity,
        HashMap<Object, bool?>.identity,
      ]) {
        final left = identityMap()..[leftKey] = true;
        final right = identityMap()..[rightKey] = false;
        for (final (first, second) in [(left, right), (right, left)]) {
          final result = QS.decode({'a': first, '[a]': second})['a'] as Map;
          if (identical(leftKey, rightKey)) {
            // Equal JS strings collide and both values are kept (a falsy
            // source is no longer skipped as of Node qs 6.17.2).
            expect(
              result.values.single,
              second.values.single == true
                  ? equals([false, true])
                  : equals([true, false]),
            );
          } else {
            expect(result.length, 2);
            expect(result[leftKey], isTrue);
            expect(result[rightKey], isFalse);
            expect(result.containsKey(freshString('singleton-key')), isFalse);
          }
        }
        expect(left.values.single, isTrue);
        expect(right.values.single, isFalse);
      }

      final standard = QS.decode({
        'a': <String, bool>{leftKey: true},
        '[a]': <String, bool>{rightKey: false},
      })['a'] as Map;
      expect(
          standard,
          equals({
            'singleton-key': [true, false]
          }));
    });

    test('overlays a list value onto the stored identity-map index key', () {
      final indexKey = freshString('1');
      final target = Map<String, dynamic>.identity()..[indexKey] = 'left';
      final result = QS.decode({
        'a': target,
        '[a]': <dynamic>[const Undefined(), 'right'],
      })['a'] as Map;

      expect(result.keys.single, same(indexKey));
      expect(result[indexKey], equals(['left', 'right']));
      expect(target[indexKey], 'left');
    });

    test('appends to a copied list while preserving its alias', () {
      final shared = <dynamic>['first'];
      final result = QS.decode({'a': shared, 'alias': shared, '[a]': 'next'});

      expect(result['a'], equals(['first', 'next']));
      expect(result['alias'], same(result['a']));
      expect(shared, equals(['first']));
    });

    test('copies a map pulled from a non-list iterable after a scalar', () {
      final shared = <String, dynamic>{'key': 'value'};
      final result = QS.decode({
        'a': 'first',
        '[a]': SingleItemIterable(shared),
        'alias': shared,
      });

      final list = result['a'] as List;
      expect(
          list,
          equals([
            'first',
            {'key': 'value'}
          ]));
      expect(list[1], same(result['alias']));
      expect(list[1], isNot(same(shared)));
    });

    test('structured copies retain list conflict metadata and aliases', () {
      final conflict = Utils.markConflict(<dynamic>['first'], BigInt.zero);
      final result = QS.decode({'a': conflict, 'alias': conflict});

      expect(result['a'], equals(['first']));
      expect(result['a'], isNot(same(conflict)));
      expect(result['alias'], same(result['a']));
      expect(Utils.isConflict(result['a']), isTrue);
    });

    test('plain map merges preserve the conflict index for the next append',
        () {
      final target = Utils.markConflict(
        <String, dynamic>{'0': 'first', '1': 'second'},
        BigInt.one,
      );
      final merged = Utils.merge(target, {'label': 'named'});
      expect(
          Utils.merge(merged, 'third'),
          equals({
            '0': 'first',
            '1': 'second',
            '2': 'third',
            'label': 'named',
          }));
      expect(target, equals({'0': 'first', '1': 'second'}));
    });

    test('conflict appends skip occupied identity-map index text', () {
      final firstKey = freshString('0');
      final occupiedKey = freshString('1');
      final conflict = Utils.markConflict(
        Map<String, dynamic>.identity()
          ..[firstKey] = 'first'
          ..[occupiedKey] = 'explicit',
        BigInt.zero,
      );

      final result = QS.decode({'a': conflict, '[a]': 'next'})['a'] as Map;
      expect(result.keys.toList(), equals(['0', '1', '2']));
      expect(result.values.toList(), equals(['first', 'explicit', 'next']));
      expect(result[occupiedKey], 'explicit');
      expect(conflict.length, 2);
    });

    test('broad maps with only string keys keep a copied target aliased', () {
      final target = <String, dynamic>{'first': 1};
      final source = <Object, dynamic>{'second': 2};
      final result = QS.decode({'a': target, '[a]': source, 'alias': target});

      expect(result['a'], equals({'first': 1, 'second': 2}));
      expect(result['alias'], same(result['a']));
      expect(target, equals({'first': 1}));
    });

    test('combines overflow values around occupied sorted-map keys', () {
      final overflow = Utils.markOverflow(
        SplayTreeMap<String, dynamic>()..['6'] = 'explicit',
        5,
      );
      final result = Utils.combine(overflow, ['first', 'second']) as Map;

      expect(result, same(overflow));
      expect(result, equals({'6': 'explicit', '7': 'first', '8': 'second'}));
      expect(Utils.getOverflowIndex(result), BigInt.from(8));
    });

    test('an empty overflow source carries its index into the merged map', () {
      final source = Utils.markOverflow(<String, dynamic>{}, 24);
      final plain = Utils.merge({'3': 'keep'}, source);
      expect(Utils.merge(plain, 'next'), equals({'3': 'keep', '25': 'next'}));

      final overflow = Utils.markOverflow(<String, dynamic>{'20': 'keep'}, 20);
      // Two arrays merge key by key, so an empty source adds nothing: the
      // next append follows the target's own maximum (Node qs 6.17.2).
      final merged = Utils.merge(overflow, source);
      expect(Utils.merge(merged, 'next'), equals({'20': 'keep', '21': 'next'}));
      expect(source, isEmpty);
    });

    test('generated source indices merge into the stored numeric identity key',
        () {
      final index = BigInt.parse('9007199254740992');
      final stored = freshString(index.toString());
      final target = Map<String, dynamic>.identity()..[stored] = 'left';
      final source = Utils.markOverflowBigInt(
        <String, dynamic>{freshString(index.toString()): 'right'},
        index,
        generatedIndices: {index},
      );
      final result = QS.decode({'a': target, '[a]': source})['a'] as Map;

      expect(result.keys.single, same(stored));
      expect(result[stored], equals(['left', 'right']));
      expect(Utils.getOverflowGeneratedIndices(result), {index});
    });

    test(
        'F03.6a: two-entry Map<Box, dynamic>.identity() across all merge paths and targeted key update',
        () {
      final b1 = Box('k', 1);
      final b2 = Box('k', 2);
      final idBox = Map<Box, dynamic>.identity()
        ..[b1] = 'first'
        ..[b2] = 'second';

      expect((QS.decode(<String, dynamic>{'a': idBox})['a'] as Map).length, 2);
      expect(
        (QS.decode(<String, dynamic>{
          'a': idBox,
          '[a]': <String, dynamic>{'extra': 'z'},
        })['a'] as Map)
            .length,
        3,
      );
      expect(
        (QS.decode(<String, dynamic>{
          'a': <String, dynamic>{'extra': 'z'},
          '[a]': idBox,
        })['a'] as Map)
            .length,
        3,
      );
      expect(
        (QS.decode(<String, dynamic>{
          'a[21]': 'x',
          '[a]': idBox,
          'a': 'y',
        })['a'] as Map)
            .length,
        4,
      );
      expect(
        (QS.decode(<String, dynamic>{
          'a': idBox,
          'a[21]': 'x',
          '[a]': 'y',
        })['a'] as Map)
            .length,
        4,
      );
      expect(
        (QS.decode(<String, dynamic>{
          'a[b]': 'x',
          'a': 'y',
          '[a]': idBox,
        })['a'] as Map)
            .length,
        4,
      );

      // Merging map with exact b1 key updates ONLY b1, leaving b2 untouched.
      final updated = QS.decode(<String, dynamic>{
        'a': idBox,
        '[a]': <dynamic, dynamic>{b1: 'updated'},
      })['a'] as Map;
      expect(updated.length, equals(2));
      expect(updated[b1], equals(['first', 'updated']));
      expect(updated[b2], equals('second'));
    });

    test(
        'F03.6b: pure String identity map occupied-slot skip, later explicit slot merge, two 555s, and two-shift provenance',
        () {
      // Later explicit synthesized numeric key merges cleanly into ONE entry on both VM & dart2js.
      final kBase = freshString('keep_key');
      final idStr = Map<String, dynamic>.identity()..[kBase] = 'v';
      final mergedExplicit = QS.decode(<String, dynamic>{
        'a[9007199254740991]': 'x',
        '[a]': idStr,
        'a': 'y',
        'a[9007199254740992]': 'kept',
      })['a'] as Map;
      final entries992 = mergedExplicit.entries
          .where((e) => e.key == '9007199254740992')
          .toList();
      expect(entries992.length, equals(1));
      expect(entries992.single.value, equals(['y', 'kept']));

      // Occupied numeric-slot skip on pure identity map.
      final k992 = freshString('9007199254740992');
      final pureWith992 = Map<String, dynamic>.identity()..[k992] = 'kept';
      final skipped = QS.decode(<String, dynamic>{
        'a[9007199254740991]': 'x',
        '[a]': pureWith992,
        'a': 'y',
      })['a'] as Map;
      expect(
        skipped.entries.where((e) => e.key == '9007199254740992').length,
        equals(1),
      );
      expect(
        skipped.entries.singleWhere((e) => e.key == '9007199254740992').value,
        equals('kept'),
      );
      expect(
        skipped.entries.singleWhere((e) => e.key == '9007199254740993').value,
        equals('y'),
      );

      // Per-reference generated provenance across TWO consecutive shifts.
      // The `0` slot makes each scalar merge shift the source (a source without
      // `0` keeps its indices as of Node qs 6.17.2).
      final ov0 = Utils.markOverflowBigInt(
        <String, dynamic>{'0': 'w', '9007199254740991': 'x'},
        BigInt.parse('9007199254740991'),
      );
      final ovAppended = Utils.merge(ov0, 'y') as Map;
      final explicitKey = freshString('9007199254740992');
      final explicitIdMap = Map<String, dynamic>.identity()
        ..[explicitKey] = 'kept';
      final combined = Utils.merge(ovAppended, explicitIdMap) as Map;
      final shift1 = Utils.merge('s1', combined) as Map;
      final shift2 = Utils.merge('s2', shift1) as Map;

      if (!isJs) {
        // VM: separately-allocated explicit '9007199254740992' stays verbatim across BOTH shifts,
        // while generated 'x' and 'y' advance cleanly.
        expect(
          shift1.entries.singleWhere((e) => e.key == '0').value,
          equals('s1'),
        );
        expect(
          shift1.entries.singleWhere((e) => e.key == '1').value,
          equals('w'),
        );
        expect(
          shift1.entries.singleWhere((e) => e.key == '9007199254740992').value,
          equals('kept'),
        );
        expect(
          shift1.entries.singleWhere((e) => e.key == '9007199254740993').value,
          equals('x'),
        );
        expect(
          shift1.entries.singleWhere((e) => e.key == '9007199254740994').value,
          equals('y'),
        );

        expect(
          shift2.entries.singleWhere((e) => e.key == '0').value,
          equals('s2'),
        );
        expect(
          shift2.entries.singleWhere((e) => e.key == '1').value,
          equals('s1'),
        );
        expect(
          shift2.entries.singleWhere((e) => e.key == '2').value,
          equals('w'),
        );
        expect(
          shift2.entries.singleWhere((e) => e.key == '9007199254740992').value,
          equals('kept'),
        );
        expect(
          shift2.entries.singleWhere((e) => e.key == '9007199254740994').value,
          equals('x'),
        );
        expect(
          shift2.entries.singleWhere((e) => e.key == '9007199254740995').value,
          equals('y'),
        );

        // Two distinct "555" caller keys in pure identity map survive overflow merge and shift!
        final k555a = freshString('555');
        final k555b = freshString('555');
        expect(identical(k555a, k555b), isFalse);
        final idTwo555 = Map<String, dynamic>.identity()
          ..[k555a] = 'first'
          ..[k555b] = 'second';
        final merged555 = QS.decode(<String, dynamic>{
          'a[0]': 'z',
          'a[21]': 'x',
          '[a]': idTwo555,
        })['a'] as Map;
        expect(merged555.length, equals(4));
        expect(merged555[k555a], equals('first'));
        expect(merged555[k555b], equals('second'));

        final shifted555 = Utils.merge('s', merged555) as Map;
        expect(shifted555.length, equals(5));
        expect(
          shifted555.entries.singleWhere((e) => e.key == '1').value,
          equals('z'),
        );
        expect(
          shifted555.entries.singleWhere((e) => e.key == '0').value,
          equals('s'),
        );
        expect(
          shifted555.entries.singleWhere((e) => e.key == '22').value,
          equals('x'),
        );
        expect(
          shifted555.entries.singleWhere((e) => e.key == '556').value,
          equals('first'),
        );
        expect(
          shifted555.entries.singleWhere((e) => e.key == '557').value,
          equals('second'),
        );

        // Exact reference key update on pure String identity map merges ONLY k1.
        final k1 = freshString('same_key');
        final k2 = freshString('same_key');
        final idTwoSame = Map<String, dynamic>.identity()
          ..[k1] = 'first'
          ..[k2] = 'second';
        final targeted = QS.decode(<String, dynamic>{
          'a': idTwoSame,
          '[a]': <String, dynamic>{k1: 'updated'},
        })['a'] as Map;
        expect(targeted.length, equals(2));
        expect(targeted[k1], equals(['first', 'updated']));
        expect(targeted[k2], equals('second'));
      } else {
        // dart2js: JS strings are value primitives so equal '9007199254740992' merges
        // into ['y', 'kept'] and shifts cleanly across both shifts.
        expect(
          shift1,
          equals({
            '0': 's1',
            '1': 'w',
            '9007199254740992': 'x',
            '9007199254740993': ['y', 'kept'],
          }),
        );
        expect(
          shift2,
          equals({
            '0': 's2',
            '1': 's1',
            '2': 'w',
            '9007199254740993': 'x',
            '9007199254740994': ['y', 'kept'],
          }),
        );
      }
    });
  });
}
