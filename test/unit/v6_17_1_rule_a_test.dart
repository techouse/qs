import 'package:qs_dart/qs_dart.dart';
import 'package:qs_dart/src/models/undefined.dart';
import 'package:qs_dart/src/utils.dart';
import 'package:test/test.dart';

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
}
