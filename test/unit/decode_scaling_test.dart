@TestOn('vm')
library;

import 'package:qs_dart/qs_dart.dart';
import 'package:test/test.dart';

/// Structural guard against quadratic merge behaviour.
///
/// It compares the cost of a small and a large payload of the same shape
/// instead of asserting absolute times: with 8x as many parts a linear decode
/// costs about 8x as much and a quadratic one about 64x. The limit sits far
/// from both, so only a change in complexity trips it. The 8x ratio also keeps
/// the payloads large enough for the difference to show on a slow machine.
void main() {
  const int small = 2000;
  const int large = 16000;
  const double maxRatio = 36;

  String join(final int n, final String Function(int) part) =>
      List<String>.generate(n, part).join('&');

  final Map<String, (String Function(int), DecodeOptions Function(int))>
      shapes = <String, (String Function(int), DecodeOptions Function(int))>{
    'repeated keys': (
      (n) => join(n, (i) => 'a=v$i'),
      (n) => DecodeOptions(listLimit: n + 10, parameterLimit: n + 10),
    ),
    'a[] pushes': (
      (n) => join(n, (i) => 'a[]=v$i'),
      (n) => DecodeOptions(listLimit: n + 10, parameterLimit: n + 10),
    ),
    'sequential indices': (
      (n) => join(n, (i) => 'a[$i]=v$i'),
      (n) => DecodeOptions(listLimit: n + 10, parameterLimit: n + 10),
    ),
    'reversed indices': (
      (n) => join(n, (i) => 'a[${n - 1 - i}]=v$i'),
      (n) => DecodeOptions(listLimit: n + 10, parameterLimit: n + 10),
    ),
    'sparse indices': (
      (n) => join(n, (i) => 'a[${i * 2}]=v$i'),
      (n) => DecodeOptions(listLimit: n * 2 + 10, parameterLimit: n + 10),
    ),
    'nested indices': (
      (n) => join(n, (i) => 'a[$i][${i % 7}]=v$i'),
      (n) => DecodeOptions(listLimit: n + 10, parameterLimit: n + 10),
    ),
    'scalar/container mix': (
      (n) => join(n, (i) => i.isEven ? 'a=v$i' : 'a[b$i]=v$i'),
      (n) => DecodeOptions(parameterLimit: n + 10),
    ),
    'overflow past listLimit': (
      (n) => join(n, (i) => 'a[$i]=v$i'),
      (n) => DecodeOptions(parameterLimit: n + 10),
    ),
  };

  double bestMicros(final String query, final DecodeOptions options) {
    QS.decode(query, options); // warm up
    int best = 1 << 62;
    final Stopwatch sw = Stopwatch();
    for (int i = 0; i < 5; i++) {
      sw
        ..reset()
        ..start();
      QS.decode(query, options);
      sw.stop();
      if (sw.elapsedMicroseconds < best) best = sw.elapsedMicroseconds;
    }
    return best.toDouble();
  }

  group('decode cost grows linearly with the number of parts', () {
    shapes.forEach((final String name, final shape) {
      test(name, () {
        final (String Function(int) build, DecodeOptions Function(int) opts) =
            shape;
        double ratio = double.infinity;
        late double t1;
        late double t2;
        // A noisy machine can distort one measurement; a quadratic merge
        // fails every attempt.
        for (int attempt = 0; attempt < 3 && ratio >= maxRatio; attempt++) {
          t1 = bestMicros(build(small), opts(small));
          t2 = bestMicros(build(large), opts(large));
          ratio = t2 / (t1 < 1 ? 1 : t1);
        }
        expect(
          ratio,
          lessThan(maxRatio),
          reason: '$name: ${t1.round()}us for $small parts, '
              '${t2.round()}us for $large (x${ratio.toStringAsFixed(1)})',
        );
      });
    });
  });
}
