// ignore_for_file: deprecated_member_use_from_same_package

import 'package:qs_dart/qs_dart.dart';
import 'package:test/test.dart';

void main() {
  group('encode', () {
    group('encodes a list value with one item vs multiple items', () {
      test(
        'non-list item',
        () {
          expect(
            QS.encode(
              {'a': 'c'},
              const EncodeOptions(
                encodeValuesOnly: true,
                listFormat: ListFormat.indices,
              ),
            ),
            equals('a=c'),
          );

          expect(
            QS.encode(
              {'a': 'c'},
              const EncodeOptions(
                encodeValuesOnly: true,
                listFormat: ListFormat.brackets,
              ),
            ),
            equals('a=c'),
          );

          expect(
            QS.encode(
              {'a': 'c'},
              const EncodeOptions(
                encodeValuesOnly: true,
                listFormat: ListFormat.comma,
              ),
            ),
            equals('a=c'),
          );

          expect(
            QS.encode(
              {'a': 'c'},
              const EncodeOptions(encodeValuesOnly: true),
            ),
            equals('a=c'),
          );
        },
      );

      test(
        'list with a single item',
        () {
          expect(
            QS.encode(
              {
                'a': ['c']
              },
              const EncodeOptions(
                encodeValuesOnly: true,
                listFormat: ListFormat.indices,
              ),
            ),
            equals('a[0]=c'),
          );

          expect(
            QS.encode(
              {
                'a': ['c']
              },
              const EncodeOptions(
                encodeValuesOnly: true,
                listFormat: ListFormat.brackets,
              ),
            ),
            equals('a[]=c'),
          );

          expect(
            QS.encode(
              {
                'a': ['c']
              },
              const EncodeOptions(
                encodeValuesOnly: true,
                listFormat: ListFormat.comma,
              ),
            ),
            equals('a=c'),
          );

          expect(
            QS.encode(
              {
                'a': ['c']
              },
              const EncodeOptions(
                encodeValuesOnly: true,
                listFormat: ListFormat.comma,
                commaRoundTrip: true,
              ),
            ),
            equals('a[]=c'),
          );

          expect(
            QS.encode(
              {
                'a': ['c']
              },
              const EncodeOptions(encodeValuesOnly: true),
            ),
            equals('a[0]=c'),
          );
        },
      );

      test(
        'list with multiple items',
        () {
          expect(
            QS.encode(
              {
                'a': ['c', 'd']
              },
              const EncodeOptions(
                encodeValuesOnly: true,
                listFormat: ListFormat.indices,
              ),
            ),
            equals('a[0]=c&a[1]=d'),
          );

          expect(
            QS.encode(
              {
                'a': ['c', 'd']
              },
              const EncodeOptions(
                encodeValuesOnly: true,
                listFormat: ListFormat.brackets,
              ),
            ),
            equals('a[]=c&a[]=d'),
          );

          expect(
            QS.encode(
              {
                'a': ['c', 'd']
              },
              const EncodeOptions(
                encodeValuesOnly: true,
                listFormat: ListFormat.comma,
              ),
            ),
            equals('a=c,d'),
          );

          expect(
            QS.encode(
              {
                'a': ['c', 'd']
              },
              const EncodeOptions(
                encodeValuesOnly: true,
                listFormat: ListFormat.comma,
                commaRoundTrip: true,
              ),
            ),
            equals('a=c,d'),
          );

          expect(
            QS.encode(
              {
                'a': ['c', 'd']
              },
              const EncodeOptions(encodeValuesOnly: true),
            ),
            equals('a[0]=c&a[1]=d'),
          );
        },
      );

      test(
        'list with multiple items with a comma inside',
        () {
          expect(
            QS.encode(
              {
                'a': ['c,d', 'e']
              },
              const EncodeOptions(
                encodeValuesOnly: true,
                listFormat: ListFormat.comma,
              ),
            ),
            equals('a=c%2Cd,e'),
          );

          expect(
            QS.encode(
              {
                'a': ['c,d', 'e']
              },
              const EncodeOptions(listFormat: ListFormat.comma),
            ),
            equals('a=c%2Cd,e'),
          );

          expect(
            QS.encode(
              {
                'a': ['c,d', 'e']
              },
              const EncodeOptions(
                encodeValuesOnly: true,
                listFormat: ListFormat.comma,
                commaRoundTrip: true,
              ),
            ),
            equals('a=c%2Cd,e'),
          );

          expect(
            QS.encode(
              {
                'a': ['c,d', 'e']
              },
              const EncodeOptions(
                listFormat: ListFormat.comma,
                commaRoundTrip: true,
              ),
            ),
            equals('a=c%2Cd,e'),
          );
        },
      );
    });

    test('encodes a nested list value', () {
      expect(
        QS.encode(
          {
            'a': {
              'b': ['c', 'd']
            }
          },
          const EncodeOptions(
            encodeValuesOnly: true,
            listFormat: ListFormat.indices,
          ),
        ),
        equals('a[b][0]=c&a[b][1]=d'),
      );

      expect(
        QS.encode(
          {
            'a': {
              'b': ['c', 'd']
            }
          },
          const EncodeOptions(
            encodeValuesOnly: true,
            listFormat: ListFormat.brackets,
          ),
        ),
        equals('a[b][]=c&a[b][]=d'),
      );

      expect(
        QS.encode(
          {
            'a': {
              'b': ['c', 'd']
            }
          },
          const EncodeOptions(
            encodeValuesOnly: true,
            listFormat: ListFormat.comma,
          ),
        ),
        equals('a[b]=c,d'),
      );

      expect(
        QS.encode(
          {
            'a': {
              'b': ['c', 'd']
            }
          },
          const EncodeOptions(encodeValuesOnly: true),
        ),
        equals('a[b][0]=c&a[b][1]=d'),
      );
    });

    test('encodes comma and empty list values', () {
      expect(
        QS.encode(
          {
            'a': [',', '', 'c,d%']
          },
          const EncodeOptions(encode: false, listFormat: ListFormat.indices),
        ),
        equals('a[0]=,&a[1]=&a[2]=c,d%'),
      );

      expect(
        QS.encode(
          {
            'a': [',', '', 'c,d%']
          },
          const EncodeOptions(encode: false, listFormat: ListFormat.brackets),
        ),
        equals('a[]=,&a[]=&a[]=c,d%'),
      );

      expect(
        QS.encode(
          {
            'a': [',', '', 'c,d%']
          },
          const EncodeOptions(encode: false, listFormat: ListFormat.comma),
        ),
        equals('a=,,,c,d%'),
      );

      expect(
        QS.encode(
          {
            'a': [',', '', 'c,d%']
          },
          const EncodeOptions(encode: false, listFormat: ListFormat.repeat),
        ),
        equals('a=,&a=&a=c,d%'),
      );

      expect(
        QS.encode(
          {
            'a': [',', '', 'c,d%']
          },
          const EncodeOptions(
            encode: true,
            encodeValuesOnly: true,
            listFormat: ListFormat.brackets,
          ),
        ),
        equals('a[]=%2C&a[]=&a[]=c%2Cd%25'),
      );

      expect(
        QS.encode(
          {
            'a': [',', '', 'c,d%']
          },
          const EncodeOptions(
            encode: true,
            encodeValuesOnly: true,
            listFormat: ListFormat.comma,
          ),
        ),
        equals('a=%2C,,c%2Cd%25'),
      );

      expect(
        QS.encode(
          {
            'a': [',', '', 'c,d%']
          },
          const EncodeOptions(
            encode: true,
            encodeValuesOnly: true,
            listFormat: ListFormat.repeat,
          ),
        ),
        equals('a=%2C&a=&a=c%2Cd%25'),
      );

      expect(
        QS.encode(
          {
            'a': [',', '', 'c,d%']
          },
          const EncodeOptions(
            encode: true,
            encodeValuesOnly: true,
            listFormat: ListFormat.indices,
          ),
        ),
        equals('a[0]=%2C&a[1]=&a[2]=c%2Cd%25'),
      );

      expect(
        QS.encode(
          {
            'a': [',', '', 'c,d%']
          },
          const EncodeOptions(
            encode: true,
            encodeValuesOnly: false,
            listFormat: ListFormat.brackets,
          ),
        ),
        equals('a%5B%5D=%2C&a%5B%5D=&a%5B%5D=c%2Cd%25'),
      );

      expect(
        QS.encode(
          {
            'a': [',', '', 'c,d%']
          },
          const EncodeOptions(
            encode: true,
            encodeValuesOnly: false,
            listFormat: ListFormat.comma,
          ),
        ),
        equals('a=%2C,,c%2Cd%25'),
      );

      expect(
        QS.encode(
          {
            'a': [',', '', 'c,d%']
          },
          const EncodeOptions(
            encode: true,
            encodeValuesOnly: false,
            listFormat: ListFormat.repeat,
          ),
        ),
        equals('a=%2C&a=&a=c%2Cd%25'),
      );

      expect(
        QS.encode(
          {
            'a': [',', '', 'c,d%']
          },
          const EncodeOptions(
            encode: true,
            encodeValuesOnly: false,
            listFormat: ListFormat.indices,
          ),
        ),
        equals('a%5B0%5D=%2C&a%5B1%5D=&a%5B2%5D=c%2Cd%25'),
      );
    });

    test('encodes comma and empty non-list values', () {
      expect(
        QS.encode(
          {'a': ',', 'b': '', 'c': 'c,d%'},
          const EncodeOptions(encode: false, listFormat: ListFormat.indices),
        ),
        equals('a=,&b=&c=c,d%'),
      );

      expect(
        QS.encode(
          {'a': ',', 'b': '', 'c': 'c,d%'},
          const EncodeOptions(encode: false, listFormat: ListFormat.brackets),
        ),
        equals('a=,&b=&c=c,d%'),
      );

      expect(
        QS.encode(
          {'a': ',', 'b': '', 'c': 'c,d%'},
          const EncodeOptions(encode: false, listFormat: ListFormat.comma),
        ),
        equals('a=,&b=&c=c,d%'),
      );

      expect(
        QS.encode(
          {'a': ',', 'b': '', 'c': 'c,d%'},
          const EncodeOptions(encode: false, listFormat: ListFormat.repeat),
        ),
        equals('a=,&b=&c=c,d%'),
      );

      expect(
        QS.encode(
          {'a': ',', 'b': '', 'c': 'c,d%'},
          const EncodeOptions(
              encode: true,
              encodeValuesOnly: true,
              listFormat: ListFormat.brackets),
        ),
        equals('a=%2C&b=&c=c%2Cd%25'),
      );

      expect(
        QS.encode(
          {'a': ',', 'b': '', 'c': 'c,d%'},
          const EncodeOptions(
            encode: true,
            encodeValuesOnly: true,
            listFormat: ListFormat.comma,
          ),
        ),
        equals('a=%2C&b=&c=c%2Cd%25'),
      );

      expect(
        QS.encode(
          {'a': ',', 'b': '', 'c': 'c,d%'},
          const EncodeOptions(
            encode: true,
            encodeValuesOnly: true,
            listFormat: ListFormat.repeat,
          ),
        ),
        equals('a=%2C&b=&c=c%2Cd%25'),
      );

      expect(
        QS.encode(
          {'a': ',', 'b': '', 'c': 'c,d%'},
          const EncodeOptions(
            encode: true,
            encodeValuesOnly: false,
            listFormat: ListFormat.indices,
          ),
        ),
        equals('a=%2C&b=&c=c%2Cd%25'),
      );

      expect(
        QS.encode(
          {'a': ',', 'b': '', 'c': 'c,d%'},
          const EncodeOptions(
            encode: true,
            encodeValuesOnly: false,
            listFormat: ListFormat.brackets,
          ),
        ),
        equals('a=%2C&b=&c=c%2Cd%25'),
      );

      expect(
        QS.encode(
          {'a': ',', 'b': '', 'c': 'c,d%'},
          const EncodeOptions(
            encode: true,
            encodeValuesOnly: false,
            listFormat: ListFormat.comma,
          ),
        ),
        equals('a=%2C&b=&c=c%2Cd%25'),
      );

      expect(
        QS.encode(
          {'a': ',', 'b': '', 'c': 'c,d%'},
          const EncodeOptions(
            encode: true,
            encodeValuesOnly: false,
            listFormat: ListFormat.repeat,
          ),
        ),
        equals('a=%2C&b=&c=c%2Cd%25'),
      );

      expect(
        QS.encode(
          {'a': ',', 'b': '', 'c': 'c,d%'},
          const EncodeOptions(
            encode: true,
            encodeValuesOnly: false,
            listFormat: ListFormat.repeat,
          ),
        ),
        equals('a=%2C&b=&c=c%2Cd%25'),
      );
    });

    test(
      'encodes a nested list value with dots notation',
      () {
        expect(
          QS.encode(
            {
              'a': {
                'b': ['c', 'd']
              }
            },
            const EncodeOptions(
              allowDots: true,
              encodeValuesOnly: true,
              listFormat: ListFormat.indices,
            ),
          ),
          equals('a.b[0]=c&a.b[1]=d'),
          reason: 'indices: encodes with dots + indices',
        );

        expect(
          QS.encode(
            {
              'a': {
                'b': ['c', 'd']
              }
            },
            const EncodeOptions(
              allowDots: true,
              encodeValuesOnly: true,
              listFormat: ListFormat.brackets,
            ),
          ),
          equals('a.b[]=c&a.b[]=d'),
          reason: 'brackets: encodes with dots + brackets',
        );

        expect(
          QS.encode(
            {
              'a': {
                'b': ['c', 'd']
              }
            },
            const EncodeOptions(
              allowDots: true,
              encodeValuesOnly: true,
              listFormat: ListFormat.comma,
            ),
          ),
          equals('a.b=c,d'),
          reason: 'comma: encodes with dots + comma',
        );

        expect(
          QS.encode(
            {
              'a': {
                'b': ['c', 'd']
              }
            },
            const EncodeOptions(allowDots: true, encodeValuesOnly: true),
          ),
          equals('a.b[0]=c&a.b[1]=d'),
          reason: 'default: encodes with dots + indices',
        );
      },
    );

    test('encodes a map inside a list', () {
      expect(
        QS.encode(
          {
            'a': [
              {'b': 'c'}
            ]
          },
          const EncodeOptions(
            encodeValuesOnly: true,
            listFormat: ListFormat.indices,
          ),
        ),
        equals('a[0][b]=c'),
        reason: 'indices => indices',
      );

      expect(
        QS.encode(
          {
            'a': [
              {'b': 'c'}
            ]
          },
          const EncodeOptions(
            encodeValuesOnly: true,
            listFormat: ListFormat.repeat,
          ),
        ),
        equals('a[b]=c'),
        reason: 'repeat => repeat',
      );

      expect(
        QS.encode(
          {
            'a': [
              {'b': 'c'}
            ]
          },
          const EncodeOptions(
            encodeValuesOnly: true,
            listFormat: ListFormat.brackets,
          ),
        ),
        equals('a[][b]=c'),
        reason: 'brackets => brackets',
      );

      expect(
        QS.encode(
          {
            'a': [
              {'b': 'c'}
            ]
          },
          const EncodeOptions(encodeValuesOnly: true),
        ),
        equals('a[0][b]=c'),
        reason: 'default => indices',
      );

      expect(
        QS.encode(
          {
            'a': [
              {
                'b': {
                  'c': [1]
                }
              }
            ]
          },
          const EncodeOptions(
            encodeValuesOnly: true,
            listFormat: ListFormat.indices,
          ),
        ),
        equals('a[0][b][c][0]=1'),
        reason: 'indices => indices',
      );

      expect(
        QS.encode(
          {
            'a': [
              {
                'b': {
                  'c': [1]
                }
              }
            ]
          },
          const EncodeOptions(
            encodeValuesOnly: true,
            listFormat: ListFormat.repeat,
          ),
        ),
        equals('a[b][c]=1'),
        reason: 'repeat => repeat',
      );

      expect(
        QS.encode(
          {
            'a': [
              {
                'b': {
                  'c': [1]
                }
              }
            ]
          },
          const EncodeOptions(
            encodeValuesOnly: true,
            listFormat: ListFormat.brackets,
          ),
        ),
        equals('a[][b][c][]=1'),
        reason: 'brackets => brackets',
      );

      expect(
        QS.encode(
          {
            'a': [
              {
                'b': {
                  'c': [1]
                }
              }
            ]
          },
          const EncodeOptions(encodeValuesOnly: true),
        ),
        equals('a[0][b][c][0]=1'),
        reason: 'default => indices',
      );
    });

    test(
      'encodes a list with mixed maps and primitives',
      () {
        expect(
          QS.encode(
            {
              'a': [
                {'b': 1},
                2,
                3
              ]
            },
            const EncodeOptions(
              encodeValuesOnly: true,
              listFormat: ListFormat.indices,
            ),
          ),
          equals('a[0][b]=1&a[1]=2&a[2]=3'),
          reason: 'indices => indices',
        );

        expect(
          QS.encode(
            {
              'a': [
                {'b': 1},
                2,
                3
              ]
            },
            const EncodeOptions(
              encodeValuesOnly: true,
              listFormat: ListFormat.brackets,
            ),
          ),
          equals('a[][b]=1&a[]=2&a[]=3'),
          reason: 'brackets => brackets',
        );

        expect(
          QS.encode(
            {
              'a': [
                {'b': 1},
                2,
                3
              ]
            },
            const EncodeOptions(encodeValuesOnly: true),
          ),
          equals('a[0][b]=1&a[1]=2&a[2]=3'),
          reason: 'default => indices',
        );
      },
    );

    test(
      'encodes a map inside a list with dots notation',
      () {
        expect(
          QS.encode(
            {
              'a': [
                {'b': 'c'}
              ]
            },
            const EncodeOptions(
              allowDots: true,
              encodeValuesOnly: true,
              listFormat: ListFormat.indices,
            ),
          ),
          equals('a[0].b=c'),
          reason: 'indices => indices',
        );

        expect(
          QS.encode(
            {
              'a': [
                {'b': 'c'}
              ]
            },
            const EncodeOptions(
              allowDots: true,
              encodeValuesOnly: true,
              listFormat: ListFormat.brackets,
            ),
          ),
          equals('a[].b=c'),
          reason: 'brackets => brackets',
        );

        expect(
          QS.encode(
            {
              'a': [
                {'b': 'c'}
              ]
            },
            const EncodeOptions(allowDots: true, encodeValuesOnly: true),
          ),
          equals('a[0].b=c'),
          reason: 'default => indices',
        );

        expect(
          QS.encode(
            {
              'a': [
                {
                  'b': {
                    'c': [1]
                  }
                }
              ]
            },
            const EncodeOptions(
              allowDots: true,
              encodeValuesOnly: true,
              listFormat: ListFormat.indices,
            ),
          ),
          equals('a[0].b.c[0]=1'),
          reason: 'indices => indices',
        );

        expect(
          QS.encode(
            {
              'a': [
                {
                  'b': {
                    'c': [1]
                  }
                }
              ]
            },
            const EncodeOptions(
              allowDots: true,
              encodeValuesOnly: true,
              listFormat: ListFormat.brackets,
            ),
          ),
          equals('a[].b.c[]=1'),
          reason: 'brackets => brackets',
        );

        expect(
          QS.encode(
            {
              'a': [
                {
                  'b': {
                    'c': [1]
                  }
                }
              ]
            },
            const EncodeOptions(allowDots: true, encodeValuesOnly: true),
          ),
          equals('a[0].b.c[0]=1'),
          reason: 'default => indices',
        );
      },
    );

    test(
      'does not omit map keys when indices = false',
      () {
        expect(
          QS.encode(
            {
              'a': [
                {'b': 'c'}
              ]
            },
            const EncodeOptions(indices: false),
          ),
          equals('a%5Bb%5D=c'),
        );
      },
    );

    test('uses indices notation for lists when indices=true', () {
      expect(
        QS.encode(
          {
            'a': ['b', 'c']
          },
          const EncodeOptions(indices: true),
        ),
        equals('a%5B0%5D=b&a%5B1%5D=c'),
      );
    });

    test(
      'uses indices notation for lists when no listFormat is specified',
      () {
        expect(
          QS.encode({
            'a': ['b', 'c']
          }),
          equals('a%5B0%5D=b&a%5B1%5D=c'),
        );
      },
    );

    test(
      'uses indices notation for lists when listFormat=indices',
      () {
        expect(
          QS.encode(
            {
              'a': ['b', 'c']
            },
            const EncodeOptions(listFormat: ListFormat.indices),
          ),
          equals('a%5B0%5D=b&a%5B1%5D=c'),
        );
      },
    );

    test(
      'uses repeat notation for lists when listFormat=repeat',
      () {
        expect(
          QS.encode(
            {
              'a': ['b', 'c']
            },
            const EncodeOptions(listFormat: ListFormat.repeat),
          ),
          equals('a=b&a=c'),
        );
      },
    );

    test(
      'uses brackets notation for lists when listFormat=brackets',
      () {
        expect(
          QS.encode(
            {
              'a': ['b', 'c']
            },
            const EncodeOptions(listFormat: ListFormat.brackets),
          ),
          equals('a%5B%5D=b&a%5B%5D=c'),
        );
      },
    );

    test(
      'encodes a complicated map',
      () {
        expect(
          QS.encode({
            'a': {'b': 'c', 'd': 'e'}
          }),
          equals('a%5Bb%5D=c&a%5Bd%5D=e'),
        );
      },
    );
  });
}
