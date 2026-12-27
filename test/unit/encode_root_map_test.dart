// A root map that is not a `Map<String, dynamic>` is encoded like a nested map.

import 'dart:collection' show HashSet, LinkedHashMap, MapBase, SplayTreeMap;

import 'package:qs_dart/qs_dart.dart';
import 'package:qs_dart/src/models/undefined.dart';
import 'package:test/test.dart';

const EncodeOptions _raw = EncodeOptions(encode: false);

enum _Colour { red }

void main() {
  group('encode: root map that is not Map<String, dynamic>', () {
    test('is encoded whatever its type arguments', () {
      expect(QS.encode(<String?, String>{'a': 'b'}, _raw), 'a=b');
      expect(QS.encode(<dynamic, dynamic>{'a': 'b'}, _raw), 'a=b');
      expect(QS.encode(<Object, Object>{'a': 'b'}, _raw), 'a=b');
      expect(QS.encode(<Object?, Object?>{'a': 'b'}, _raw), 'a=b');
      expect(QS.encode(<int, String>{1: 'b'}, _raw), '1=b');
      expect(
        encode(<Object?, Object?>{
          'a': <Object?, Object?>{'b': 'c'},
          'd': ['e'],
        }),
        'a%5Bb%5D=c&d%5B0%5D=e',
      );
    });

    test('writes keys as a nested map does, in insertion order', () {
      final Map<Object, String> map = {
        2: 'int',
        1.5: 'double',
        3.0: 'whole',
        true: 'bool',
        DateTime.utc(2027): 'date',
        _Colour.red: 'enum',
      };
      const List<String> pairs = [
        '2=int',
        '1.5=double',
        '3=whole',
        'true=bool',
        '2027-01-01 00:00:00.000Z=date',
        '_Colour.red=enum',
      ];

      expect(QS.encode(map, _raw), pairs.join('&'));
      expect(
        QS.encode({'r': map}, _raw),
        pairs.map((final String p) => 'r[${p.replaceFirst('=', ']=')}').join(
              '&',
            ),
      );
    });

    test('keeps keys with equal text apart', () {
      expect(QS.encode(<Object, String>{1: 'a', '1': 'b'}, _raw), '1=a&1=b');
    });

    test('writes a null key as "null"', () {
      expect(
        QS.encode(<String?, String>{'a': 'y', null: 'x'}, _raw),
        'a=y&null=x',
      );
      expect(
        QS.encode(
          <String?, Object?>{null: null, 'a': null},
          const EncodeOptions(encode: false, strictNullHandling: true),
        ),
        'null&a',
      );
      expect(
        QS.encode(
          <String?, Object?>{null: null, 'a': 'b'},
          const EncodeOptions(encode: false, skipNulls: true),
        ),
        'a=b',
      );
      expect(
        QS.encode(
          <String?, Object?>{
            null: {'b': 'c'},
          },
          _raw,
        ),
        'null[b]=c',
      );
    });

    test('a filter list selects and orders keys by their value', () {
      final Map<Object?, Object?> map = {1: 'one', 'a': 'x', null: 'n'};

      expect(
        QS.encode(
          map,
          const EncodeOptions(encode: false, filter: ['a', null, 'z', 1]),
        ),
        'a=x&1=one',
      );
      expect(
        QS.encode(map, const EncodeOptions(encode: false, filter: ['1'])),
        '',
        reason: 'the String "1" is not the int key 1',
      );
    });

    test('a filter function is given the map itself and may replace it', () {
      final Map<int, String> map = {1: 'a', 2: 'b'};
      Object? seen;

      expect(
        QS.encode(
          map,
          EncodeOptions(
            encode: false,
            filter: (final String prefix, final dynamic value) {
              if (prefix.isEmpty) seen = value;
              return prefix == '1' ? 'A' : value;
            },
          ),
        ),
        '1=A&2=b',
      );
      expect(seen, same(map));
    });

    test('a filter function may return such a map for any root', () {
      for (final Map<dynamic, dynamic> root in [
        <String, dynamic>{'a': 'b'},
        <dynamic, dynamic>{'a': 'b'},
      ]) {
        expect(
          QS.encode(
            root,
            EncodeOptions(
              encode: false,
              filter: (final String prefix, final dynamic value) =>
                  prefix.isEmpty ? <int, String>{7: 'x'} : value,
            ),
          ),
          '7=x',
        );
      }
    });

    test('sort orders the keys as they are', () {
      final List<Object?> compared = [];
      int descending(final dynamic a, final dynamic b) {
        compared.addAll([a, b]);
        return (b as int).compareTo(a as int);
      }

      expect(
        QS.encode(
          <int, Object>{
            1: 'a',
            2: <int, String>{3: 'c', 4: 'd'},
          },
          EncodeOptions(encode: false, sort: descending),
        ),
        '2[4]=d&2[3]=c&1=a',
      );
      expect(compared, everyElement(isA<int>()));
      expect(
        QS.encode(
          <int, String>{1: 'a', 2: 'b', 3: 'c'},
          EncodeOptions(encode: false, filter: [1, 3], sort: descending),
        ),
        '3=c&1=a',
      );
    });

    test('a custom encoder is given the key text and the values', () {
      final List<Object?> seen = [];

      expect(
        QS.encode(
          <int?, Object?>{1: 2, null: null},
          EncodeOptions(
            encoder: (final dynamic value, {charset, format}) {
              seen.add(value);
              return '<$value>';
            },
          ),
        ),
        '<1>=<2>&<null>=<>',
      );
      expect(seen, ['1', 2, 'null', '']);
    });

    test('omits undefined values', () {
      expect(
        QS.encode(<int, Object>{1: const Undefined(), 2: 'b'}, _raw),
        '2=b',
      );
      expect(
        QS.encode(
          <int, String>{2: 'b'},
          const EncodeOptions(
            encode: false,
            strictNullHandling: true,
            filter: [1, 2],
          ),
        ),
        '2=b',
      );
    });

    test('encodeDotInKeys applies to the key text', () {
      expect(
        QS.encode(
          <Object, Object>{
            1.5: 'a',
            'b.c': {'d.e': 'f'},
          },
          const EncodeOptions(encodeDotInKeys: true, encode: false),
        ),
        '1%2E5=a&b%2Ec.d%2Ee=f',
      );
    });

    test('keeps the lookup rules of the map', () {
      // Not Strings, which dart2js cannot tell apart by identity.
      final Map<_Name, String> identity = LinkedHashMap.identity()
        ..[_Name('a')] = '1'
        ..[_Name('a')] = '2';
      expect(identity, hasLength(2));
      expect(QS.encode(identity, _raw), 'a=1&a=2');

      final Map<String?, String> anyCase = LinkedHashMap(
        equals: (final String? a, final String? b) =>
            a?.toLowerCase() == b?.toLowerCase(),
        hashCode: (final String? k) => k?.toLowerCase().hashCode ?? 0,
      )..['Key'] = 'v';
      expect(
        QS.encode(anyCase, const EncodeOptions(filter: ['KEY'])),
        'KEY=v',
      );

      expect(
        QS.encode(
          SplayTreeMap<int, String>.from({2: 'b', 1: 'a'}),
          const EncodeOptions(filter: ['x', 2]),
        ),
        '2=b',
      );
    });

    test('keeps the depth limit and cycle detection', () {
      expect(
        () => QS.encode(
          <int, Object>{
            1: {
              2: {3: 'a'},
            },
          },
          const EncodeOptions(depth: 1),
        ),
        throwsRangeError,
      );

      final Map<dynamic, dynamic> self = {};
      self['a'] = self;
      expect(() => QS.encode(self), throwsRangeError);
    });

    test('writes nothing when there is nothing to write', () {
      const EncodeOptions options = EncodeOptions(
        addQueryPrefix: true,
        charsetSentinel: true,
        skipNulls: true,
      );
      expect(QS.encode(<int, String>{}, options), '');
      expect(QS.encode(<int, Object?>{1: null}, options), '');
    });
  });

  group('encode: Map<String, dynamic> root', () {
    test('a filter function is given a copy with the same type', () {
      final Map<String, dynamic> map = {'a': 'b', 'c': 'd'};
      Object? seen;

      expect(
        QS.encode(
          map,
          EncodeOptions(
            encode: false,
            filter: (final String prefix, final dynamic value) {
              if (prefix.isNotEmpty) return value;
              seen = value;
              return (value as Map<String, dynamic>)..remove('c');
            },
          ),
        ),
        'a=b',
      );
      expect(seen, isNot(same(map)));
      expect(map, {'a': 'b', 'c': 'd'});
    });

    test('skips filter entries that are not strings', () {
      final Set<Object> read = HashSet.identity();

      expect(
        QS.encode(
          {'1': 'a'},
          EncodeOptions(encode: false, filter: [_Spy(read), 1, '1']),
        ),
        '1=a',
      );
      expect(read, isEmpty);
    });

    test('passes on an error from reading a map that filter returns', () {
      String encode(final Map<String, dynamic> Function(Map) replace) =>
          QS.encode(
            <String, dynamic>{'a': 'x', 'n': 1},
            EncodeOptions(
              encode: false,
              filter: (final String prefix, final dynamic value) =>
                  prefix.isEmpty ? replace(value as Map) : value,
            ),
          );

      // 'n' holds an int, which this view cannot read as a String.
      expect(
        () => encode((final Map map) => map.cast<String, String>()),
        throwsA(isA<TypeError>()),
      );
      expect(() => encode((_) => _Unreadable()), throwsStateError);
    });
  });
}

/// Has a key, but throws when it is looked up.
class _Unreadable extends MapBase<String, dynamic> {
  @override
  Iterable<String> get keys => ['a'];

  @override
  dynamic operator [](final Object? key) => throw StateError('unreadable');

  @override
  void operator []=(final String key, final dynamic value) {}

  @override
  void clear() {}

  @override
  dynamic remove(final Object? key) => null;
}

/// Equal to another with the same text.
class _Name {
  _Name(this.text);

  final String text;

  @override
  bool operator ==(final Object other) => other is _Name && other.text == text;

  @override
  int get hashCode => text.hashCode;

  @override
  String toString() => text;
}

/// Records whether it was turned into text.
class _Spy {
  _Spy(this.read);

  final Set<Object> read;

  @override
  String toString() {
    read.add(this);
    return '1';
  }
}
