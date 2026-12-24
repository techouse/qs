import 'package:qs_dart/qs_dart.dart';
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
}
