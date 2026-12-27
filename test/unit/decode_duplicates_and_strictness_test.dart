import 'package:qs_dart/src/enums/duplicates.dart';
import 'package:qs_dart/src/models/decode_options.dart';
import 'package:qs_dart/src/qs.dart';
import 'package:test/test.dart';

void main() {
  group('`duplicates` option', () {
    test(
      'duplicates: default, combine',
      () {
        expect(
          QS.decode('foo=bar&foo=baz'),
          equals({
            'foo': ['bar', 'baz']
          }),
        );
      },
    );

    test(
      'duplicates: combine',
      () {
        expect(
          QS.decode('foo=bar&foo=baz',
              const DecodeOptions(duplicates: Duplicates.combine)),
          equals({
            'foo': ['bar', 'baz']
          }),
        );
      },
    );

    test(
      'duplicates: first',
      () {
        expect(
          QS.decode('foo=bar&foo=baz',
              const DecodeOptions(duplicates: Duplicates.first)),
          equals({'foo': 'bar'}),
        );
      },
    );

    test(
      'duplicates: last',
      () {
        expect(
          QS.decode(
            'foo=bar&foo=baz',
            const DecodeOptions(duplicates: Duplicates.last),
          ),
          equals({'foo': 'baz'}),
        );
      },
    );

    test('bracket notation always combines with duplicates: first', () {
      expect(
        QS.decode(
          'a=1&a=2&b[]=1&b[]=2',
          const DecodeOptions(duplicates: Duplicates.first),
        ),
        equals({
          'a': '1',
          'b': ['1', '2'],
        }),
      );
    });

    test('encoded bracket notation always combines with duplicates: last', () {
      expect(
        QS.decode(
          'a=1&a=2&b%5B%5D=1&b%5B%5D=2',
          const DecodeOptions(duplicates: Duplicates.last),
        ),
        equals({
          'a': '2',
          'b': ['1', '2'],
        }),
      );
    });
  });

  group('strictMerge option', () {
    test('wraps object then scalar conflicts by default', () {
      expect(
        QS.decode('a[b]=c&a=d'),
        equals({
          'a': [
            {'b': 'c'},
            'd',
          ]
        }),
      );
    });

    test('wraps scalar then object conflicts by default', () {
      expect(
        QS.decode('a=d&a[b]=c'),
        equals({
          'a': [
            'd',
            {'b': 'c'},
          ]
        }),
      );
    });

    test('legacy mode adds scalar string keys', () {
      expect(
        QS.decode(
          'a[b]=c&a=d',
          const DecodeOptions(strictMerge: false),
        ),
        equals({
          'a': {'b': 'c', 'd': true}
        }),
      );
    });

    test('legacy mode ignores empty assigned and missing-value scalars', () {
      expect(
        QS.decode(
          'a[b]=c&a=',
          const DecodeOptions(strictMerge: false),
        ),
        equals({
          'a': {'b': 'c'}
        }),
      );
      expect(
        QS.decode(
          'a[b]=c&a',
          const DecodeOptions(strictMerge: false),
        ),
        equals({
          'a': {'b': 'c'}
        }),
      );
    });

    test('legacy mode keeps prototype keys protected', () {
      expect(
        QS.decode(
          'a[b]=c&a=toString',
          const DecodeOptions(strictMerge: false),
        ),
        equals({
          'a': {'b': 'c'}
        }),
      );
    });
  });

  group('strictDepth option - throw cases', () {
    test(
      'throws an exception for multiple nested objects with strictDepth: true',
      () {
        expect(
          () => QS.decode(
            'a[b][c][d][e][f][g][h][i]=j',
            const DecodeOptions(depth: 1, strictDepth: true),
          ),
          throwsA(isA<RangeError>()),
        );
      },
    );

    test(
      'throws an exception for multiple nested lists with strictDepth: true',
      () {
        expect(
          () => QS.decode(
            'a[0][1][2][3][4]=b',
            const DecodeOptions(depth: 3, strictDepth: true),
          ),
          throwsA(isA<RangeError>()),
        );
      },
    );

    test(
      'throws an exception for nested maps and lists with strictDepth: true',
      () {
        expect(
          () => QS.decode(
            'a[b][c][0][d][e]=f',
            const DecodeOptions(depth: 3, strictDepth: true),
          ),
          throwsA(isA<RangeError>()),
        );
      },
    );

    test(
      'throws an exception for different types of values with strictDepth: true',
      () {
        expect(
          () => QS.decode(
            'a[b][c][d][e]=true&a[b][c][d][f]=42',
            const DecodeOptions(depth: 3, strictDepth: true),
          ),
          throwsA(isA<RangeError>()),
        );
      },
    );
  });

  group('strictDepth option - non-throw cases', () {
    test('when depth is 0 and strictDepth true, do not throw', () {
      expect(
        () => QS.decode(
          'a[b][c][d][e]=true&a[b][c][d][f]=42',
          const DecodeOptions(depth: 0, strictDepth: true),
        ),
        returnsNormally,
      );
    });

    test(
      'parses successfully when depth is within the limit with strictDepth: true',
      () {
        expect(
          QS.decode(
            'a[b]=c',
            const DecodeOptions(depth: 1, strictDepth: true),
          ),
          equals({
            'a': {'b': 'c'}
          }),
        );
      },
    );

    test(
      'does not throw an exception when depth exceeds the limit with strictDepth: false',
      () {
        expect(
          QS.decode(
              'a[b][c][d][e][f][g][h][i]=j', const DecodeOptions(depth: 1)),
          equals({
            'a': {
              'b': {'[c][d][e][f][g][h][i]': 'j'}
            }
          }),
        );
      },
    );

    test(
      'parses successfully when depth is within the limit with strictDepth: false',
      () {
        expect(
          QS.decode('a[b]=c', const DecodeOptions(depth: 1)),
          equals({
            'a': {'b': 'c'}
          }),
        );
      },
    );

    test(
      'does not throw when depth is exactly at the limit with strictDepth: true',
      () {
        expect(
          QS.decode(
            'a[b][c]=d',
            const DecodeOptions(depth: 2, strictDepth: true),
          ),
          equals({
            'a': {
              'b': {'c': 'd'}
            }
          }),
        );
      },
    );
  });
}
