import 'package:qs_dart/qs_dart.dart';
import 'package:qs_dart/src/models/merge_budget.dart';
import 'package:test/test.dart';

void main() {
  final int floor = MergeBudget.floor, factor = MergeBudget.factor;
  tearDown(() {
    MergeBudget.floor = floor;
    MergeBudget.factor = factor;
  });

  test('the limit is 100,000 or ten times the input', () {
    expect((MergeBudget.floor, MergeBudget.factor), (100000, 10));

    MergeBudget budget(final int size) =>
        MergeBudget(<Object>{}, splitCommas: false)
          ..addKey('k' * size, size)
          ..shared = true;

    final MergeBudget large = budget(20000)..spend(200000);
    expect(() => large.spend(1), throwsRangeError);
    final MergeBudget small = budget(1)..spend(100000);
    expect(
      () => small.spend(1),
      throwsA(isA<RangeError>().having(
          (final e) => e.message, 'message', contains('more than 100000 '))),
    );
  });

  test('a map repeated inside comma groups counts as met twice', () {
    MergeBudget.floor = MergeBudget.factor = 0;
    final Map<String, dynamic> map = {'k': 'v'};
    expect(
      () => QS.decode(
        'z=S,S&a[b]=1&a[c]=2',
        DecodeOptions(
          comma: true,
          decoder: (final String? v, {final charset, final kind}) =>
              v == 'S' ? map : v,
        ),
      ),
      throwsRangeError,
    );
  });

  test('merging two lists past listLimit counts each entry once', () {
    final List<String> shared = ['s'];
    final DecodeOptions options = DecodeOptions(
      decoder: (final String? v, {final charset, final kind}) => switch (v) {
        'S' => shared,
        'L' => List<String>.filled(30, 'v'),
        _ => v,
      },
    );
    int count = 0;
    MergeBudget.factor = 0;
    for (MergeBudget.floor = 0;; MergeBudget.floor++) {
      try {
        QS.decode('x=S&y=S&a=L&[a]=L', options);
        count = MergeBudget.floor;
        break;
      } on RangeError catch (_) {}
    }
    expect(count, 62);
  });

  test('a list that is written itself, not as a copy, and holds itself', () {
    final List<dynamic> list = ['x', DateTime.utc(2026)];
    expect(
      QS.encode(
        {
          'a': [list],
        },
        EncodeOptions(
          listFormat: ListFormat.comma,
          encode: false,
          serializeDate: (_) {
            list[1] = 'T';
            list[0] = list;
            return 'T';
          },
        ),
      ),
      'a=,T',
    );
  });

  test('U+0080 is a literal non-ASCII character', () {
    expect(QS.decode('a=\u0080%20x'), {'a': '\u0080 x'});
  });
}
