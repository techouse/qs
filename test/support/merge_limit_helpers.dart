import 'dart:collection';
import 'dart:convert' show latin1, utf8;

import 'package:qs_dart/qs_dart.dart';
import 'package:test/test.dart';

final Matcher throwsMergeLimit = throwsA(
  isA<RangeError>().having(
    (final RangeError error) => error.message,
    'message',
    startsWith('Merge limit exceeded.'),
  ),
);

/// Decodes every `S` to the same [container], as a decoder with a cache would.
DecodeOptions optionsReturning(
  final Object? container, {
  final bool comma = false,
  final int listLimit = 20,
  final Duplicates duplicates = Duplicates.combine,
  final bool entities = false,
}) =>
    DecodeOptions(
      comma: comma,
      listLimit: listLimit,
      duplicates: duplicates,
      charset: entities ? latin1 : utf8,
      interpretNumericEntities: entities,
      decoder: (value, {charset, kind}) => value == 'S' ? container : value,
    );

/// Merges [shared] into itself [count] times.
Map<String, dynamic> repeatedMerges(final Object shared, final int count) => {
      'a': List<Object>.filled(count, shared),
      'a[]': List<Object>.filled(count, shared),
      'a[x]': 1,
    };

/// Merges one container into [count] different ones.
Map<String, dynamic> rowMerges(final int count) => {
      'a': [
        for (int i = 0; i < count; i++) {'n': '$i'},
      ],
      'a[]': List<Object>.filled(count, {'id': '1'}),
    };

/// A map that holds itself under [_key]. It gives up after many walks, so that a
/// test with it fails rather than runs on.
final class SelfMap extends MapBase<String, dynamic> {
  SelfMap(this._key);

  final String _key;
  int _walks = 1000000;

  @override
  Iterable<String> get keys {
    if (--_walks < 0) throw StateError('walked too often');
    return [_key];
  }

  @override
  dynamic operator [](final Object? key) => key == _key ? this : null;

  @override
  void operator []=(final String key, final dynamic value) =>
      throw UnsupportedError('unmodifiable');

  @override
  void clear() => throw UnsupportedError('unmodifiable');

  @override
  dynamic remove(final Object? key) => throw UnsupportedError('unmodifiable');
}

/// A list that nothing can be read from.
List<String> unreadableList() => <dynamic>[1].cast<String>();

/// A `Map` input whose first two keys refer to one map, so that counting is on
/// from the start. Each top-level key then counts 2 for its own merge.
Map<String, dynamic> countingInput(final Map<String, dynamic> input) {
  final Map<String, dynamic> one = {};
  return {'y': one, 'z': one, ...input};
}

/// Decodes each key of [values], and `T`, to one value each.
DecodeOptions optionsDecoding(
  final Map<String, Object> values, {
  final int listLimit = 100,
  final bool strictMerge = true,
}) {
  final Map<String, Object> cache = {
    'T': <String>['t'],
    ...values,
  };
  return DecodeOptions(
    allowDots: true,
    listLimit: listLimit,
    strictMerge: strictMerge,
    decoder: (value, {charset, kind}) => cache[value] ?? value,
  );
}

/// Has the decoder return the list `T` twice, so that counting is on before the
/// first merge. It counts 22.
const String mergesQuery = 'p.t=T&[p][t]=z&q.t=T&[q][t]=z';

/// The same for keys sent both plain and with `[]`. It counts 4.
const String pairsQuery = 'p=T&p[]=1&q=T&q[]=1';

/// Decodes the keys `K` and `J` as `a[]` and `b[]`, and the value `S` as
/// [value], so that the value reaches a `[]` segment as it is.
DecodeOptions optionsUnderBrackets(final Object value,
        {final int listLimit = 100}) =>
    DecodeOptions(
      listLimit: listLimit,
      decoder: (item, {charset, kind}) =>
          const {'K': 'a[]', 'J': 'b[]'}[item] ?? (item == 'S' ? value : item),
    );
