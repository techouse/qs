// Regression tests for the independent review of the Node qs 6.17.2 sync.
// Expected values that Node can express were recorded from npm qs@6.17.2.
import 'dart:convert' show jsonDecode;

import 'package:qs_dart/qs_dart.dart';
import 'package:test/test.dart';

void main() {
  group('overflow keeps the destination maximum, not the source maximum', () {
    final rows = <(String, Object, DecodeOptions, String)>[
      (
        'a[] pushes after an index',
        'a[1]=x&a[]=r&a[]=s&a[]=t',
        const DecodeOptions(listLimit: 2),
        '{"a":{"0":"r","1":"x","2":"s","3":"t"}}',
      ),
      (
        'strictMerge: false',
        'a[1]=x&a[]=A&a[]=B&a[]=C',
        const DecodeOptions(listLimit: 2, strictMerge: false),
        '{"a":{"0":"A","1":"x","2":"B","3":"C"}}',
      ),
      (
        'comma group',
        'a[1]=x&a=r,s,t',
        const DecodeOptions(listLimit: 2, comma: true),
        '{"a":{"0":"r","1":"x","2":"s","3":"t"}}',
      ),
      (
        'comma group from object input',
        <String, dynamic>{'a[1]': 'x', 'a': 'r,s,t'},
        const DecodeOptions(listLimit: 2, comma: true),
        '{"a":{"0":"r","1":"x","2":"s","3":"t"}}',
      ),
      (
        'two gaps',
        'a[1]=x&a[3]=z&a[]=r&a[]=s&a[]=t&a[]=u&a[]=v',
        const DecodeOptions(listLimit: 4),
        '{"a":{"0":"r","1":"x","2":"t","3":"z","4":"s","5":"u","6":"v"}}',
      ),
      (
        'late index',
        'a[2]=x&a[]=r&a[]=s&a[]=t&a[]=u',
        const DecodeOptions(listLimit: 3),
        '{"a":{"0":"r","1":"s","2":"x","3":"t","4":"u"}}',
      ),
      (
        'container at the taken slot (child writeback)',
        'a[1][b]=x&a[0]=r&a[1][c]=s&a[]=t&a[]=u',
        const DecodeOptions(listLimit: 2),
        '{"a":{"0":"r","1":{"b":"x","c":"s"},"2":"t","3":"u"}}',
      ),
    ];
    for (final (name, input, options, expected) in rows) {
      test(name, () {
        expect(QS.decode(input, options), jsonDecode(expected));
      });
    }

    test('default limit keeps encounter order', () {
      final query = 'a[1]=x&${List.generate(21, (i) => 'a[]=$i').join('&')}';
      final a = QS.decode(query)['a'] as Map;
      expect(a['0'], '0');
      expect(a['1'], 'x');
      expect([for (var i = 2; i <= 21; i++) a['$i']],
          [for (var i = 1; i <= 20; i++) '$i']);
    });
  });

  group('comma filter replacements are encoded', () {
    String encode(final Object replacement, {final bool valuesOnly = false}) =>
        QS.encode(
          {
            'a': ['b', 'c'],
          },
          EncodeOptions(
            listFormat: ListFormat.comma,
            encodeValuesOnly: valuesOnly,
            filter: (String k, dynamic v) =>
                k == 'a' && v is String ? replacement : v,
          ),
        );

    test('a replaced string is encoded', () {
      expect(encode('d&e=f'), 'a=d%26e%3Df');
    });

    test('a replaced object is encoded', () {
      expect(encode({'x': 'd&e=f'}), 'a%5Bx%5D=d%26e%3Df');
    });

    test('encodeValuesOnly writes a replacement as given, like Node', () {
      expect(encode('d&e=f', valuesOnly: true), 'a=d&e=f');
    });

    test('an unchanged joined value is not encoded twice', () {
      expect(
        QS.encode(
          {
            'a': ['b,c', 'd'],
          },
          EncodeOptions(
            listFormat: ListFormat.comma,
            filter: (String k, dynamic v) => v is String ? '$v' : v,
          ),
        ),
        'a=b%2Cc,d',
      );
    });
  });
}
