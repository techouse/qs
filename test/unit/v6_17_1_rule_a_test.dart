import 'dart:collection'
    show HashMap, IterableBase, LinkedHashMap, Queue, SplayTreeMap;

import 'package:qs_dart/qs_dart.dart';
import 'package:qs_dart/src/models/undefined.dart';
import 'package:qs_dart/src/utils.dart';
import 'package:test/test.dart';

const bool _isJs = identical(0, 0.0);

String _freshString(final String value) =>
    String.fromCharCodes(value.codeUnits);

final class _Box {
  _Box(this.v, [this.order = 0]);

  final String v;
  final int order;

  @override
  bool operator ==(final Object other) => other is _Box && other.v == v;

  @override
  int get hashCode => v.hashCode;

  @override
  String toString() => 'Box($v,$order)';
}

final class _SingleItemIterable<T> extends Iterable<T> {
  const _SingleItemIterable(this._item);

  final T _item;

  @override
  Iterator<T> get iterator => <T>[_item].iterator;
}

void main() {
  group('qs v6.17.1 Rule A: U1, U2, U21 merge & conflict lifecycle', () {
    test(
        'counts elements, not the sparse span, for a scalar prepended to a list',
        () {
      const input = 'a=x&a[19]=y';
      // two elements fit `listLimit: 20`, however far apart they sit (6.17.2)
      expect(QS.decode(input)['a'], equals(['x', 'y']));
      expect(
        QS.decode(input, const DecodeOptions(throwOnLimitExceeded: true))['a'],
        equals(['x', 'y']),
      );
      // a third element does not fit `listLimit: 2`
      expect(
        () => QS.decode(
          'a=x&a[1]=y&a[2]=z',
          const DecodeOptions(listLimit: 2, throwOnLimitExceeded: true),
        ),
        throwsRangeError,
      );
    });

    test('checks sparse list collisions before normalizing to a map', () {
      final left = <dynamic>[const Undefined(), 'keep'];
      final right = <dynamic>[const Undefined(), 'add'];
      final input = {'a': left, '[a]': right};
      final soft = QS.decode(
        input,
        const DecodeOptions(parseLists: false, listLimit: 1),
      )['a'];
      expect(soft, equals({'1': 'keep', '2': 'add'}));
      expect(Utils.isOverflow(soft), isTrue);
      expect(Utils.getOverflowIndex(soft as Map), BigInt.from(2));
      expect(
        () => QS.decode(
          input,
          const DecodeOptions(
            parseLists: false,
            listLimit: 1,
            throwOnLimitExceeded: true,
          ),
        ),
        throwsRangeError,
      );

      final withinLimit = QS.decode(
        input,
        const DecodeOptions(
          parseLists: false,
          listLimit: 2,
          throwOnLimitExceeded: true,
        ),
      )['a'];
      expect(withinLimit, equals({'1': 'keep', '2': 'add'}));
      expect(Utils.isOverflow(withinLimit), isFalse);
      expect(left, equals([const Undefined(), 'keep']));
      expect(right, equals([const Undefined(), 'add']));
    });

    test('normalizes an in-limit sparse list after a scalar append', () {
      final list = <dynamic>[const Undefined(), 'keep'];
      final result = QS.decode(
        {'a': list, '[a]': 'add'},
        const DecodeOptions(
          parseLists: false,
          listLimit: 2,
          throwOnLimitExceeded: true,
        ),
      )['a'];

      expect(result, equals({'1': 'keep', '2': 'add'}));
      expect(Utils.isOverflow(result), isFalse);
      expect(list, equals([const Undefined(), 'keep']));
    });

    test('U1: bounds alternating object/primitive conflicts under strictMerge',
        () {
      expect(
        QS.decode('a[z]=o&a=p&a[y]=q&[a]=r'),
        equals({
          'a': {
            '0': {'z': 'o'},
            '1': 'p',
            'y': 'q',
            '2': 'r',
          },
        }),
      );

      // Preserves conflict mark across list growth before list -> map conversion.
      expect(
        QS.decode('a[b]=x&a=y&a[]=z&a[c]=w&[a]=t'),
        equals({
          'a': {
            '0': {'b': 'x'},
            '1': 'y',
            '2': 'z',
            'c': 'w',
            '3': 't',
          },
        }),
      );
      expect(
        QS.decode('a[b]=x&a=y&[a]=z&a[c]=w&[a]=u'),
        equals({
          'a': {
            '0': {'b': 'x'},
            '1': 'y',
            '2': 'z',
            'c': 'w',
            '3': 'u',
          },
        }),
      );
      expect(
        QS.decode('a[b]=x&a=y&[a]=z&a[c]=w&a[0]=u'),
        equals({
          'a': {
            '0': [
              {'b': 'x'},
              'u',
            ],
            '1': 'y',
            '2': 'z',
            'c': 'w',
          },
        }),
      );

      // Conflict map updates conflictMax for canonical numeric keys only.
      expect(
        QS.decode('a[z]=o&a=p&a[y]=q&a[10]=w&[a]=t'),
        equals({
          'a': {
            '0': {'z': 'o'},
            '1': 'p',
            'y': 'q',
            '10': 'w',
            '11': 't',
          },
        }),
      );
      expect(
        QS.decode('a[z]=o&a=p&a[01]=w&[a]=t'),
        equals({
          'a': {
            '0': {'z': 'o'},
            '1': 'p',
            '01': 'w',
            '2': 't',
          },
        }),
      );
    });

    test(
        'U1: conflict append respects throwOnLimitExceeded unless already overflowed',
        () {
      expect(
        () => QS.decode(
          'a[z]=o&a=p&a[y]=q&[a]=r',
          const DecodeOptions(listLimit: 2, throwOnLimitExceeded: true),
        ),
        throwsA(isA<RangeError>()),
      );

      // Already-overflowed container runs overflow branch first (does not throw).
      final conflictMap = Utils.markConflict(
        Utils.markOverflow(<String, dynamic>{'0': 'a', '1': 'b'}, 1),
        BigInt.one,
      );
      final merged = Utils.merge(
        conflictMap,
        'c',
        const DecodeOptions(listLimit: 2, throwOnLimitExceeded: true),
      );
      expect(merged, equals({'0': 'a', '1': 'b', '2': 'c'}));
      expect(Utils.isOverflow(merged), isTrue);
    });

    test(
        'U1: primitive-first strictMerge conflicts also append later conflicts',
        () {
      // Node qs 6.17.2: the conflict that starts with the primitive is
      // conflict-marked too, so `[a]=r` appends instead of wrapping a pair.
      expect(
        QS.decode('a=p&a[z]=o&a[y]=q&[a]=r'),
        equals({
          'a': {
            '0': 'p',
            '1': {'z': 'o'},
            '2': 'r',
            'y': 'q',
          },
        }),
      );
    });

    test('U1: overflow provenance and max-index seeding on map+overflow merge',
        () {
      expect(
        QS.decode('a[21]=x&a=y'),
        equals({
          'a': {'21': 'x', '22': 'y'},
        }),
      );
      // the target takes 0; an overflow source without 0 keeps its indices
      expect(
        QS.decode('a=y&a[21]=x'),
        equals({
          'a': {'0': 'y', '21': 'x'},
        }),
      );
      expect(
        QS.decode('a[10]=p&a[21]=q&a=r'),
        equals({
          'a': {'10': 'p', '21': 'q', '22': 'r'},
        }),
      );

      // Target plain map has higher canonical numeric key than source overflow maxIndex.
      final plainTarget = <String, dynamic>{'30': 'p', '040': 'noncanonical'};
      final overflowSource =
          Utils.markOverflow(<String, dynamic>{'21': 'q'}, 21);
      final merged = Utils.merge(plainTarget, overflowSource) as Map;
      expect(Utils.isOverflow(merged), isTrue);
      expect(Utils.getOverflowIndex(merged), equals(BigInt.from(30)));
      final appended = Utils.merge(merged, 'r');
      expect(
        appended,
        equals({'30': 'p', '040': 'noncanonical', '21': 'q', '31': 'r'}),
      );

      // Merging two overflow maps seeds max(tMax, sMax).
      final ov1 = Utils.markOverflow(<String, dynamic>{'25': 'a'}, 25);
      final ov2 = Utils.markOverflow(<String, dynamic>{'21': 'b'}, 21);
      final both = Utils.merge(ov1, ov2) as Map;
      expect(Utils.getOverflowIndex(both), equals(BigInt.from(25)));
      expect(
        Utils.merge(both, 'c'),
        equals({'25': 'a', '21': 'b', '26': 'c'}),
      );
    });

    test('U2: enforces listLimit on 2-element colliding pairs', () {
      for (final limit in [0, 1]) {
        final soft = DecodeOptions(listLimit: limit);
        final strict = DecodeOptions(
          listLimit: limit,
          throwOnLimitExceeded: true,
        );

        final primSoft = QS.decode('[a]=x&a=y', soft);
        expect(
            primSoft,
            equals({
              'a': {'0': 'x', '1': 'y'}
            }));
        expect(Utils.isOverflow(primSoft['a']), isTrue);
        expect(Utils.isConflict(primSoft['a']), isFalse);
        expect(
            () => QS.decode('[a]=x&a=y', strict), throwsA(isA<RangeError>()));

        final objSoft = QS.decode('a[b]=x&a=y', soft);
        expect(
          objSoft,
          equals({
            'a': {
              '0': {'b': 'x'},
              '1': 'y',
            },
          }),
        );
        expect(Utils.isOverflow(objSoft['a']), isTrue);
        expect(Utils.isConflict(objSoft['a']), isFalse);
        expect(
          () => QS.decode('a[b]=x&a=y', strict),
          throwsA(isA<RangeError>()),
        );
      }

      // When 2 <= listLimit, object-first strictMerge returns conflict-marked 2-element list.
      final within = QS.decode('a[b]=x&a=y', const DecodeOptions(listLimit: 2));
      expect(
        within['a'],
        equals([
          {'b': 'x'},
          'y',
        ]),
      );
      expect(Utils.isConflict(within['a']), isTrue);
      expect(Utils.isOverflow(within['a']), isFalse);
    });

    test('U21: unified sparse+dense list merge and occupied-slot counting', () {
      expect(
        QS.decode('a[]=x&a[2]=z&a[1]=y'),
        equals({
          'a': ['x', 'y', 'z'],
        }),
      );
      expect(
        QS.decode('a[]=new&a[19]=19&a[0]=0'),
        equals({
          'a': ['new', '19', '0'],
        }),
      );
      expect(
        QS.decode('a[19]=x&a=y'),
        equals({
          'a': ['x', 'y'],
        }),
      );
      expect(
        QS.decode('a[1]=x&a[]=y&a[]=z', const DecodeOptions(listLimit: 2)),
        equals({
          'a': {'0': 'y', '1': 'x', '2': 'z'},
        }),
      );
      expect(
        () => QS.decode(
          'a[1]=x&a[]=y&a[]=z',
          const DecodeOptions(listLimit: 2, throwOnLimitExceeded: true),
        ),
        throwsA(isA<RangeError>()),
      );

      // Colliding container elements merge recursively (both Map and List).
      expect(
        QS.decode('a[0][x]=1&a[0][y]=2'),
        equals({
          'a': [
            {'x': '1', 'y': '2'},
          ],
        }),
      );
      expect(
        QS.decode('a[0][0]=x&a[0][1]=y'),
        equals({
          'a': [
            ['x', 'y'],
          ],
        }),
      );
      expect(
        QS.decode('a[0][]=x&a[0][]=y'),
        equals({
          'a': [
            ['x', 'y'],
          ],
        }),
      );

      // Overflow map conversion omits Undefined holes.
      final sparseListScalar = Utils.merge(
        [const Undefined(), 'x'],
        'y',
        const DecodeOptions(listLimit: 1),
      );
      expect(sparseListScalar, equals({'1': 'x', '2': 'y'}));
      expect(Utils.isOverflow(sparseListScalar), isTrue);
      expect(
        Utils.getOverflowIndex(sparseListScalar as Map),
        equals(BigInt.from(2)),
      );

      // null values are occupied (distinct from Undefined holes).
      final withNull = Utils.merge(
        [null, 'x'],
        'y',
        const DecodeOptions(listLimit: 2),
      );
      expect(withNull, equals({'0': null, '1': 'x', '2': 'y'}));
      expect(Utils.isOverflow(withNull), isTrue);

      // Scalar-first sparse list merges preserve Undefined holes before listLimit
      // enforcement, matching Node qs v6.17.1.
      // ...but only the elements that exist count toward the limit (6.17.2).
      expect(
        QS.decode(
          'a=s&a[1]=x',
          const DecodeOptions(listLimit: 2, throwOnLimitExceeded: true),
        ),
        equals({
          'a': ['s', 'x'],
        }),
      );
      expect(
        QS.decode(
          'a=s&a[1]=x',
          const DecodeOptions(listLimit: 2),
        ),
        equals({
          'a': ['s', 'x'],
        }),
      );
      expect(
        QS.decode(
          'a[q][1]=v&a[0]=x&a[0][1]=z&a[][1]=',
          const DecodeOptions(listLimit: 2, throwOnLimitExceeded: true),
        ),
        equals({
          'a': {
            'q': ['v'],
            '0': ['x', 'z'],
            '1': '',
          },
        }),
      );
      expect(
        QS.decode(
          'a[q][1]=v&a[0]=x&a[0][1]=z&a[][1]=',
          const DecodeOptions(listLimit: 2),
        ),
        equals({
          'a': {
            'q': ['v'],
            '0': ['x', 'z'],
            '1': '',
          },
        }),
      );
      expect(
        QS.decode('a[][1]=w&a[2]=x&a[1]=z'),
        equals({
          'a': ['w', 'x', 'z'],
        }),
      );
      expect(
        QS.decode(
          'a=&a[1][1]=q,x,y&[a]=q,x,y',
          const DecodeOptions(comma: true, listLimit: 2),
        ),
        equals({
          'a': {
            '0': '',
            '1': 'x',
            '2': [
              {'0': 'q', '1': 'x', '2': 'y'},
            ],
            '3': 'q',
            '4': 'y',
          },
        }),
      );
    });
  });

  group('qs v6.17.1 D9 boundary acceptance matrix (VM & dart2js)', () {
    final hugeKey = '9' * 4301;

    final overflowBoundaries = <String>[
      '2147483647',
      '2147483648',
      '4294967295',
      '9007199254740991',
    ];
    final plainBoundaries = <String>[
      '9007199254740992',
      '9007199254740993',
      '18446744073709551615',
      hugeKey,
    ];
    final allBoundaries = <String>[...overflowBoundaries, ...plainBoundaries];

    test('duplicate-combine matches across all 8 boundaries', () {
      for (final n in allBoundaries) {
        expect(
          QS.decode('a[$n]=x&a=y&a=z'),
          equals({
            'a': {'0': 'y', '1': 'z', n: 'x'},
          }),
          reason: 'duplicate-combine at N=$n',
        );
      }
    });

    test(
        'overflow boundaries <= 2^53 - 1 shift and append with BigInt precision',
        () {
      for (final n in overflowBoundaries) {
        final nBig = BigInt.parse(n);
        final nPlus1 = (nBig + BigInt.one).toString();
        final nPlus2 = (nBig + BigInt.two).toString();

        expect(
          QS.decode('a[$n]=x&a=y'),
          equals({
            'a': {n: 'x', nPlus1: 'y'},
          }),
          reason: 'forward at N=$n',
        );
        expect(
          QS.decode('a=y&a[$n]=x'),
          equals({
            'a': {'0': 'y', n: 'x'},
          }),
          reason: 'reverse at N=$n',
        );
        expect(
          QS.decode('a[$n]=x&a=y&[a]=z'),
          equals({
            'a': {n: 'x', nPlus1: 'y', nPlus2: 'z'},
          }),
          reason: '2x append at N=$n',
        );
      }
    });

    test('plain boundaries >= 2^53 stay non-index string keys (Decision D9)',
        () {
      for (final n in plainBoundaries) {
        expect(
          QS.decode('a[$n]=x&a=y'),
          equals({
            'a': [
              {n: 'x'},
              'y',
            ],
          }),
          reason: 'forward at N=${n.length > 30 ? "<4301 digits>" : n}',
        );
        expect(
          QS.decode('a=y&a[$n]=x'),
          equals({
            'a': [
              'y',
              {n: 'x'},
            ],
          }),
          reason: 'reverse at N=${n.length > 30 ? "<4301 digits>" : n}',
        );
        expect(
          QS.decode('a[$n]=x&a=y&[a]=z'),
          equals({
            'a': [
              {n: 'x'},
              'y',
              'z',
            ],
          }),
          reason: '2x append at N=${n.length > 30 ? "<4301 digits>" : n}',
        );
      }
    });

    test(
        'occupied-key, direct combine, append-then-shift, and 4301-digit fixtures',
        () {
      // Explicit key before append.
      expect(
        QS.decode('a[9007199254740991]=x&a[9007199254740992]=kept&a=y'),
        equals({
          'a': {
            '9007199254740991': 'x',
            '9007199254740992': 'kept',
            '9007199254740993': 'y',
          },
        }),
      );

      // Explicit key after append.
      expect(
        QS.decode('a[9007199254740991]=x&a=y&a[9007199254740992]=kept'),
        equals({
          'a': {
            '9007199254740991': 'x',
            '9007199254740992': ['y', 'kept'],
          },
        }),
      );

      // Explicit key after shift.
      expect(
        QS.decode('a=y&a[9007199254740991]=x&a[9007199254740992]=kept'),
        equals({
          'a': {
            '0': 'y',
            '9007199254740991': 'x',
            '9007199254740992': 'kept',
          },
        }),
      );

      // Direct occupied-key combine.
      final ovCombine = Utils.markOverflowBigInt(
        <String, dynamic>{
          '9007199254740991': 'x',
          '9007199254740992': 'kept',
        },
        BigInt.parse('9007199254740991'),
      );
      final combined = Utils.combine(ovCombine, 'y') as Map<String, dynamic>;
      expect(
        combined,
        equals({
          '9007199254740991': 'x',
          '9007199254740992': 'kept',
          '9007199254740993': 'y',
        }),
      );
      expect(
        Utils.getOverflowIndex(combined),
        equals(BigInt.parse('9007199254740993')),
      );
      expect(
        Utils.getOverflowGeneratedIndices(combined),
        equals({BigInt.parse('9007199254740993')}),
      );

      // Direct explicit-key merge without a `0` slot: the scalar takes `0`
      // and the source keeps the indices it was given (Node qs 6.17.2).
      final ovNoShift = Utils.markOverflowBigInt(
        <String, dynamic>{
          '9007199254740991': 'x',
          '9007199254740992': 'kept',
        },
        BigInt.parse('9007199254740992'),
      );
      final unshiftedExplicit =
          Utils.merge('s', ovNoShift) as Map<String, dynamic>;
      expect(
        unshiftedExplicit,
        equals({
          '0': 's',
          '9007199254740991': 'x',
          '9007199254740992': 'kept',
        }),
      );
      expect(
        Utils.getOverflowIndex(unshiftedExplicit),
        equals(BigInt.parse('9007199254740992')),
      );

      // Direct explicit-key-before-shift: a source holding `0` shifts by one.
      final ovShift = Utils.markOverflowBigInt(
        <String, dynamic>{
          '0': 'z',
          '9007199254740991': 'x',
          '9007199254740992': 'kept',
        },
        BigInt.parse('9007199254740992'),
      );
      final shiftedExplicit = Utils.merge('s', ovShift) as Map<String, dynamic>;
      expect(
        shiftedExplicit,
        equals({
          '0': 's',
          '1': 'z',
          // 2^53 is not an array index (Decision D9): it stays a named key and
          // the shifted index 2^53 - 1 + 1 moves to the next free slot.
          '9007199254740992': 'kept',
          '9007199254740993': 'x',
        }),
      );
      expect(
        Utils.getOverflowIndex(shiftedExplicit),
        equals(BigInt.parse('9007199254740993')),
      );

      // Direct append-then-shift (preserves exact order, zero swaps).
      final ovBase = Utils.markOverflowBigInt(
        <String, dynamic>{'9007199254740991': 'x'},
        BigInt.parse('9007199254740991'),
      );
      final ovAppended = Utils.merge(ovBase, 'y') as Map<String, dynamic>;
      expect(
        ovAppended,
        equals({'9007199254740991': 'x', '9007199254740992': 'y'}),
      );
      expect(
        Utils.getOverflowGeneratedIndices(ovAppended),
        equals({BigInt.parse('9007199254740992')}),
      );
      // No `0` slot: the scalar goes first and nothing shifts.
      final ovUnshifted = Utils.merge('s', ovAppended) as Map<String, dynamic>;
      expect(
        ovUnshifted.keys.toList(),
        equals(['0', '9007199254740991', '9007199254740992']),
      );
      expect(
        Utils.getOverflowIndex(ovUnshifted),
        equals(BigInt.parse('9007199254740992')),
      );

      // With a `0` slot (a list-like append): shift preserves generated provenance.
      final ovZero = Utils.markOverflowBigInt(
        <String, dynamic>{'0': 'w', '9007199254740991': 'x'},
        BigInt.parse('9007199254740991'),
      );
      final ovZeroAppended = Utils.merge(ovZero, 'y') as Map<String, dynamic>;
      final ovShifted =
          Utils.merge('s', ovZeroAppended) as Map<String, dynamic>;
      expect(
        ovShifted.keys.toList(),
        equals(['0', '1', '9007199254740992', '9007199254740993']),
      );
      expect(
        ovShifted,
        equals({
          '0': 's',
          '1': 'w',
          '9007199254740992': 'x',
          '9007199254740993': 'y',
        }),
      );
      expect(
        Utils.getOverflowIndex(ovShifted),
        equals(BigInt.parse('9007199254740993')),
      );
      expect(
        Utils.getOverflowGeneratedIndices(ovShifted),
        equals({
          BigInt.parse('9007199254740992'),
          BigInt.parse('9007199254740993'),
        }),
      );

      // Direct explicit-key + append + shift.
      final parsedCombo =
          QS.decode('a[9007199254740991]=x&a[9007199254740992]=kept&a=y');
      final shiftedCombo = Utils.merge('s', parsedCombo['a']) as Map;
      expect(
        shiftedCombo,
        equals({
          '0': 's',
          '9007199254740991': 'x',
          '9007199254740992': 'kept',
          '9007199254740993': 'y',
        }),
      );

      // Direct mixed overflow map with 4,301-digit explicit key + append + shift.
      final ovHuge = Utils.markOverflowBigInt(
        <String, dynamic>{
          '0': 'z',
          '9007199254740991': 'x',
          hugeKey: 'big',
        },
        BigInt.parse('9007199254740991'),
      );
      final ovHugeAppended = Utils.merge(ovHuge, 'y') as Map<String, dynamic>;
      final ovHugeShifted =
          Utils.merge('s', ovHugeAppended) as Map<String, dynamic>;
      expect(
        ovHugeShifted,
        equals({
          '0': 's',
          '1': 'z',
          '9007199254740992': 'x',
          '9007199254740993': 'y',
          hugeKey: 'big',
        }),
      );
    });

    test('compact-reinsert-shift invalidates generated provenance', () {
      final ov = Utils.markOverflowBigInt(
        <String, dynamic>{'9007199254740991': 'x'},
        BigInt.parse('9007199254740991'),
      );
      Utils.combine(ov, const Undefined());

      // Assert BEFORE compact: generated slot exists and is tracked.
      expect(ov.containsKey('9007199254740992'), isTrue);
      expect(
        Utils.getOverflowGeneratedIndices(ov),
        contains(BigInt.parse('9007199254740992')),
      );

      Utils.compact(ov);

      // Assert AFTER compact: slot removed and provenance cleared.
      expect(ov.containsKey('9007199254740992'), isFalse);
      expect(
        Utils.getOverflowGeneratedIndices(ov)
                ?.contains(BigInt.parse('9007199254740992')) ??
            false,
        isFalse,
      );

      // Reinsert explicit key at 9007199254740992, then shift with 's'.
      final reinserted =
          Utils.merge(ov, <String, dynamic>{'9007199254740992': 'explicit'})
              as Map<String, dynamic>;
      final shifted = Utils.merge('s', reinserted) as Map<String, dynamic>;
      expect(
        shifted,
        equals({
          '0': 's',
          '9007199254740991': 'x',
          '9007199254740992': 'explicit',
        }),
      );

      // Pure-identity compact invalidation + copyInput metadata preservation.
      final idOv = Map<String, dynamic>.identity()..['9007199254740991'] = 'x';
      final idCopy = Utils.copyInputValue(
        Utils.markOverflowBigInt(idOv, BigInt.parse('9007199254740991')),
        Map<Object, Object>.identity(),
      ) as Map<String, dynamic>;
      Utils.combine(idCopy, const Undefined());
      expect(
        Utils.getOverflowGeneratedIndices(idCopy),
        contains(BigInt.parse('9007199254740992')),
      );
      expect(Utils.getOverflowGeneratedKeyRefs(idCopy), isNotEmpty);
      Utils.compact(idCopy);
      expect(Utils.getOverflowGeneratedIndices(idCopy), isNull);
      expect(Utils.getOverflowGeneratedKeyRefs(idCopy), isNull);

      // Pure-identity combine with iterable spreads & updates generated provenance.
      final idMulti = Utils.copyInputValue(
        Utils.markOverflowBigInt(
          Map<String, dynamic>.identity()..['9007199254740991'] = 'x',
          BigInt.parse('9007199254740991'),
        ),
        Map<Object, Object>.identity(),
      ) as Map<String, dynamic>;
      Utils.combine(idMulti, ['y', 'z']);
      expect(
        Utils.getOverflowIndex(idMulti),
        equals(BigInt.parse('9007199254740993')),
      );
      expect(
        Utils.getOverflowGeneratedIndices(idMulti),
        equals({
          BigInt.parse('9007199254740992'),
          BigInt.parse('9007199254740993'),
        }),
      );
    });
  });

  group('qs v6.17.1 U11 & F03 structured-input copy and map key-policy parity',
      () {
    test('F03.1: generic non-List/non-Set Iterable retained as element 0', () {
      const iterable = _SingleItemIterable<String>('x');
      final res = QS.decode(<String, dynamic>{'a': iterable, '[a]': 'y'});
      final list = res['a'] as List;
      expect(list.length, equals(2));
      expect(list[0], same(iterable));
      expect(list[1], equals('y'));
    });

    test('F03.2: identity-backed Set preserves equal-but-distinct instances',
        () {
      final b1 = _Box('k', 1);
      final b2 = _Box('k', 2);
      final idSet = Set<_Box>.identity()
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
        'a[]': _SingleItemIterable<dynamic>(d2),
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
        (d) => _SingleItemIterable<dynamic>(d),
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
      final customBox = LinkedHashMap<_Box, int>(
        equals: (a, b) => a.v == b.v,
        hashCode: (a) => a.v.hashCode,
      )..[_Box('a')] = 1;

      final copied = QS.decode(<String, dynamic>{'a': customBox})['a'] as Map;
      expect(copied, isNot(same(customBox)));
      expect(copied[_Box('a')], equals(1));

      final merged = QS.decode(<String, dynamic>{
        'a': customBox,
        '[a]': <String, dynamic>{'extra': 'z'},
      })['a'] as Map;
      expect(merged[_Box('a')], equals(1));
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
        ..[_Box('a')] = 20;

      final copied = QS.decode(<String, dynamic>{'a': customNum})['a'] as Map;
      expect(copied, isNot(same(customNum)));
      expect(copied[_Box('a')], equals(20));
      expect(copied[1], equals(10));

      final merged = QS.decode(<String, dynamic>{
        'a': customNum,
        '[a]': <String, dynamic>{'extra': 'z'},
      })['a'] as Map;
      expect(merged[_Box('a')], equals(20));
      expect(merged[1], equals(10));
      expect(merged['extra'], equals('z'));
      expect(customNum.length, equals(2));
    });

    test(
        'F03.5c: two-entry SplayTreeMap<Box, dynamic> with equal-value keys preserves both across all merge paths',
        () {
      final b1 = _Box('k', 1);
      final b2 = _Box('k', 2);
      final splay = SplayTreeMap<_Box, dynamic>(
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
      expect(copied[_Box('k')], isNull);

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
      if (!_isJs) {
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
      if (!_isJs) {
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
      final b1 = _Box('k', 1);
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
        expect(out[_Box('k')], isNull);
      }

      final s1 = _freshString('key_one');
      final s2 = _freshString('key_one');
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
        if (!_isJs) {
          expect(identical(s1, s2), isFalse);
          expect(out[s2], isNull);
        }
      }

      // HashMap.identity() verified type coverage as well.
      final hashId = HashMap<Object, int>.identity()..[1] = 42;
      final outHash = QS.decode(<String, dynamic>{'a': hashId})['a'] as Map;
      expect(outHash[1], equals(42));
      if (!_isJs) {
        expect(outHash[1.0], isNull);
      }
    });

    test('merges boolean-valued singleton identity maps by key identity', () {
      final leftKey = _freshString('singleton-key');
      final rightKey = _freshString('singleton-key');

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
            expect(result.containsKey(_freshString('singleton-key')), isFalse);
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
      final indexKey = _freshString('1');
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
        '[a]': _SingleItemIterable(shared),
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
      final firstKey = _freshString('0');
      final occupiedKey = _freshString('1');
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
      final stored = _freshString(index.toString());
      final target = Map<String, dynamic>.identity()..[stored] = 'left';
      final source = Utils.markOverflowBigInt(
        <String, dynamic>{_freshString(index.toString()): 'right'},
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
      final b1 = _Box('k', 1);
      final b2 = _Box('k', 2);
      final idBox = Map<_Box, dynamic>.identity()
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
      final kBase = _freshString('keep_key');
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
      final k992 = _freshString('9007199254740992');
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
      final explicitKey = _freshString('9007199254740992');
      final explicitIdMap = Map<String, dynamic>.identity()
        ..[explicitKey] = 'kept';
      final combined = Utils.merge(ovAppended, explicitIdMap) as Map;
      final shift1 = Utils.merge('s1', combined) as Map;
      final shift2 = Utils.merge('s2', shift1) as Map;

      if (!_isJs) {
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
        final k555a = _freshString('555');
        final k555b = _freshString('555');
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
        final k1 = _freshString('same_key');
        final k2 = _freshString('same_key');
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

    test('compacting a generated overflow hole clears only its provenance', () {
      final removedIndex = BigInt.parse('9007199254740992');
      final retainedIndex = removedIndex + BigInt.one;
      final removedKey = _freshString(removedIndex.toString());
      final retainedKey = _freshString(retainedIndex.toString());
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
      final key = _freshString(index.toString());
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
      final k1 = _Box('k', 1);
      final k2 = _Box('k', 2);
      final hybridTarget = Map<Object, dynamic>.identity();
      hybridTarget[k1] = 'preserved';
      hybridTarget[k2] = hybridTarget;
      final sKey = _freshString('s');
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
      final stdK1 = _Box('std', 1);
      final stdK2 = _Box('std', 2);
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
      final k20a = _freshString('20');
      final k20b = _freshString('20');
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
      final target21 = _freshString('21');
      final source21 = _freshString('21');
      final pureTriggerKey = _freshString('p');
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

      if (!_isJs) {
        // VM pure-identity generated-key reference provenance: explicit equal-text String
        // instance stays unshifted while distinct generated key shifts monotonically.
        final String explicitKey = _freshString('9007199254740992');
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

final class _CyclicIterable extends IterableBase<dynamic> {
  final List<dynamic> items = <dynamic>[];

  @override
  Iterator<dynamic> get iterator => items.iterator;
}
