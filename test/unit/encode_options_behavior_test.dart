import 'dart:convert' show Encoding, latin1, utf8;
import 'dart:typed_data' show ByteBuffer, Uint8List;

import 'package:euc/jis.dart';
import 'package:qs_dart/qs_dart.dart';
import 'package:test/test.dart';

import '../support/byte_buffer.dart';

void main() {
  group('encode', () {
    test('does not crash when parsing circular references', () {
      final Map<String, dynamic> a = <String, dynamic>{};
      a['b'] = a;

      expect(
        () => QS.encode(
          {'foo[bar]': 'baz', 'foo[baz]': a},
        ),
        throwsA(isA<RangeError>()),
      );

      final Map<String, dynamic> circular = <String, dynamic>{'a': 'value'};
      circular['a'] = circular;
      expect(
        () => QS.encode(circular),
        throwsA(isA<RangeError>()),
      );

      final List<String> arr = ['a'];
      expect(
        () => QS.encode({'x': arr, 'y': arr}),
        returnsNormally,
      );
    });

    test('non-circular duplicated references can still work', () {
      final Map<String, dynamic> hourOfDay = {'function': 'hour_of_day'};

      final Map<String, dynamic> p1 = {
        'function': 'gte',
        'arguments': [hourOfDay, 0]
      };

      final Map<String, dynamic> p2 = {
        'function': 'lte',
        'arguments': [hourOfDay, 23]
      };

      expect(
        QS.encode(
          {
            'filters': {
              r'$and': [p1, p2]
            }
          },
          const EncodeOptions(
            encodeValuesOnly: true,
            listFormat: ListFormat.indices,
          ),
        ),
        equals(
          r'filters[$and][0][function]=gte&filters[$and][0][arguments][0][function]=hour_of_day&filters[$and][0][arguments][1]=0&filters[$and][1][function]=lte&filters[$and][1][arguments][0][function]=hour_of_day&filters[$and][1][arguments][1]=23',
        ),
      );

      expect(
        QS.encode(
          {
            'filters': {
              r'$and': [p1, p2]
            }
          },
          const EncodeOptions(
            encodeValuesOnly: true,
            listFormat: ListFormat.brackets,
          ),
        ),
        equals(
          r'filters[$and][][function]=gte&filters[$and][][arguments][][function]=hour_of_day&filters[$and][][arguments][]=0&filters[$and][][function]=lte&filters[$and][][arguments][][function]=hour_of_day&filters[$and][][arguments][]=23',
        ),
      );

      expect(
        QS.encode(
          {
            'filters': {
              r'$and': [p1, p2]
            }
          },
          const EncodeOptions(
            encodeValuesOnly: true,
            listFormat: ListFormat.repeat,
          ),
        ),
        equals(
          r'filters[$and][function]=gte&filters[$and][arguments][function]=hour_of_day&filters[$and][arguments]=0&filters[$and][function]=lte&filters[$and][arguments][function]=hour_of_day&filters[$and][arguments]=23',
        ),
      );
    });

    test(
      'selects properties when filter=list',
      () {
        expect(
          QS.encode(
            {'a': 'b'},
            const EncodeOptions(filter: ['a']),
          ),
          equals('a=b'),
        );

        expect(
          QS.encode(
            {'a': 1},
            const EncodeOptions(filter: []),
          ),
          equals(''),
        );

        expect(
          QS.encode(
            {
              'a': {
                'b': [1, 2, 3, 4],
                'c': 'd'
              },
              'c': 'f'
            },
            const EncodeOptions(
              filter: ['a', 'b', 0, 2],
              listFormat: ListFormat.indices,
            ),
          ),
          equals('a%5Bb%5D%5B0%5D=1&a%5Bb%5D%5B2%5D=3'),
        );

        expect(
          QS.encode(
            {
              'a': {
                'b': [1, 2, 3, 4],
                'c': 'd'
              },
              'c': 'f'
            },
            const EncodeOptions(
              filter: ['a', 'b', 0, 2],
              listFormat: ListFormat.brackets,
            ),
          ),
          equals('a%5Bb%5D%5B%5D=1&a%5Bb%5D%5B%5D=3'),
        );

        expect(
          QS.encode(
            {
              'a': {
                'b': [1, 2, 3, 4],
                'c': 'd'
              },
              'c': 'f'
            },
            const EncodeOptions(filter: ['a', 'b', 0, 2]),
          ),
          equals('a%5Bb%5D%5B0%5D=1&a%5Bb%5D%5B2%5D=3'),
        );
      },
    );

    test(
      'supports custom representations when filter=function',
      () {
        int calls = 0;
        final Map<String, dynamic> obj = {
          'a': 'b',
          'c': 'd',
          'e': {
            'f': DateTime.fromMillisecondsSinceEpoch(1257894000000),
          },
        };

        dynamic filterFunc(String prefix, dynamic value) {
          calls += 1;
          if (calls == 1) {
            expect(prefix, equals(''));
            expect(value, equals(obj));
          } else if (prefix == 'c') {
            expect(value, equals('d'));
            return null;
          } else if (value is DateTime) {
            expect(prefix, equals('e[f]'));
            return value.millisecondsSinceEpoch;
          }
          return value;
        }

        expect(
          QS.encode(obj, EncodeOptions(filter: filterFunc)),
          equals('a=b&c=&e%5Bf%5D=1257894000000'),
        );
        expect(calls, 5);
      },
    );

    test(
      'can disable uri encoding',
      () {
        expect(QS.encode({'a': 'b'}, const EncodeOptions(encode: false)),
            equals('a=b'));
        expect(
          QS.encode(
            {
              'a': {'b': 'c'}
            },
            const EncodeOptions(encode: false),
          ),
          equals('a[b]=c'),
        );
        expect(
          QS.encode(
            {'a': 'b', 'c': null},
            const EncodeOptions(encode: false, strictNullHandling: true),
          ),
          equals('a=b&c'),
        );
      },
    );

    test(
      'can sort the keys',
      () {
        int sort(a, b) => a.compareTo(b);
        expect(
          QS.encode(
            {'a': 'c', 'z': 'y', 'b': 'f'},
            EncodeOptions(sort: sort),
          ),
          equals('a=c&b=f&z=y'),
        );
        expect(
          QS.encode(
            {
              'a': 'c',
              'z': {'j': 'a', 'i': 'b'},
              'b': 'f'
            },
            EncodeOptions(sort: sort),
          ),
          equals('a=c&b=f&z%5Bi%5D=b&z%5Bj%5D=a'),
        );
      },
    );

    test(
      'can sort the keys at depth 3 or more too',
      () {
        int sort(a, b) => a.compareTo(b);
        expect(
          QS.encode(
            {
              'a': 'a',
              'z': {
                'zj': {'zjb': 'zjb', 'zja': 'zja'},
                'zi': {'zib': 'zib', 'zia': 'zia'}
              },
              'b': 'b'
            },
            EncodeOptions(sort: sort, encode: false),
          ),
          equals(
            'a=a&b=b&z[zi][zia]=zia&z[zi][zib]=zib&z[zj][zja]=zja&z[zj][zjb]=zjb',
          ),
        );
        expect(
          QS.encode(
            {
              'a': 'a',
              'z': {
                'zj': {'zjb': 'zjb', 'zja': 'zja'},
                'zi': {'zib': 'zib', 'zia': 'zia'}
              },
              'b': 'b'
            },
            const EncodeOptions(sort: null, encode: false),
          ),
          equals(
            'a=a&z[zj][zjb]=zjb&z[zj][zja]=zja&z[zi][zib]=zib&z[zi][zia]=zia&b=b',
          ),
        );
      },
    );

    test('can encode with custom encoding', () {
      String encode(dynamic str, {Encoding? charset, Format? format}) {
        if ((str as String?)?.isNotEmpty ?? false) {
          final Uint8List buf = Uint8List.fromList(ShiftJIS().encode(str!));
          final List<String> result = [
            for (int i = 0; i < buf.length; ++i) buf[i].toRadixString(16)
          ];
          return '%${result.join('%')}';
        }
        return '';
      }

      expect(
        QS.encode(
          {'県': '大阪府', '': ''},
          EncodeOptions(encoder: encode),
        ),
        equals('%8c%a7=%91%e5%8d%e3%95%7b&='),
      );
    });

    test('receives the default encoder as a second argument', () {
      Map<String, dynamic> obj = {
        'a': 1,
        'b': DateTime.now(),
        'c': true,
        'd': [1]
      };
      QS.encode(
        obj,
        EncodeOptions(
          encoder: (str, {Encoding? charset, Format? format}) {
            expect(str, anyOf(isA<String>(), isA<int>(), isA<bool>()));
            return '';
          },
        ),
      );
    });

    test('can use custom encoder for a buffer map', () {
      final ByteBuffer buf = Uint8List.fromList([1]).buffer;
      expect(
        QS.encode(
          {'a': buf},
          EncodeOptions(
            encoder: (buffer, {Encoding? charset, Format? format}) {
              if (buffer is String) {
                return buffer;
              }
              return String.fromCharCode(buffer.asUint8List()[0] + 97);
            },
          ),
        ),
        equals('a=b'),
      );

      expect(
        QS.encode(
          {
            'a': byteBufferFrom(utf8.encode('a b')),
          },
          EncodeOptions(
            encoder: (buffer, {Encoding? charset, Format? format}) =>
                buffer is ByteBuffer
                    ? utf8.decode(buffer.asUint8List())
                    : buffer,
          ),
        ),
        equals('a=a b'),
      );
    });

    test('serializeDate option', () {
      final date = DateTime.now();
      expect(
        QS.encode({'a': date}),
        equals('a=${date.toIso8601String().replaceAll(':', '%3A')}'),
      );

      expect(
        QS.encode(
          {'a': date},
          EncodeOptions(
              serializeDate: (d) => d.millisecondsSinceEpoch.toString()),
        ),
        equals('a=${date.millisecondsSinceEpoch}'),
      );

      final specificDate = DateTime.fromMillisecondsSinceEpoch(6);
      expect(
        QS.encode(
          {'a': specificDate},
          EncodeOptions(
            serializeDate: (d) => (d.millisecondsSinceEpoch * 7).toString(),
          ),
        ),
        equals('a=42'),
      );

      expect(
        QS.encode(
          {
            'a': [date]
          },
          EncodeOptions(
            serializeDate: (d) => d.millisecondsSinceEpoch.toString(),
            listFormat: ListFormat.comma,
          ),
        ),
        equals('a=${date.millisecondsSinceEpoch}'),
      );

      expect(
        QS.encode(
          {
            'a': [date]
          },
          EncodeOptions(
            serializeDate: (d) => d.millisecondsSinceEpoch.toString(),
            listFormat: ListFormat.comma,
            commaRoundTrip: true,
          ),
        ),
        equals('a%5B%5D=${date.millisecondsSinceEpoch}'),
      );
    });

    test('RFC 1738 serialization', () {
      expect(
        QS.encode({'a': 'b c'}, const EncodeOptions(format: Format.rfc1738)),
        equals('a=b+c'),
      );
      expect(
        QS.encode({'a b': 'c d'}, const EncodeOptions(format: Format.rfc1738)),
        equals('a+b=c+d'),
      );
      expect(
        QS.encode(
          {'a b': byteBufferFrom(utf8.encode('a b'))},
          const EncodeOptions(format: Format.rfc1738),
        ),
        equals('a+b=a+b'),
      );

      expect(
        QS.encode(
          {'foo(ref)': 'bar'},
          const EncodeOptions(format: Format.rfc1738),
        ),
        equals('foo(ref)=bar'),
      );
    });

    test('RFC 3986 spaces serialization', () {
      expect(
        QS.encode({'a': 'b c'}, const EncodeOptions(format: Format.rfc3986)),
        equals('a=b%20c'),
      );
      expect(
        QS.encode({'a b': 'c d'}, const EncodeOptions(format: Format.rfc3986)),
        equals('a%20b=c%20d'),
      );
      expect(
        QS.encode(
          {'a b': byteBufferFrom(utf8.encode('a b'))},
          const EncodeOptions(format: Format.rfc3986),
        ),
        equals('a%20b=a%20b'),
      );
    });

    test('Backward compatibility to RFC 3986', () {
      expect(QS.encode({'a': 'b c'}), equals('a=b%20c'));
      expect(
        QS.encode(
          {'a b': byteBufferFrom(utf8.encode('a b'))},
        ),
        equals('a%20b=a%20b'),
      );
    });

    test('encodeValuesOnly', () {
      expect(
        QS.encode(
          {
            'a': 'b',
            'c': ['d', 'e=f'],
            'f': [
              ['g'],
              ['h']
            ]
          },
          const EncodeOptions(
            encodeValuesOnly: true,
            listFormat: ListFormat.indices,
          ),
        ),
        equals('a=b&c[0]=d&c[1]=e%3Df&f[0][0]=g&f[1][0]=h'),
        reason: 'encodeValuesOnly + indices',
      );

      expect(
        QS.encode(
          {
            'a': 'b',
            'c': ['d', 'e=f'],
            'f': [
              ['g'],
              ['h']
            ]
          },
          const EncodeOptions(
            encodeValuesOnly: true,
            listFormat: ListFormat.brackets,
          ),
        ),
        equals('a=b&c[]=d&c[]=e%3Df&f[][]=g&f[][]=h'),
        reason: 'encodeValuesOnly + brackets',
      );

      expect(
        QS.encode(
          {
            'a': 'b',
            'c': ['d', 'e=f'],
            'f': [
              ['g'],
              ['h']
            ]
          },
          const EncodeOptions(
            encodeValuesOnly: true,
            listFormat: ListFormat.repeat,
          ),
        ),
        equals('a=b&c=d&c=e%3Df&f=g&f=h'),
        reason: 'encodeValuesOnly + repeat',
      );

      expect(
        QS.encode(
          {
            'a': 'b',
            'c': ['d', 'e'],
            'f': [
              ['g'],
              ['h']
            ]
          },
          const EncodeOptions(
            listFormat: ListFormat.indices,
          ),
        ),
        equals('a=b&c%5B0%5D=d&c%5B1%5D=e&f%5B0%5D%5B0%5D=g&f%5B1%5D%5B0%5D=h'),
        reason: 'no encodeValuesOnly + indices',
      );

      expect(
        QS.encode(
          {
            'a': 'b',
            'c': ['d', 'e'],
            'f': [
              ['g'],
              ['h']
            ]
          },
          const EncodeOptions(
            listFormat: ListFormat.brackets,
          ),
        ),
        equals('a=b&c%5B%5D=d&c%5B%5D=e&f%5B%5D%5B%5D=g&f%5B%5D%5B%5D=h'),
        reason: 'no encodeValuesOnly + brackets',
      );

      expect(
        QS.encode(
          {
            'a': 'b',
            'c': ['d', 'e'],
            'f': [
              ['g'],
              ['h']
            ]
          },
          const EncodeOptions(
            listFormat: ListFormat.repeat,
          ),
        ),
        equals('a=b&c=d&c=e&f=g&f=h'),
        reason: 'no encodeValuesOnly + repeat',
      );
    });

    test('encodeValuesOnly - strictNullHandling', () {
      expect(
        QS.encode(
          {
            'a': {'b': null}
          },
          const EncodeOptions(
            encodeValuesOnly: true,
            strictNullHandling: true,
          ),
        ),
        equals('a[b]'),
      );
    });

    test('respects a charset of iso-8859-1', () {
      expect(
        QS.encode(
          {'æ': 'æ'},
          const EncodeOptions(charset: latin1),
        ),
        equals('%E6=%E6'),
      );
    });

    test(
      'encodes unrepresentable chars as numeric entities in iso-8859-1 mode',
      () {
        expect(
          QS.encode(
            {'a': '☺'},
            const EncodeOptions(charset: latin1),
          ),
          equals('a=%26%239786%3B'),
        );
      },
    );

    test(
      'respects an explicit charset of utf-8 (the default)',
      () {
        expect(
          QS.encode(
            {'a': 'æ'},
            const EncodeOptions(charset: utf8),
          ),
          equals('a=%C3%A6'),
        );
      },
    );

    test('`charsetSentinel` option', () {
      expect(
        QS.encode(
          {'a': 'æ'},
          const EncodeOptions(charsetSentinel: true, charset: utf8),
        ),
        equals('utf8=%E2%9C%93&a=%C3%A6'),
      );

      expect(
        QS.encode(
          {'a': 'æ'},
          const EncodeOptions(charsetSentinel: true, charset: latin1),
        ),
        equals('utf8=%26%2310003%3B&a=%E6'),
      );

      expect(
        QS.encode(
          {'a': 1, 'b': 2},
          const EncodeOptions(charsetSentinel: true, delimiter: ';'),
        ),
        equals('utf8=%E2%9C%93;a=1;b=2'),
      );
    });

    test(
      'does not mutate the options argument',
      () {
        final EncodeOptions options = const EncodeOptions();
        QS.encode({}, options);
        expect(options, equals(const EncodeOptions()));
      },
    );

    test(
      'strictNullHandling works with custom filter',
      () {
        final options = EncodeOptions(
          strictNullHandling: true,
          filter: (String prefix, dynamic value) => value,
        );
        expect(QS.encode({'key': null}, options), equals('key'));
      },
    );

    test('objects inside lists', () {
      final Map<String, dynamic> obj = {
        'a': {
          'b': {'c': 'd', 'e': 'f'}
        }
      };
      final Map<String, dynamic> withList = {
        'a': {
          'b': [
            {'c': 'd', 'e': 'f'}
          ]
        }
      };

      expect(
        QS.encode(obj, const EncodeOptions(encode: false)),
        equals('a[b][c]=d&a[b][e]=f'),
        reason: 'no list, no listFormat',
      );

      expect(
        QS.encode(
          obj,
          const EncodeOptions(encode: false, listFormat: ListFormat.brackets),
        ),
        equals('a[b][c]=d&a[b][e]=f'),
        reason: 'no list, bracket',
      );

      expect(
        QS.encode(
          obj,
          const EncodeOptions(encode: false, listFormat: ListFormat.indices),
        ),
        equals('a[b][c]=d&a[b][e]=f'),
        reason: 'no list, indices',
      );

      expect(
        QS.encode(
          obj,
          const EncodeOptions(encode: false, listFormat: ListFormat.repeat),
        ),
        equals('a[b][c]=d&a[b][e]=f'),
        reason: 'no list, repeat',
      );

      expect(
        QS.encode(
          obj,
          const EncodeOptions(encode: false, listFormat: ListFormat.comma),
        ),
        equals('a[b][c]=d&a[b][e]=f'),
        reason: 'no list, comma',
      );

      expect(
        QS.encode(
          withList,
          const EncodeOptions(encode: false),
        ),
        equals('a[b][0][c]=d&a[b][0][e]=f'),
        reason: 'list, no listFormat',
      );

      expect(
        QS.encode(
          withList,
          const EncodeOptions(encode: false, listFormat: ListFormat.brackets),
        ),
        equals('a[b][][c]=d&a[b][][e]=f'),
        reason: 'list, bracket',
      );

      expect(
        QS.encode(
          withList,
          const EncodeOptions(encode: false, listFormat: ListFormat.indices),
        ),
        equals('a[b][0][c]=d&a[b][0][e]=f'),
        reason: 'list, indices',
      );

      expect(
        QS.encode(
          withList,
          const EncodeOptions(encode: false, listFormat: ListFormat.repeat),
        ),
        equals('a[b][c]=d&a[b][e]=f'),
        reason: 'list, repeat',
      );
    });

    test('encodes lists with nulls', () {
      expect(
        QS.encode(
          {
            'a': [null, '2', null, null, '1']
          },
          const EncodeOptions(
            encodeValuesOnly: true,
            listFormat: ListFormat.indices,
          ),
        ),
        equals('a[0]=&a[1]=2&a[2]=&a[3]=&a[4]=1'),
      );

      expect(
        QS.encode(
          {
            'a': [null, '2', null, null, '1']
          },
          const EncodeOptions(
            encodeValuesOnly: true,
            listFormat: ListFormat.brackets,
          ),
        ),
        equals('a[]=&a[]=2&a[]=&a[]=&a[]=1'),
      );

      expect(
        QS.encode(
          {
            'a': [null, '2', null, null, '1']
          },
          const EncodeOptions(
            encodeValuesOnly: true,
            listFormat: ListFormat.repeat,
          ),
        ),
        equals('a=&a=2&a=&a=&a=1'),
      );

      expect(
        QS.encode(
          {
            'a': [
              null,
              {
                'b': [
                  null,
                  null,
                  {'c': '1'}
                ]
              }
            ]
          },
          const EncodeOptions(
            encodeValuesOnly: true,
            listFormat: ListFormat.indices,
          ),
        ),
        equals('a[0]=&a[1][b][0]=&a[1][b][1]=&a[1][b][2][c]=1'),
      );

      expect(
        QS.encode(
          {
            'a': [
              null,
              {
                'b': [
                  null,
                  null,
                  {'c': '1'}
                ]
              }
            ]
          },
          const EncodeOptions(
            encodeValuesOnly: true,
            listFormat: ListFormat.brackets,
          ),
        ),
        equals('a[]=&a[][b][]=&a[][b][]=&a[][b][][c]=1'),
      );

      expect(
        QS.encode(
          {
            'a': [
              null,
              {
                'b': [
                  null,
                  null,
                  {'c': '1'}
                ]
              }
            ]
          },
          const EncodeOptions(
            encodeValuesOnly: true,
            listFormat: ListFormat.repeat,
          ),
        ),
        equals('a=&a[b]=&a[b]=&a[b][c]=1'),
      );

      expect(
        QS.encode(
          {
            'a': [
              null,
              [
                null,
                [
                  null,
                  null,
                  {'c': '1'}
                ]
              ]
            ]
          },
          const EncodeOptions(
            encodeValuesOnly: true,
            listFormat: ListFormat.indices,
          ),
        ),
        equals('a[0]=&a[1][0]=&a[1][1][0]=&a[1][1][1]=&a[1][1][2][c]=1'),
      );

      expect(
        QS.encode(
          {
            'a': [
              null,
              [
                null,
                [
                  null,
                  null,
                  {'c': '1'}
                ]
              ]
            ]
          },
          const EncodeOptions(
              encodeValuesOnly: true, listFormat: ListFormat.brackets),
        ),
        equals('a[]=&a[][]=&a[][][]=&a[][][]=&a[][][][c]=1'),
      );

      expect(
        QS.encode(
          {
            'a': [
              null,
              [
                null,
                [
                  null,
                  null,
                  {'c': '1'}
                ]
              ]
            ]
          },
          const EncodeOptions(
              encodeValuesOnly: true, listFormat: ListFormat.repeat),
        ),
        equals('a=&a=&a=&a=&a[c]=1'),
      );
    });

    test('encodes url', () {
      expect(
        QS.encode(
          {'url': 'https://example.com?foo=bar&baz=qux'},
          const EncodeOptions(
            encodeValuesOnly: true,
            listFormat: ListFormat.indices,
          ),
        ),
        equals('url=https%3A%2F%2Fexample.com%3Ffoo%3Dbar%26baz%3Dqux'),
      );

      expect(
        QS.encode(
          {
            'url': Uri.https('example.com', '/some/path', {
              'foo': 'bar',
              'baz': 'qux',
            })
          },
          const EncodeOptions(
            encodeValuesOnly: true,
            listFormat: ListFormat.indices,
          ),
        ),
        equals(
            'url=https%3A%2F%2Fexample.com%2Fsome%2Fpath%3Ffoo%3Dbar%26baz%3Dqux'),
      );
    });

    test('encodes Spatie map', () {
      expect(
        QS.encode(
          {
            'filters': {
              r'$or': [
                {
                  'date': {
                    r'$eq': '2020-01-01',
                  }
                },
                {
                  'date': {
                    r'$eq': '2020-01-02',
                  }
                }
              ],
              'author': {
                'name': {
                  r'$eq': 'John doe',
                },
              }
            }
          },
          const EncodeOptions(encode: false, listFormat: ListFormat.brackets),
        ),
        equals(
          r'filters[$or][][date][$eq]=2020-01-01&filters[$or][][date][$eq]=2020-01-02&filters[author][name][$eq]=John doe',
        ),
      );

      expect(
        QS.encode(
          {
            'filters': {
              r'$or': [
                {
                  'date': {
                    r'$eq': '2020-01-01',
                  }
                },
                {
                  'date': {
                    r'$eq': '2020-01-02',
                  }
                }
              ],
              'author': {
                'name': {
                  r'$eq': 'John doe',
                },
              }
            }
          },
          const EncodeOptions(listFormat: ListFormat.brackets),
        ),
        equals(
          'filters%5B%24or%5D%5B%5D%5Bdate%5D%5B%24eq%5D=2020-01-01&filters%5B%24or%5D%5B%5D%5Bdate%5D%5B%24eq%5D=2020-01-02&filters%5Bauthor%5D%5Bname%5D%5B%24eq%5D=John%20doe',
        ),
      );
    });
  });
}
