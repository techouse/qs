import 'package:qs_dart/qs_dart.dart';
import 'package:qs_dart/src/utils.dart';
import 'package:test/test.dart';

/// Doubles are written like JavaScript `String(x)`. Expected values come from
/// Node (`String(x)` and qs 6.17.1 `stringify`).
void main() {
  group('Utils.formatDouble', () {
    const List<(double, String)> cases = [
      (1e7, '10000000'),
      (1e16, '10000000000000000'),
      (1e20, '100000000000000000000'),
      (1e21, '1e+21'),
      (-1e21, '-1e+21'),
      (1e100, '1e+100'),
      (1.5e300, '1.5e+300'),
      (1.7976931348623157e308, '1.7976931348623157e+308'),
      (12345678901234567890.0, '12345678901234567000'),
      (18446744073709551616.0, '18446744073709552000'),
      (1e-6, '0.000001'),
      (0.000001234, '0.000001234'),
      (1e-7, '1e-7'),
      (1.2345e-7, '1.2345e-7'),
      (-1.5e-7, '-1.5e-7'),
      (5e-324, '5e-324'),
      (2.0, '2'),
      (100.0, '100'),
      (0.1, '0.1'),
      (0.30000000000000004, '0.30000000000000004'),
      (4.35, '4.35'),
      (123.456, '123.456'),
      (0.0, '0'),
    ];

    for (final (value, expected) in cases) {
      test('formats $value as $expected', () {
        expect(Utils.formatDouble(value), equals(expected));
      });
    }

    test('formats -0.0, NaN and infinities like JavaScript', () {
      expect(Utils.formatDouble(-0.0), equals('0'));
      expect(Utils.formatDouble(double.nan), equals('NaN'));
      expect(Utils.formatDouble(double.infinity), equals('Infinity'));
      expect(Utils.formatDouble(double.negativeInfinity), equals('-Infinity'));
      expect(Utils.formatDouble(1 / 3), equals('0.3333333333333333'));
    });

    test('leaves other values to toString', () {
      expect(Utils.toJsString(10), equals('10'));
      expect(Utils.toJsString(BigInt.parse('100000000000000000000')),
          equals('100000000000000000000'));
      expect(Utils.toJsString('1e20'), equals('1e20'));
    });
  });

  group('QS.encode', () {
    const List<(double, String, String)> cases = [
      (1e20, 'a=100000000000000000000', 'a=100000000000000000000'),
      (1e21, 'a=1e%2B21', 'a=1e+21'),
      (1.5e300, 'a=1.5e%2B300', 'a=1.5e+300'),
      (1e-6, 'a=0.000001', 'a=0.000001'),
      (1e-7, 'a=1e-7', 'a=1e-7'),
      (-1.5e-7, 'a=-1.5e-7', 'a=-1.5e-7'),
      (2.0, 'a=2', 'a=2'),
      (-0.0, 'a=0', 'a=0'),
      (double.nan, 'a=NaN', 'a=NaN'),
      (double.negativeInfinity, 'a=-Infinity', 'a=-Infinity'),
    ];

    for (final (value, encoded, unencoded) in cases) {
      test('encodes $value like qs', () {
        expect(QS.encode({'a': value}), equals(encoded));
        expect(
          QS.encode({'a': value}, const EncodeOptions(encode: false)),
          equals(unencoded),
        );
      });
    }

    test('encodes nested and list values like qs', () {
      final Map<String, dynamic> data = {
        'a': {'b': 1e20},
        'c': [1e-7, 2.5],
      };
      const String expected = 'a[b]=100000000000000000000&c[0]=1e-7&c[1]=2.5';
      expect(
        QS.encode(data, const EncodeOptions(encode: false)),
        equals(expected),
      );
      expect(
        QS.encode(data, const EncodeOptions(encodeValuesOnly: true)),
        equals(expected),
      );
    });

    test('encodes comma lists like qs', () {
      final Map<String, dynamic> data = {
        'a': [1e20, 1e-7, 2.5],
      };
      expect(
        QS.encode(
          data,
          const EncodeOptions(listFormat: ListFormat.comma, encode: false),
        ),
        equals('a=100000000000000000000,1e-7,2.5'),
      );
      expect(
        QS.encode(data, const EncodeOptions(listFormat: ListFormat.comma)),
        equals('a=100000000000000000000%2C1e-7%2C2.5'),
      );
    });

    test('formats double map keys like JavaScript property keys', () {
      // JavaScript turns a numeric property key into String(key):
      // { a: { [1e20]: 'x', [2.5]: 'y' } }.
      expect(
        QS.encode(
          {
            'a': {1e20: 'x', 2.5: 'y'},
          },
          const EncodeOptions(encode: false),
        ),
        equals('a[100000000000000000000]=x&a[2.5]=y'),
      );
    });

    test('formats doubles in the default encoder', () {
      expect(Utils.encode(1e21), equals('1e%2B21'));
      expect(Utils.encode(2.0), equals('2'));
    });
  });
}
