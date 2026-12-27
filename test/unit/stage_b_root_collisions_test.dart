import 'package:qs_dart/qs_dart.dart';
import 'package:qs_dart/src/models/sparse_list.dart';
import 'package:qs_dart/src/utils.dart';
import 'package:test/test.dart';

void main() {
  group('Stage B1a: leading-bracket root collisions (9048 + 0ca5fa89)', () {
    test('core 9048 leading empty-bracket numeric index collisions', () {
      expect(
        QS.decode('[][1]=x&1=y'),
        equals(<String, dynamic>{
          '1': <dynamic>['y', 'x'],
        }),
      );
      expect(
        QS.decode('1=y&[][1]=x'),
        equals(<String, dynamic>{
          '1': <dynamic>['y', 'x'],
        }),
      );
      expect(
        QS.decode('[][1]=x&[][1][]=z&1=y'),
        equals(<String, dynamic>{
          '1': <dynamic>['y', 'x', 'z'],
        }),
      );
      expect(
        QS.decode('[]=a&[][1]=b&[][2]=c&1=y&2=z'),
        equals(<String, dynamic>{
          '0': 'a',
          '1': <dynamic>['y', 'b'],
          '2': <dynamic>['z', 'c'],
        }),
      );
      expect(
        QS.decode('[][25]=x&25=y&0=z'),
        equals(<String, dynamic>{
          '0': 'z',
          '25': <dynamic>['y', 'x'],
        }),
      );
      expect(
        QS.decode('[][25]=x&25=y&0=z', const DecodeOptions(listLimit: 20)),
        equals(<String, dynamic>{
          '0': 'z',
          '25': <dynamic>['y', 'x'],
        }),
      );
      expect(
        QS.decode('[][][1]=x&1=y&0=z'),
        equals(<String, dynamic>{
          '0': 'z',
          '1': <dynamic>['y', 'x'],
        }),
      );
      expect(
        QS.decode('%5B%5D[1]=x&1=y'),
        equals(<String, dynamic>{
          '1': <dynamic>['y', 'x'],
        }),
      );
      expect(
        QS.decode('[].1=x&1=y', const DecodeOptions(allowDots: true)),
        equals(<String, dynamic>{
          '1': <dynamic>['y', 'x'],
        }),
      );
      expect(
        QS.decode('[][].1=x&1=y', const DecodeOptions(allowDots: true)),
        equals(<String, dynamic>{
          '1': <dynamic>['y', 'x'],
        }),
      );
    });

    test('repeated all-empty bracket chains preserve values and order', () {
      expect(
        QS.decode('[][]=x&[][]=b&1=y'),
        equals(<String, dynamic>{
          '0': 'x',
          '1': <dynamic>['y', 'b'],
        }),
      );
      expect(
        QS.decode('[][][]=x&[][][]=b&1=y'),
        equals(<String, dynamic>{
          '0': 'x',
          '1': <dynamic>['y', 'b'],
        }),
      );
      expect(
        QS.decode('%5B%5D%5B%5D=x&%5B%5D%5B%5D=b&1=y'),
        equals(<String, dynamic>{
          '0': 'x',
          '1': <dynamic>['y', 'b'],
        }),
      );
      expect(
        QS.decode(
          '[][]=&[][]=b&1=y',
          const DecodeOptions(allowEmptyLists: true),
        ),
        equals(<String, dynamic>{
          '0': '',
          '1': <dynamic>['y', 'b'],
        }),
      );
      expect(
        QS.decode(
          '[][]&[][]=b&1=y',
          const DecodeOptions(strictNullHandling: true),
        ),
        equals(<String, dynamic>{
          '0': null,
          '1': <dynamic>['y', 'b'],
        }),
      );
    });

    test('0ca5fa89 arrival-order interactions with root collisions', () {
      expect(
        QS.decode('[][1]=x&1=y&1[]=z'),
        equals(<String, dynamic>{
          '1': <dynamic>['y', 'z', 'x'],
        }),
      );
      expect(
        QS.decode('[]=a&[]=b&1=c&1[]=d'),
        equals(<String, dynamic>{
          '0': 'a',
          '1': <dynamic>['c', 'd', 'b'],
        }),
      );
      expect(
        QS.decode('[][]=x&[][]=b&1=y&1[]=z'),
        equals(<String, dynamic>{
          '0': 'x',
          '1': <dynamic>['y', 'z', 'b'],
        }),
      );
      expect(
        QS.decode(
          '[]=a&[]=b&[]=c&2=y&2[]=z',
          const DecodeOptions(listLimit: 1),
        ),
        equals(<String, dynamic>{
          '0': 'a',
          '1': 'b',
          '2': <String, dynamic>{'0': 'y', '1': 'z', '2': 'c'},
        }),
      );
      expect(
        QS.decode('[][1][a]=1&1=y&1[]=z'),
        equals(<String, dynamic>{
          '1': <String, dynamic>{'0': 'y', '1': 'z', 'a': '1'},
        }),
      );
    });

    test('root-key ordering on colliding and non-colliding numeric keys', () {
      final Map<String, dynamic> rev = QS.decode('[][2]=a&[][1]=b&2=y&1=x');
      expect(rev.keys.toList(), equals(<String>['1', '2']));
      expect(
        rev,
        equals(<String, dynamic>{
          '1': <dynamic>['x', 'b'],
          '2': <dynamic>['y', 'a'],
        }),
      );

      final Map<String, dynamic> revAfterZ =
          QS.decode('z=1&[][2]=a&[][1]=b&2=y&1=x');
      expect(revAfterZ.keys.toList(), equals(<String>['1', '2', 'z']));
      expect(
        revAfterZ,
        equals(<String, dynamic>{
          '1': <dynamic>['x', 'b'],
          '2': <dynamic>['y', 'a'],
          'z': '1',
        }),
      );

      // 9050 / GrFPT: with parseLists: false, `[]` does not expand to slot 1.
      final Map<String, dynamic> noLists = QS.decode(
        'z=z&[]=a&[]=b&1=x',
        const DecodeOptions(parseLists: false),
      );
      expect(noLists.keys.toList(), equals(<String>['z', '0', '1']));
      expect(
        noLists,
        equals(<String, dynamic>{
          'z': 'z',
          '0': <dynamic>['a', 'b'],
          '1': 'x',
        }),
      );

      // Single `[]=` under allowEmptyLists produces [] (no slot 0 collision).
      final Map<String, dynamic> emptySingle = QS.decode(
        'z=z&[]=&0=y',
        const DecodeOptions(allowEmptyLists: true),
      );
      expect(emptySingle.keys.toList(), equals(<String>['z', '0']));
      expect(emptySingle, equals(<String, dynamic>{'z': 'z', '0': 'y'}));

      // Unrelated numeric keys preserve insertion order.
      final Map<String, dynamic> unrelated = QS.decode('z=1&2=a&1=b&a[b]=c');
      expect(unrelated.keys.toList(), equals(<String>['z', '2', '1', 'a']));
      expect(
        unrelated,
        equals(<String, dynamic>{
          'z': '1',
          '2': 'a',
          '1': 'b',
          'a': <String, dynamic>{'b': 'c'},
        }),
      );
    });

    test(
        'custom decoder GrFPV, overflow maps, sparse lists and one-shot iterables',
        () {
      // GrFPV: ordinary non-overflow map returned by decoder for `[]` stays
      // wrapped at slot 0 and must NOT mark key `1` as colliding.
      final Map<String, dynamic> ordinaryMap = QS.decode(
        'z=z&[]=B&1=x',
        DecodeOptions(
          decoder: (final String? value, {final charset, final kind}) {
            if (kind == DecodeKind.value && value == 'B') {
              return <String, dynamic>{'1': 'b'};
            }
            return value;
          },
        ),
      );
      expect(ordinaryMap.keys.toList(), equals(<String>['z', '0', '1']));
      expect(
        ordinaryMap,
        equals(<String, dynamic>{
          'z': 'z',
          '0': <String, dynamic>{'1': 'b'},
          '1': 'x',
        }),
      );

      // Genuine overflow map returned for `[][]=O` DOES expand its numeric keys.
      final Map<String, dynamic> genuineOverflow = Utils.markOverflow(
        <String, dynamic>{'0': 'a', '1': 'b'},
        1,
      );
      final Map<String, dynamic> overflowResult = QS.decode(
        'z=z&[][]=O&1=x',
        DecodeOptions(
          decoder: (final String? value, {final charset, final kind}) {
            if (kind == DecodeKind.value && value == 'O') {
              return genuineOverflow;
            }
            return value;
          },
        ),
      );
      expect(overflowResult.keys.toList(), equals(<String>['1', 'z', '0']));
      expect(
        overflowResult,
        equals(<String, dynamic>{
          '1': <dynamic>['x', 'b'],
          'z': 'z',
          '0': 'a',
        }),
      );

      // List / SparseList returned on `[][]` is wrapped as one element of the
      // `[]` list (matching Node `isArray(val) ? [val] : val`), so a single
      // token occupies only slot `'0'` and does NOT collide with `'1'`/`'2'`.
      final SparseList sparse = SparseList()
        ..put(0, 'a')
        ..put(2, 'c');
      final Map<String, dynamic> sparseResult = QS.decode(
        'z=z&[][]=S&1=p&2=q',
        DecodeOptions(
          decoder: (final String? value, {final charset, final kind}) {
            if (kind == DecodeKind.value && value == 'S') {
              return sparse;
            }
            return value;
          },
        ),
      );
      expect(sparseResult.keys.toList(), equals(<String>['z', '0', '1', '2']));
      expect(
        sparseResult,
        equals(<String, dynamic>{
          'z': 'z',
          '0': <dynamic>['a', 'c'],
          '1': 'p',
          '2': 'q',
        }),
      );

      // Repeated `[][]` with a list-valued custom decoder accumulates 2 slots
      // (`[[a, b], 'c']`), so slot `'1'` DOES collide with flat `1=y`.
      final Map<String, dynamic> listRepeatedResult = QS.decode(
        'z=z&[][]=L&[][]=c&1=y',
        DecodeOptions(
          decoder: (final String? value, {final charset, final kind}) {
            if (kind == DecodeKind.value && value == 'L') {
              return <dynamic>['a', 'b'];
            }
            return value;
          },
        ),
      );
      expect(
        listRepeatedResult.keys.toList(),
        equals(<String>['1', 'z', '0']),
      );
      expect(
        listRepeatedResult,
        equals(<String, dynamic>{
          '1': <dynamic>['y', 'c'],
          'z': 'z',
          '0': <dynamic>['a', 'b'],
        }),
      );

      // Single-use lazy Iterable on `[]` must NOT be consumed during pre-scan.
      int iterations = 0;
      Iterable<dynamic> oneShot() sync* {
        iterations++;
        if (iterations > 1) {
          throw StateError('one-shot iterable consumed more than once');
        }
        yield 'only';
      }

      final Iterable<dynamic> seq = oneShot();
      final Map<String, dynamic> lazyResult = QS.decode(
        '[]=S&0=x',
        DecodeOptions(
          decoder: (final String? value, {final charset, final kind}) {
            if (kind == DecodeKind.value && value == 'S') {
              return seq;
            }
            return value;
          },
        ),
      );
      expect(iterations, equals(1));
      expect(
        lazyResult,
        equals(<String, dynamic>{
          '0': <dynamic>['x', 'only'],
        }),
      );
    });

    test('JS array-index vs MAX_SAFE_ARRAY_INDEX boundaries', () {
      expect(
        QS.decode('[][4294967294]=x&4294967294=y'),
        equals(<String, dynamic>{
          '4294967294': <dynamic>['y', 'x'],
        }),
      );
      expect(
        QS.decode('[][4294967295]=x&4294967295=y'),
        equals(<String, dynamic>{
          '4294967295': <dynamic>['x', 'y'],
        }),
      );
      expect(
        QS.decode('[][9007199254740991]=x&9007199254740991=y'),
        equals(<String, dynamic>{
          '9007199254740991': <dynamic>['x', 'y'],
        }),
      );
      expect(
        QS.decode('[][9007199254740992]=x'),
        equals(<String, dynamic>{
          '0': <String, dynamic>{'9007199254740992': 'x'},
        }),
      );
    });

    test('container shapes, strict limits, and error precedence', () {
      expect(
        QS.decode('[][1]=x&1=y', const DecodeOptions(listLimit: 0)),
        equals(<String, dynamic>{
          '1': <String, dynamic>{'0': 'y', '1': 'x'},
        }),
      );
      expect(
        () => QS.decode(
          '[][1]=x&1=y',
          const DecodeOptions(listLimit: 0, throwOnLimitExceeded: true),
        ),
        throwsA(
          isA<RangeError>().having(
            (final RangeError e) => e.message,
            'message',
            contains('Only 0 elements allowed'),
          ),
        ),
      );
      expect(
        QS.decode(
          '[][]=a&[][]=b&[][]=c&1=y&2=z',
          const DecodeOptions(listLimit: 1),
        ),
        equals(<String, dynamic>{
          '0': 'a',
          '1': <String, dynamic>{'0': 'y', '1': 'b'},
          '2': <String, dynamic>{'0': 'z', '1': 'c'},
        }),
      );
      expect(
        () => QS.decode(
          '[][]=a&[][]=b&[][]=c&1=y',
          const DecodeOptions(listLimit: 1, throwOnLimitExceeded: true),
        ),
        throwsA(
          isA<RangeError>().having(
            (final RangeError e) => e.message,
            'message',
            contains('Only 1 element allowed'),
          ),
        ),
      );
      expect(
        QS.decode('[][1]=x&1=y', const DecodeOptions(parseLists: false)),
        equals(<String, dynamic>{
          '0': <String, dynamic>{'1': 'x'},
          '1': 'y',
        }),
      );
      expect(
        QS.decode('[][1]=x&1=y', const DecodeOptions(depth: 0)),
        equals(<String, dynamic>{'1': 'y', '][1': 'x'}),
      );
      expect(
        QS.decode('[][]=x&[][]=b&1=y', const DecodeOptions(depth: 1)),
        equals(<String, dynamic>{
          '0': <String, dynamic>{
            '[]': <dynamic>['x', 'b'],
          },
          '1': 'y',
        }),
      );
      expect(
        () => QS.decode(
          '[][1][2]=x&1=y',
          const DecodeOptions(depth: 1, strictDepth: true),
        ),
        throwsA(
          isA<RangeError>().having(
            (final RangeError e) => e.message,
            'message',
            contains('Input depth exceeded 1 and strictDepth is true'),
          ),
        ),
      );
      // Pre-scan must NOT throw strictDepth before earlier key listLimit error.
      expect(
        () => QS.decode(
          'a[5]=1&[][1][2]=x',
          const DecodeOptions(
            listLimit: 1,
            throwOnLimitExceeded: true,
            depth: 1,
            strictDepth: true,
          ),
        ),
        throwsA(
          isA<RangeError>().having(
            (final RangeError e) => e.message,
            'message',
            contains('List limit exceeded'),
          ),
        ),
      );
      expect(
        QS.decode('[][1][a]=1&[][1]=x', const DecodeOptions(strictMerge: true)),
        equals(<String, dynamic>{
          '1': <dynamic>[
            <String, dynamic>{'a': '1'},
            'x',
          ],
        }),
      );
      expect(
        QS.decode(
          '[][1][a]=1&[][1]=x',
          const DecodeOptions(strictMerge: false),
        ),
        equals(<String, dynamic>{
          '1': <String, dynamic>{'a': '1', 'x': true},
        }),
      );
      expect(
        QS.decode('[][1]=&1=y', const DecodeOptions(allowEmptyLists: true)),
        equals(<String, dynamic>{
          '1': <dynamic>['y', ''],
        }),
      );
      expect(
        QS.decode('[][1]&1=y', const DecodeOptions(strictNullHandling: true)),
        equals(<String, dynamic>{
          '1': <dynamic>['y', null],
        }),
      );
    });

    test('many distinct all-empty chains and flat numeric keys stay linear',
        () {
      const int n = 200;
      final List<String> parts = <String>[
        for (int i = 1; i <= n; i++) '${'[]' * i}=v$i',
        for (int i = 1; i <= n; i++) '${'[]' * i}=w$i',
        for (int i = 0; i < n; i++) '$i=f$i',
      ];
      final Map<String, dynamic> decoded = QS.decode(
        parts.join('&'),
        const DecodeOptions(
          depth: n + 5,
          parameterLimit: n * 4,
          listLimit: n * 4,
        ),
      );
      expect(decoded['0'], isA<List<dynamic>>());
      expect((decoded['0'] as List<dynamic>).first, equals('f0'));
      expect((decoded['0'] as List<dynamic>).length, equals(n + 1));
      expect((decoded['1'] as List<dynamic>).first, equals('f1'));
      expect((decoded['1'] as List<dynamic>).length, equals(n + 1));
      expect(decoded['2'], equals('f2'));
      expect(decoded['${n - 1}'], equals('f${n - 1}'));
    });
  });
}
