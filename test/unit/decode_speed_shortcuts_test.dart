import 'package:qs_dart/qs_dart.dart';
import 'package:qs_dart/src/utils.dart';
import 'package:test/test.dart';

/// The boundaries of the steps the decoder skips for ordinary input.
void main() {
  group('arrival order of `a` and `a[]` when a decoder returns lazy values',
      () {
    int reads = 0;
    setUp(() => reads = 0);

    final DecodeOptions lazy = DecodeOptions(
      decoder: (value, {charset, kind}) => value == 'L'
          ? <String>['1', '2'].map((final String item) {
              reads++;
              return item;
            })
          : value,
    );

    // The log keeps the value as it was read, so that folding the two spellings
    // does not read it again. Each query replaces it at another point.
    for (final (String name, String query, List<Object?> expected) in [
      (
        'a stored value combined with a later one',
        'a=L&a=x&a[]=y',
        <Object?>['1', '2', 'x', 'y'],
      ),
      (
        'a stored value combined with a bare key',
        'a=L&a&a[]=y',
        <Object?>['1', '2', '', 'y'],
      ),
      (
        'a later value combined with a stored one',
        'a=x&a=L&a[]=y',
        <Object?>['x', '1', '2', 'y'],
      ),
    ]) {
      test('reads $name once', () {
        expect(QS.decode(query, lazy), {'a': expected});
        expect(reads, 2);
      });
    }
  });

  group('an overflow map that duplicates are combined into', () {
    test('is a copy when a custom decoder returned it', () {
      final Object held = QS.decode(
        'a=0&a=1&a=2',
        const DecodeOptions(listLimit: 1),
      )['a'] as Object;
      expect(held, {'0': '0', '1': '1', '2': '2'});

      expect(
        QS.decode(
          'b=S&b=x',
          DecodeOptions(
            listLimit: 1,
            decoder: (value, {charset, kind}) => value == 'S' ? held : value,
          ),
        ),
        {
          'b': {'0': '0', '1': '1', '2': '2', '3': 'x'},
        },
      );
      expect(held, {'0': '0', '1': '1', '2': '2'});
    });

    // A list that outgrows `listLimit` becomes a new map. Were decode not to
    // know it as its own, a later key would copy all of it first.
    test('is not copied again by a later key of the same name', () {
      const int n = 1000;
      final String query = List<String>.generate(n, (i) => 'a=$i').join('&');
      const DecodeOptions options =
          DecodeOptions(listLimit: 5, parameterLimit: n + 1);

      Utils.debugDecodeWork = 0;
      final Map<String, dynamic> result = QS.decode('$query&a[x]=y', options);

      expect(result['a'], hasLength(n + 1));
      expect(Utils.debugDecodeWork, lessThan(n * 3 ~/ 2));
    }, testOn: 'vm');
  });

  test("a custom decoder's value is still compared with the falsy values", () {
    final _Compared value = _Compared();
    QS.decode('a=c', DecodeOptions(decoder: (v, {charset, kind}) {
      return v == 'c' ? value : v;
    }));

    expect(value.comparedWith, <Object>[false, '', 0, BigInt.zero]);
  });
}

/// Records what it is compared with.
// ignore: must_be_immutable
final class _Compared {
  final List<Object> comparedWith = <Object>[];

  @override
  // ignore: hash_and_equals
  bool operator ==(Object other) {
    comparedWith.add(other);
    return false;
  }
}
