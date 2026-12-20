@TestOn('vm')
library;

import 'package:qs_dart/qs_dart.dart';
import 'package:qs_dart/src/utils.dart';
import 'package:test/test.dart';

/// Structural guard against quadratic decoding.
///
/// Instead of timing, it reads how many elements merging and compaction
/// visited or copied (`Utils.debugDecodeWork`, counted when assertions are on)
/// for a small and an eight times larger payload of the same shape. A linear
/// decode does about 8 times the work and a quadratic one about 64 times, so
/// the result is the same on every machine and every run.
void main() {
  const int small = 500;
  const int large = 4000;
  const int maxRatio = 12;

  String join(final int n, final String Function(int) part) =>
      List<String>.generate(n, part).join('&');

  DecodeOptions roomy(final int n) =>
      DecodeOptions(listLimit: n * 100 + 10, parameterLimit: n * 2 + 10);
  DecodeOptions defaultLimit(final int n) =>
      DecodeOptions(parameterLimit: n * 2 + 10);

  final Map<String, (Object Function(int), DecodeOptions Function(int))>
      shapes = <String, (Object Function(int), DecodeOptions Function(int))>{
    'repeated keys': ((n) => join(n, (i) => 'a=v$i'), roomy),
    'repeated keys past listLimit': (
      (n) => join(n, (i) => 'a=v$i'),
      defaultLimit,
    ),
    'a[] pushes': ((n) => join(n, (i) => 'a[]=v$i'), roomy),
    'sequential indices': ((n) => join(n, (i) => 'a[$i]=v$i'), roomy),
    'reversed indices': ((n) => join(n, (i) => 'a[${n - 1 - i}]=v$i'), roomy),
    'sparse indices': ((n) => join(n, (i) => 'a[${i * 2}]=v$i'), roomy),
    'wide gaps': ((n) => join(n, (i) => 'a[${i * 100}]=v$i'), roomy),
    'nested indices': ((n) => join(n, (i) => 'a[$i][${i % 7}]=v$i'), roomy),
    'sparse rows, far then near index': (
      (n) => join(n, (i) => 'a[$i][$n]=x&a[$i][0]=y'),
      roomy,
    ),
    'sparse rows, near then far index': (
      (n) => join(n, (i) => 'a[$i][0]=y&a[$i][$n]=x'),
      roomy,
    ),
    'sparse rows, index then name': (
      (n) => join(n, (i) => 'a[$i][$n]=x&a[$i][b]=y'),
      roomy,
    ),
    'object input, sparse rows': (
      (n) => <String, dynamic>{
            for (int i = 0; i < n; i++) ...<String, dynamic>{
              'a[$i][0]': 'y',
              'a[$i][$n]': 'x',
            },
          },
      roomy,
    ),
    'object input, sparse rows with unrelated list': (
      (n) => <String, dynamic>{
            'unrelated': <String>['stable'],
            for (int i = 0; i < n; i++) ...<String, dynamic>{
              'a[$i][0]': 'y',
              'a[$i][$n]': 'x',
            },
          },
      roomy,
    ),
    'object input, scalar rows with far index and unrelated list': (
      (n) => <String, dynamic>{
            'unrelated': <String>['stable'],
            for (int i = 0; i < n; i++) ...<String, dynamic>{
              'a[k$i]': 'y',
              'a[k$i][$n]': 'x',
            },
          },
      roomy,
    ),
    'strided gaps': ((n) => join(n, (i) => 'a[${i * 8}]=v$i'), roomy),
    'scalar/container mix': (
      (n) => join(n, (i) => i.isEven ? 'a=v$i' : 'a[b$i]=v$i'),
      defaultLimit,
    ),
    'indices past listLimit': (
      (n) => join(n, (i) => 'a[$i]=v$i'),
      defaultLimit,
    ),
    'many folded plain and bracket pairs': (
      (n) => <String>[
            for (int i = 0; i < n; i++) 'k$i=0',
            for (int i = 0; i < n; i++) 'k$i[]=1',
            for (int i = 0; i < n; i++) 'k$i=2',
          ].join('&'),
      (n) => DecodeOptions(listLimit: n * 4 + 10, parameterLimit: n * 4 + 10),
    ),
    'one hot folded plain and bracket pair': (
      (n) => join(n, (i) => i.isEven ? 'a=v$i' : 'a[]=v$i'),
      roomy,
    ),
    'leading empty-bracket numeric collisions': (
      (n) => <String>[
            for (int i = 0; i < n; i++) '[][$i]=x$i',
            for (int i = 0; i < n; i++) '$i=y$i',
          ].join('&'),
      (n) => DecodeOptions(listLimit: n * 4 + 10, parameterLimit: n * 4 + 10),
    ),
  };

  int work(final Object input, final DecodeOptions options) {
    Utils.debugDecodeWork = 0;
    QS.decode(input, options);
    return Utils.debugDecodeWork;
  }

  group('decode work grows linearly with the number of parts', () {
    shapes.forEach((final String name, final shape) {
      test(name, () {
        final (Object Function(int) build, DecodeOptions Function(int) opts) =
            shape;
        final int before = work(build(small), opts(small));
        final int after = work(build(large), opts(large));
        expect(before, greaterThan(0));
        expect(
          after,
          lessThan(before * maxRatio),
          reason: '$name: $before elements for $small parts, '
              '$after for $large',
        );
      });
    });
  });
}
