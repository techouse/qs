import 'package:qs_dart/qs_dart.dart';
import 'package:qs_dart/src/models/undefined.dart';
import 'package:qs_dart/src/utils.dart';
import 'package:test/test.dart';

void main() {
  group('Stage B1b: nested Set positional merge preservation (9061)', () {
    test('direct Utils.merge preserves positional index alignment across holes',
        () {
      final Set<dynamic> target = <dynamic>{
        <dynamic>[
          <String, dynamic>{'left': 0},
          <String, dynamic>{'left': 1},
        ],
      };
      final List<dynamic> source = <dynamic>[
        <dynamic>[
          const Undefined(),
          <String, dynamic>{'right': 1},
        ],
      ];

      final dynamic merged = Utils.merge(target, source);
      expect(merged, isA<Set<dynamic>>());
      expect(
        (merged as Set<dynamic>).toList(),
        equals(<dynamic>[
          <dynamic>[
            <String, dynamic>{'left': 0},
            <String, dynamic>{'left': 1, 'right': 1},
          ],
        ]),
      );
    });

    test('multiple leading holes align to the exact target position', () {
      final Set<dynamic> target = <dynamic>{
        <dynamic>[
          <String, dynamic>{'a': 0},
          <String, dynamic>{'a': 1},
          <String, dynamic>{'a': 2},
        ],
      };
      final List<dynamic> source = <dynamic>[
        <dynamic>[
          const Undefined(),
          const Undefined(),
          <String, dynamic>{'b': 2},
        ],
      ];

      final dynamic merged = Utils.merge(target, source);
      expect(
        (merged as Set<dynamic>).toList(),
        equals(<dynamic>[
          <dynamic>[
            <String, dynamic>{'a': 0},
            <String, dynamic>{'a': 1},
            <String, dynamic>{'a': 2, 'b': 2},
          ],
        ]),
      );
    });

    test(
        'remaining Undefined holes in Set elements are still compacted at finalization',
        () {
      final Set<dynamic> target = <dynamic>{
        <dynamic>[
          const Undefined(),
          <String, dynamic>{'a': 1},
        ],
      };
      final List<dynamic> source = <dynamic>[
        <dynamic>[
          const Undefined(),
          <String, dynamic>{'b': 1},
        ],
      ];

      final dynamic merged = Utils.merge(target, source);
      expect(
        (merged as Set<dynamic>).toList(),
        equals(<dynamic>[
          <dynamic>[
            <String, dynamic>{'a': 1, 'b': 1},
          ],
        ]),
      );
    });

    test('QS.decode control with custom decoder returning Set of nested lists',
        () {
      final Map<String, dynamic> decoded = QS.decode(
        'a=S&a[0][1][right]=1',
        DecodeOptions(
          decoder: (final String? value, {final charset, final kind}) {
            if (kind == DecodeKind.value && value == 'S') {
              return <dynamic>{
                <dynamic>[
                  <String, dynamic>{'left': 0},
                  <String, dynamic>{'left': 1},
                ],
              };
            }
            return value;
          },
        ),
      );
      expect(decoded['a'], isA<Set<dynamic>>());
      expect(
        (decoded['a'] as Set<dynamic>).toList(),
        equals(<dynamic>[
          <dynamic>[
            <String, dynamic>{'left': 0},
            <String, dynamic>{'left': 1, 'right': '1'},
          ],
        ]),
      );
    });
  });
}
