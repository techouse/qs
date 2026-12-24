// Scaling benchmark for decode merge paths.
//
// Usage: dart run tool/merge_scaling_benchmark.dart [--max=32000] [--only=name]
// For a stable result compile first:
//   dart compile exe tool/merge_scaling_benchmark.dart -o /tmp/qs_merge_bench
//
// Every workload is measured at sizes 250 .. 32000 after a warm-up pass and the
// median of several samples is reported together with the ratio to the size four
// times smaller. Linear workloads show ratios near 4, quadratic ones near 16.
// `--only` keeps the workloads whose name contains its value. An argument that
// is not understood, or that selects nothing to measure, ends the run with
// exit code 64.
import 'dart:io' show exit, stderr, stdout;

import 'package:qs_dart/qs_dart.dart';

typedef _Run = void Function();

final class _Workload {
  const _Workload(this.name, this.build);

  final String name;

  /// Returns the callable that decodes a payload of the requested size.
  final _Run Function(int n) build;
}

String _join(final int n, final String Function(int) part) {
  final StringBuffer sb = StringBuffer();
  for (int i = 0; i < n; i++) {
    if (i > 0) sb.write('&');
    sb.write(part(i));
  }
  return sb.toString();
}

_Run _decode(final Object input, final DecodeOptions options) =>
    () => QS.decode(input, options);

DecodeOptions _big(final int n, {final bool strict = false}) => DecodeOptions(
      listLimit: n + 10,
      parameterLimit: n + 10,
      throwOnLimitExceeded: strict,
    );

final List<_Workload> _workloads = <_Workload>[
  _Workload(
    'duplicates a=v&a=v',
    (n) => _decode(_join(n, (i) => 'a=v$i'), _big(n)),
  ),
  _Workload(
    'brackets a[]=v',
    (n) => _decode(_join(n, (i) => 'a[]=v$i'), _big(n)),
  ),
  _Workload(
    'indexed a[0]..a[n-1]',
    (n) => _decode(_join(n, (i) => 'a[$i]=v$i'), _big(n)),
  ),
  _Workload(
    'reversed a[n-1]..a[0]',
    (n) => _decode(_join(n, (i) => 'a[${n - 1 - i}]=v$i'), _big(n)),
  ),
  _Workload(
    'sparse a[2i]',
    (n) => _decode(
      _join(n, (i) => 'a[${i * 2}]=v$i'),
      DecodeOptions(listLimit: n * 2 + 10, parameterLimit: n + 10),
    ),
  ),
  _Workload(
    'nested a[i][j]',
    (n) => _decode(_join(n, (i) => 'a[$i][${i % 7}]=v$i'), _big(n)),
  ),
  _Workload(
    'sparse rows a[i][n] then a[i][0]',
    (n) => _decode(
      _join(n, (i) => 'a[$i][$n]=x&a[$i][0]=y'),
      DecodeOptions(listLimit: n + 1, parameterLimit: n * 2 + 1),
    ),
  ),
  _Workload(
    'sparse rows a[i][n] then a[i][b]',
    (n) => _decode(
      _join(n, (i) => 'a[$i][$n]=x&a[$i][b]=y'),
      DecodeOptions(listLimit: n + 1, parameterLimit: n * 2 + 1),
    ),
  ),
  _Workload(
    'sparse rows a[i][0] then a[i][n]',
    (n) => _decode(
      _join(n, (i) => 'a[$i][0]=y&a[$i][$n]=x'),
      DecodeOptions(listLimit: n + 1, parameterLimit: n * 2 + 1),
    ),
  ),
  _Workload(
    'object input sparse rows',
    (n) => _decode(
      <String, dynamic>{
        for (int i = 0; i < n; i++) ...<String, dynamic>{
          'a[$i][0]': 'y',
          'a[$i][$n]': 'x',
        },
      },
      DecodeOptions(listLimit: n + 1),
    ),
  ),
  _Workload(
    'wide gaps a[100i]',
    (n) => _decode(
      _join(n, (i) => 'a[${i * 100}]=v$i'),
      DecodeOptions(listLimit: n * 100 + 1, parameterLimit: n + 1),
    ),
  ),
  _Workload(
    'mixed scalar/container',
    (n) => _decode(
      _join(n, (i) => i.isEven ? 'a=v$i' : 'a[b$i]=v$i'),
      DecodeOptions(parameterLimit: n + 10),
    ),
  ),
  _Workload(
    'soft overflow a[]=v (default limit)',
    (n) => _decode(
      _join(n, (i) => 'a[]=v$i'),
      DecodeOptions(parameterLimit: n + 10),
    ),
  ),
  _Workload(
    'duplicates past listLimit',
    (n) => _decode(
      _join(n, (i) => 'a=v$i'),
      DecodeOptions(parameterLimit: n + 10),
    ),
  ),
  _Workload(
    'strict limits a[i]',
    (n) => _decode(_join(n, (i) => 'a[$i]=v$i'), _big(n, strict: true)),
  ),
  _Workload(
    'object input a[i]',
    (n) => _decode(
      <String, dynamic>{for (int i = 0; i < n; i++) 'a[$i]': 'v$i'},
      _big(n),
    ),
  ),
  _Workload(
    'comma groups a=x,y&a=x,y',
    (n) => _decode(
      _join(n, (i) => 'a=x$i,y$i'),
      DecodeOptions(comma: true, listLimit: n * 2 + 10, parameterLimit: n + 10),
    ),
  ),
];

