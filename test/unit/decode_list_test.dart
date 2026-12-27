import 'dart:convert';
import 'dart:typed_data';

import 'package:qs_dart/src/models/decode_options.dart';
import 'package:qs_dart/src/qs.dart';
import 'package:test/test.dart';

import '../support/byte_buffer.dart';

void main() {
  group('decode', () {
    test('parses a simple list', () {
      expect(
        QS.decode('a=b&a=c'),
        equals({
          'a': ['b', 'c']
        }),
      );
    });

    test('parses an explicit list', () {
      expect(
        QS.decode('a[]=b'),
        equals({
          'a': ['b']
        }),
      );
      expect(
        QS.decode('a[]=b&a[]=c'),
        equals({
          'a': ['b', 'c']
        }),
      );
      expect(
        QS.decode('a[]=b&a[]=c&a[]=d'),
        equals({
          'a': ['b', 'c', 'd']
        }),
      );
    });

    test('parses a mix of simple and explicit lists', () {
      expect(
        QS.decode('a=b&a[]=c'),
        equals({
          'a': ['b', 'c']
        }),
      );
      expect(
        QS.decode('a[]=b&a=c'),
        equals({
          'a': ['b', 'c']
        }),
      );
      expect(
        QS.decode('a[0]=b&a=c'),
        equals({
          'a': ['b', 'c']
        }),
      );
      expect(
        QS.decode('a=b&a[0]=c'),
        equals({
          'a': ['b', 'c']
        }),
      );

      expect(
        QS.decode('a[1]=b&a=c', const DecodeOptions(listLimit: 20)),
        equals({
          'a': ['b', 'c']
        }),
      );
      expect(
        QS.decode('a[]=b&a=c', const DecodeOptions(listLimit: 0)),
        equals({
          'a': {'0': 'b', '1': 'c'}
        }),
      );
      expect(
        QS.decode('a[]=b&a=c'),
        equals({
          'a': ['b', 'c']
        }),
      );

      expect(
        QS.decode('a=b&a[1]=c', const DecodeOptions(listLimit: 20)),
        equals({
          'a': ['b', 'c']
        }),
      );
      expect(
        QS.decode('a=b&a[]=c', const DecodeOptions(listLimit: 0)),
        equals({
          'a': {'0': 'b', '1': 'c'}
        }),
      );
      expect(
        QS.decode('a=b&a[]=c'),
        equals({
          'a': ['b', 'c']
        }),
      );
    });

    test('parses a nested list', () {
      expect(
        QS.decode('a[b][]=c&a[b][]=d'),
        equals({
          'a': {
            'b': ['c', 'd']
          }
        }),
      );
      expect(
        QS.decode('a[>=]=25'),
        equals({
          'a': {'>=': '25'}
        }),
      );
    });

    test('decodes nested lists with parentKey not null', () {
      expect(
        QS.decode('a[0][]=b'),
        equals({
          'a': [
            ['b']
          ]
        }),
      );
    });

    test('allows to specify list indices', () {
      expect(
        QS.decode('a[1]=c&a[0]=b&a[2]=d'),
        equals({
          'a': ['b', 'c', 'd']
        }),
      );
      expect(
        QS.decode('a[1]=c&a[0]=b'),
        equals({
          'a': ['b', 'c']
        }),
      );
      expect(
        QS.decode('a[1]=c', const DecodeOptions(listLimit: 20)),
        equals({
          'a': ['c']
        }),
      );
      expect(
        QS.decode('a[1]=c', const DecodeOptions(listLimit: 0)),
        equals({
          'a': {'1': 'c'}
        }),
      );
      expect(
        QS.decode('a[1]=c'),
        equals({
          'a': ['c']
        }),
      );
      expect(
        QS.decode('a[0]=b&a[2]=c', const DecodeOptions(parseLists: false)),
        equals({
          'a': {'0': 'b', '2': 'c'}
        }),
      );
      expect(
        QS.decode('a[0]=b&a[2]=c', const DecodeOptions(parseLists: true)),
        equals({
          'a': ['b', 'c'],
        }),
      );
      expect(
        QS.decode('a[1]=b&a[15]=c', const DecodeOptions(parseLists: false)),
        equals({
          'a': {'1': 'b', '15': 'c'}
        }),
      );
      expect(
        QS.decode('a[1]=b&a[15]=c', const DecodeOptions(parseLists: true)),
        equals({
          'a': ['b', 'c']
        }),
      );
    });

    test('limits specific list indices to listLimit', () {
      expect(
        QS.decode('a[19]=a', const DecodeOptions(listLimit: 20)),
        equals({
          'a': ['a']
        }),
      );
      expect(
        QS.decode('a[20]=a', const DecodeOptions(listLimit: 20)),
        equals({
          'a': {'20': 'a'}
        }),
      );

      expect(
        QS.decode('a[19]=a'),
        equals({
          'a': ['a']
        }),
      );
      expect(
        QS.decode('a[20]=a'),
        equals({
          'a': {'20': 'a'}
        }),
      );
    });

    test('supports keys that begin with a number', () {
      expect(
        QS.decode('a[12b]=c'),
        equals({
          'a': {'12b': 'c'}
        }),
      );
    });

    test('supports encoded = signs', () {
      expect(
        QS.decode('he%3Dllo=th%3Dere'),
        equals({'he=llo': 'th=ere'}),
      );
    });

    test('is ok with url encoded strings', () {
      expect(
        QS.decode('a[b%20c]=d'),
        equals({
          'a': {'b c': 'd'}
        }),
      );
      expect(
        QS.decode('a[b]=c%20d'),
        equals({
          'a': {'b': 'c d'}
        }),
      );
    });

    test('allows brackets in the value', () {
      expect(
        QS.decode('pets=["tobi"]'),
        equals({'pets': '["tobi"]'}),
      );
      expect(
        QS.decode('operators=[">=", "<="]'),
        equals({'operators': '[">=", "<="]'}),
      );
    });

    test('does not treat []= inside values as list-growth syntax', () {
      const expected = {
        'a': {'b': 'x[]=y'}
      };
      expect(
        QS.decode('a[b]=x[]=y'),
        equals(expected),
      );
      expect(
        QS.decode(
          'a[b]=x[]=y',
          const DecodeOptions(
            listLimit: 0,
            throwOnLimitExceeded: true,
          ),
        ),
        equals(expected),
      );
    });

    test('allows empty values', () {
      expect(QS.decode(''), equals({}));
      expect(QS.decode(null), equals({}));
    });

    test('transforms lists to maps', () {
      expect(
        QS.decode('foo[0]=bar&foo[bad]=baz'),
        equals({
          'foo': {'0': 'bar', 'bad': 'baz'}
        }),
      );
      expect(
        QS.decode('foo[bad]=baz&foo[0]=bar'),
        equals({
          'foo': {'bad': 'baz', '0': 'bar'}
        }),
      );
      expect(
        QS.decode('foo[bad]=baz&foo[]=bar'),
        equals({
          'foo': {'bad': 'baz', '0': 'bar'}
        }),
      );
      expect(
        QS.decode('foo[]=bar&foo[bad]=baz'),
        equals({
          'foo': {'0': 'bar', 'bad': 'baz'}
        }),
      );
      expect(
        QS.decode('foo[bad]=baz&foo[]=bar&foo[]=foo'),
        equals({
          'foo': {'bad': 'baz', '0': 'bar', '1': 'foo'}
        }),
      );
      expect(
        QS.decode(
          'foo[0][a]=a&foo[0][b]=b&foo[1][a]=aa&foo[1][b]=bb',
        ),
        equals({
          'foo': [
            {'a': 'a', 'b': 'b'},
            {'a': 'aa', 'b': 'bb'}
          ]
        }),
      );
    });

    test('transforms lists to maps (dot notation)', () {
      expect(
        QS.decode('foo[0].baz=bar&fool.bad=baz',
            const DecodeOptions(allowDots: true)),
        equals({
          'foo': [
            {'baz': 'bar'}
          ],
          'fool': {'bad': 'baz'}
        }),
      );
      expect(
        QS.decode('foo[0].baz=bar&fool.bad.boo=baz',
            const DecodeOptions(allowDots: true)),
        equals({
          'foo': [
            {'baz': 'bar'}
          ],
          'fool': {
            'bad': {'boo': 'baz'}
          }
        }),
      );
      expect(
        QS.decode('foo[0][0].baz=bar&fool.bad=baz',
            const DecodeOptions(allowDots: true)),
        equals({
          'foo': [
            [
              {'baz': 'bar'}
            ]
          ],
          'fool': {'bad': 'baz'}
        }),
      );
      expect(
        QS.decode('foo[0].baz[0]=15&foo[0].bar=2',
            const DecodeOptions(allowDots: true)),
        equals({
          'foo': [
            {
              'baz': ['15'],
              'bar': '2'
            }
          ]
        }),
      );
      expect(
        QS.decode('foo[0].baz[0]=15&foo[0].baz[1]=16&foo[0].bar=2',
            const DecodeOptions(allowDots: true)),
        equals({
          'foo': [
            {
              'baz': ['15', '16'],
              'bar': '2'
            }
          ]
        }),
      );
      expect(
        QS.decode(
            'foo.bad=baz&foo[0]=bar', const DecodeOptions(allowDots: true)),
        equals({
          'foo': {'bad': 'baz', '0': 'bar'}
        }),
      );
      expect(
        QS.decode(
            'foo.bad=baz&foo[]=bar', const DecodeOptions(allowDots: true)),
        equals({
          'foo': {'bad': 'baz', '0': 'bar'}
        }),
      );
      expect(
        QS.decode(
            'foo[]=bar&foo.bad=baz', const DecodeOptions(allowDots: true)),
        equals({
          'foo': {'0': 'bar', 'bad': 'baz'}
        }),
      );
      expect(
        QS.decode('foo.bad=baz&foo[]=bar&foo[]=foo',
            const DecodeOptions(allowDots: true)),
        equals({
          'foo': {'bad': 'baz', '0': 'bar', '1': 'foo'}
        }),
      );
      expect(
        QS.decode('foo[0].a=a&foo[0].b=b&foo[1].a=aa&foo[1].b=bb',
            const DecodeOptions(allowDots: true)),
        equals({
          'foo': [
            {'a': 'a', 'b': 'b'},
            {'a': 'aa', 'b': 'bb'}
          ]
        }),
      );
    });

    test('correctly prunes undefined values when converting a list to a map',
        () {
      expect(
        QS.decode('a[2]=b&a[99999999]=c'),
        equals({
          'a': {'2': 'b', '99999999': 'c'}
        }),
      );
    });

    test('supports malformed uri characters', () {
      expect(
        QS.decode('{%:%}', const DecodeOptions(strictNullHandling: true)),
        equals({'{%:%}': null}),
      );
      expect(QS.decode('{%:%}='), equals({'{%:%}': ''}));
      expect(QS.decode('foo=%:%}'), equals({'foo': '%:%}'}));
    });

    test('does not produce empty keys', () {
      expect(QS.decode('_r=1&'), equals({'_r': '1'}));
    });

    test('parses lists of maps', () {
      expect(
        QS.decode('a[][b]=c'),
        equals({
          'a': [
            {'b': 'c'}
          ]
        }),
      );
      expect(
        QS.decode('a[0][b]=c'),
        equals({
          'a': [
            {'b': 'c'}
          ]
        }),
      );
    });

    test('allows for empty strings in lists', () {
      expect(
        QS.decode('a[]=b&a[]=&a[]=c'),
        equals({
          'a': ['b', '', 'c']
        }),
      );

      expect(
        QS.decode(
          'a[0]=b&a[1]&a[2]=c&a[19]=',
          const DecodeOptions(strictNullHandling: true, listLimit: 20),
        ),
        equals({
          'a': ['b', null, 'c', '']
        }),
      );

      expect(
        QS.decode(
          'a[]=b&a[]&a[]=c&a[]=',
          const DecodeOptions(strictNullHandling: true, listLimit: 0),
        ),
        equals({
          'a': {'0': 'b', '1': null, '2': 'c', '3': ''}
        }),
      );

      expect(
        QS.decode(
          'a[0]=b&a[1]=&a[2]=c&a[19]',
          const DecodeOptions(strictNullHandling: true, listLimit: 20),
        ),
        equals({
          'a': ['b', '', 'c', null]
        }),
      );

      expect(
        QS.decode(
          'a[]=b&a[]=&a[]=c&a[]',
          const DecodeOptions(strictNullHandling: true, listLimit: 0),
        ),
        equals({
          'a': {'0': 'b', '1': '', '2': 'c', '3': null}
        }),
      );

      expect(
        QS.decode('a[]=&a[]=b&a[]=c'),
        equals({
          'a': ['', 'b', 'c']
        }),
      );
    });

    test('compacts sparse lists', () {
      expect(
        QS.decode('a[10]=1&a[2]=2', const DecodeOptions(listLimit: 20)),
        equals({
          'a': ['2', '1']
        }),
      );
      expect(
        QS.decode(
          'a[1][b][2][c]=1',
          const DecodeOptions(listLimit: 20),
        ),
        equals({
          'a': [
            {
              'b': [
                {'c': '1'}
              ]
            }
          ]
        }),
      );
      expect(
        QS.decode(
          'a[1][2][3][c]=1',
          const DecodeOptions(listLimit: 20),
        ),
        equals({
          'a': [
            [
              [
                {'c': '1'}
              ]
            ]
          ]
        }),
      );
      expect(
        QS.decode(
          'a[1][2][3][c][1]=1',
          const DecodeOptions(listLimit: 20),
        ),
        equals({
          'a': [
            [
              [
                {
                  'c': ['1']
                }
              ]
            ]
          ]
        }),
      );
    });

    test('parses semi-parsed strings', () {
      expect(
        QS.decode('a[b]=c'),
        equals({
          'a': {'b': 'c'}
        }),
      );
      expect(
        QS.decode('a[b]=c&a[d]=e'),
        equals({
          'a': {'b': 'c', 'd': 'e'}
        }),
      );
    });

    test('parses buffers correctly', () {
      final ByteBuffer b = byteBufferFrom(utf8.encode('test'));
      expect(QS.decode({'a': b}), equals({'a': b}));
    });

    test('parses jquery-param strings', () {
      // final String readable = 'filter[0][]=int1&filter[0][]==&filter[0][]=77&filter[]=and&filter[2][]=int2&filter[2][]==&filter[2][]=8';
      final String encoded =
          'filter%5B0%5D%5B%5D=int1&filter%5B0%5D%5B%5D=%3D&filter%5B0%5D%5B%5D=77&filter%5B%5D=and&filter%5B2%5D%5B%5D=int2&filter%5B2%5D%5B%5D=%3D&filter%5B2%5D%5B%5D=8';
      final Map<String, dynamic> expected = {
        'filter': [
          ['int1', '=', '77'],
          'and',
          ['int2', '=', '8']
        ]
      };
      expect(QS.decode(encoded), equals(expected));
    });

    test('continues parsing when no parent is found', () {
      expect(QS.decode('[]=&a=b'), equals({'0': '', 'a': 'b'}));
      expect(
        QS.decode(
          '[]&a=b',
          const DecodeOptions(strictNullHandling: true),
        ),
        equals({'0': null, 'a': 'b'}),
      );
      expect(QS.decode('[foo]=bar'), equals({'foo': 'bar'}));
    });
  });
}
