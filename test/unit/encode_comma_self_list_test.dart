// A list that `serializeDate` makes contain itself, after it was prepared, is
// written as an empty item, as JavaScript's `join` does. Expected values are
// from Node qs 6.17.2, with Dart's text for a date.
//
// Without the check, encoding these never ends and takes about 1 GB a second.
// Cap the heap when trying that: `dart --old_gen_heap_size=200 <this file>`.

import 'package:qs_dart/qs_dart.dart';
import 'package:test/test.dart';

final DateTime _date = DateTime.utc(2026);

/// The comma list of a case, and what `serializeDate` does to it.
typedef _Made = (List<dynamic>, void Function());

final Map<String, (_Made Function(), String)> _cases = {
  'an open list': (
    () {
      final List<dynamic> s = ['x', _date];
      return ([s], () => s[0] = s);
    },
    ',$_date,T',
  ),
  'an earlier sibling of the date': (
    () {
      final List<dynamic> s = ['x'];
      return (
        [
          [s, _date],
        ],
        () => s.add(s),
      );
    },
    'x,,T',
  ),
  'a sibling, through its parent': (
    () {
      final List<dynamic> s = ['x'];
      final List<dynamic> parent = [s, _date];
      return ([parent], () => s.add(parent));
    },
    'x,,$_date,T',
  ),
  'two lists that hold each other': (
    () {
      final List<dynamic> s = ['x', _date];
      final List<dynamic> t = ['y'];
      return (
        [s],
        () {
          s[0] = t;
          t.add(s);
        },
      );
    },
    'y,,$_date,T',
  ),
  'two sibling lists that come to hold each other': (
    () {
      final List<dynamic> s = ['x'];
      final List<dynamic> t = ['y'];
      return (
        [
          [s, _date],
        ],
        () {
          s.add(t);
          t.add(s);
        },
      );
    },
    'x,y,,T',
  ),
  'a set': (
    () {
      final Set<dynamic> s = {'x'};
      return (
        [
          [s, _date],
        ],
        () => s.add(s),
      );
    },
    'x,,T',
  ),
  'a lazy view of the list it is added to': (
    () {
      final List<dynamic> s = ['x'];
      final Iterable<dynamic> view = s.map((final e) => e);
      return (
        [
          [view, _date],
        ],
        () => s.add(view),
      );
    },
    'x,,T',
  ),
  'the end of an open list': (
    () {
      final List<dynamic> s = ['x', _date];
      return ([s], () => s.add(s));
    },
    'x,T,',
  ),
  'a list that only occurs more than once': (
    () {
      final List<dynamic> list = ['p'];
      return (
        [
          [
            list,
            list,
            [list],
            _date,
            list,
          ],
        ],
        () {},
      );
    },
    'p,p,p,T,p',
  ),
};

void main() {
  group('comma list that comes to contain itself', () {
    _cases.forEach((final String name, final (_Made Function(), String) value) {
      final (_Made Function() make, String text) = value;

      for (final (
            String options,
            bool encode,
            bool roundTrip,
            bool compact,
            String expected,
          ) in [
        ('as it is', false, false, false, 'a=$text'),
        (
          'with the default encoder',
          true,
          false,
          false,
          'a=${Uri.encodeComponent(text)}',
        ),
        ('with commaRoundTrip', false, true, false, 'a[]=$text'),
        ('with commaCompactNulls', false, false, true, 'a=$text'),
      ]) {
        test('$name, $options', () {
          final (List<dynamic> list, void Function() edit) = make();
          int calls = 0;

          final String result = QS.encode(
            {
              'a': [...list, if (compact) null],
            },
            EncodeOptions(
              listFormat: ListFormat.comma,
              encode: encode,
              commaRoundTrip: roundTrip,
              commaCompactNulls: compact,
              serializeDate: (_) {
                calls++;
                edit();
                return 'T';
              },
            ),
          );

          expect(result, expected);
          expect(calls, 1);
        });
      }
    });
  });
}
