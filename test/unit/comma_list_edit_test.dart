// A `serializeDate` that edits the comma list being prepared. The expected
// output and number of calls are those of Node qs 6.17.2.

import 'package:qs_dart/qs_dart.dart';
import 'package:test/test.dart';

DateTime _year(final int year) => DateTime.utc(year);

/// Encodes `{'a': value}` as a comma list; [edit] runs during call [on] of
/// `serializeDate`.
(String, int) _encode(
  final Object value,
  final void Function() edit, {
  required final int on,
}) {
  int calls = 0;
  final String out = QS.encode(
    <String, dynamic>{'a': value},
    EncodeOptions(
      listFormat: ListFormat.comma,
      encode: false,
      serializeDate: (final DateTime d) {
        if (++calls == on) edit();
        return 'T${d.year}';
      },
    ),
  );
  return (out, calls);
}

void main() {
  group('encode: comma list edited by serializeDate', () {
    List<dynamic> dated() => <dynamic>[_year(2027), _year(2028), 'tail'];

    final Map<String, (void Function(List<dynamic>), String, int)> edits = {
      'replaces the tail': (
        (l) => l[l.length - 1] = 'new',
        'T2027,T2028,new',
        2
      ),
      'appends a string': ((l) => l.add('z'), 'T2027,T2028,tail,z', 2),
      'removes the last item': ((l) => l.removeLast(), 'T2027,T2028', 2),
      'appends a date': (
        (l) => l.add(_year(2030)),
        'T2027,T2028,tail,T2030',
        3
      ),
      'inserts at the head': (
        (l) => l.insert(0, 'h'),
        'T2027,T2028,T2028,tail',
        3
      ),
      'clears the list': ((l) => l.clear(), 'T2027,T2028', 2),
      'removes the items done': ((l) => l.removeRange(0, 2), 'T2027,T2028', 2),
    };

    edits.forEach((final String name, final edit) {
      final (change, expected, calls) = edit;

      test('a nested list is read as it is after the call that $name', () {
        final List<dynamic> list = dated();
        expect(
          _encode(<dynamic>['p', list], () => change(list), on: 2),
          ('a=p,$expected', calls),
        );
      });
    });

    test('a list cleared during the first call ends after that date', () {
      final List<dynamic> list = dated();
      expect(
        _encode(<dynamic>['p', list], list.clear, on: 1),
        ('a=p,T2027', 1),
      );
    });

    test('items removed before the first date leave empty places', () {
      final List<dynamic> list = <dynamic>['x', 'y', _year(2027)];
      expect(
        _encode(<dynamic>['p', list], list.clear, on: 1),
        ('a=p,,,T2027', 1),
      );

      final List<dynamic> longer = <dynamic>['x', 'y', 'w', _year(2027), 'z'];
      expect(
        _encode(<dynamic>['p', longer], () => longer.length = 1, on: 1),
        ('a=p,x,,,T2027', 1),
      );
    });

    test('items before the first date are read after that call', () {
      final List<dynamic> list = <dynamic>['x', _year(2027), 'z'];
      expect(
        _encode(<dynamic>['p', list], () => list[0] = 'X', on: 1),
        ('a=p,X,T2027,z', 1),
      );
    });

    test('items already copied are not read again', () {
      final List<dynamic> list = <dynamic>['x', _year(2027), _year(2028)];
      expect(
        _encode(<dynamic>['p', list], () => list[0] = 'X', on: 2),
        ('a=p,x,T2027,T2028', 2),
      );
    });

    test('a date deeper down may edit the list around it', () {
      final List<dynamic> cleared = <dynamic>[
        'x',
        <dynamic>[_year(2027)],
        'y',
      ];
      expect(
        _encode(<dynamic>['p', cleared], cleared.clear, on: 1),
        ('a=p,,T2027', 1),
      );

      final List<dynamic> appended = <dynamic>[
        <dynamic>[_year(2027)],
        'y',
      ];
      expect(
        _encode(<dynamic>['p', appended], () => appended.add('z'), on: 1),
        ('a=p,T2027,y,z', 1),
      );

      final List<dynamic> replaced = <dynamic>[
        _year(2026),
        <dynamic>[_year(2027)],
        'y',
      ];
      expect(
        _encode(<dynamic>['p', replaced], () => replaced[2] = 'new', on: 2),
        ('a=p,T2026,T2027,new', 2),
      );
    });

    test('the list given as the value behaves the same', () {
      edits.forEach((final String name, final edit) {
        final (change, expected, calls) = edit;
        final List<dynamic> list = dated();
        expect(
          _encode(list, () => change(list), on: 2),
          ('a=$expected', calls),
          reason: name,
        );
      });
    });

    test('a list that needs no change is given to the encoder as it is', () {
      final List<dynamic> list = <dynamic>['x', 'y'];
      final List<Object?> given = <Object?>[];

      QS.encode(
        <String, dynamic>{
          'a': <dynamic>[list],
        },
        EncodeOptions(
          listFormat: ListFormat.comma,
          encoder: (final dynamic value, {charset, format}) {
            given.add(value);
            return '$value';
          },
        ),
      );

      expect(given.first, same(list));
    });
  });
}