double _median(final List<double> xs) {
  final List<double> s = List<double>.of(xs)..sort();
  return s[s.length ~/ 2];
}

double _measure(final _Run run, final int n) {
  final Stopwatch sw = Stopwatch()..start();
  run();
  final double first = sw.elapsedMicroseconds / 1000;
  // A run this slow is measured once: repeating it only burns time.
  if (first > 2500) return first;
  // Warm up until the JIT has seen the path a few times.
  final int warm = n <= 1000 ? 8 : (n <= 4000 ? 3 : 1);
  for (int i = 0; i < warm; i++) {
    run();
  }
  final int samples = n <= 4000 ? 9 : (first > 500 ? 3 : 5);
  final List<double> ms = <double>[];
  for (int i = 0; i < samples; i++) {
    sw.reset();
    sw.start();
    run();
    sw.stop();
    ms.add(sw.elapsedMicroseconds / 1000);
  }
  return _median(ms);
}

/// The sizes that are measured, and those of them that get a row.
const List<int> _sizes = <int>[
  250,
  500,
  1000,
  2000,
  4000,
  8000,
  16000,
  32000,
];
const Set<int> _shown = <int>{250, 1000, 4000, 16000, 32000};

Never _usage(final String problem) {
  stderr.writeln(problem);
  stderr.writeln('Usage: merge_scaling_benchmark [--max=32000] [--only=name]');
  exit(64);
}

void main(final List<String> args) {
  int max = _sizes.last;
  String? only;
  for (final String a in args) {
    if (a.startsWith('--max=')) {
      max = int.tryParse(a.substring(6)) ??
          _usage('--max needs a whole number: $a');
    } else if (a.startsWith('--only=')) {
      only = a.substring(7);
    } else {
      _usage('unknown argument: $a');
    }
  }
  if (max < _sizes.first) _usage('--max must be at least ${_sizes.first}');
  final List<_Workload> chosen = <_Workload>[
    for (final _Workload w in _workloads)
      if (only == null || w.name.contains(only)) w,
  ];
  if (chosen.isEmpty) {
    _usage('no workload name contains "$only". The names are:\n  '
        '${_workloads.map((w) => w.name).join('\n  ')}');
  }
  final List<int> all = _sizes.where((n) => n <= max).toList();
  stdout.writeln('workload\tn\tms\tratio_vs_n/4');
  for (final _Workload w in chosen) {
    final Map<int, double> results = <int, double>{};
    for (final int n in all) {
      final double ms = _measure(w.build(n), n);
      results[n] = ms;
      final double? prev = results[n ~/ 4];
      final String ratio =
          prev == null || prev <= 0.0 ? '-' : (ms / prev).toStringAsFixed(1);
      // A workload that stops here still shows the size it stopped at.
      final bool stop = ms > 20000;
      if (_shown.contains(n) || stop) {
        stdout.writeln('${w.name}\t$n\t${ms.toStringAsFixed(2)}\t$ratio');
      }
      if (stop) break;
    }
  }
}
