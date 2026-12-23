// An escaped U+FEFF at the start of a key or value is text, as it is for
// JavaScript's `decodeURIComponent`. Expected values are from Node qs 6.17.2.

import 'dart:convert' show latin1;

import 'package:qs_dart/qs_dart.dart';
import 'package:qs_dart/src/utils.dart';
import 'package:test/test.dart';

void main() {
  group('decode: an escaped U+FEFF at the start', () {
    test('is kept in values', () {
      expect(QS.decode('a=%EF%BB%BFx'), {'a': '\uFEFFx'});
      expect(QS.decode('a=%Ef%bB%Bf%EF%BB%BF'), {'a': '\uFEFF\uFEFF'});
      expect(QS.decode('a=%EF%BB%BF+b'), {'a': '\uFEFF b'});
      expect(QS.decode('a=%EF%BB%BFé'), {'a': '\uFEFFé'});
    });

    test('is kept in keys', () {
      expect(QS.decode('%ef%bb%bfa=1'), {'\uFEFFa': '1'});
      expect(QS.decode('%EF%BB%BF=1'), {'\uFEFF': '1'});
      expect(QS.decode('a[%EF%BB%BFb]=1'), {
        'a': {'\uFEFFb': '1'},
      });
    });

    test('is kept in each part of a comma value', () {
      expect(
        QS.decode(
          'a=%EF%BB%BFx,%EF%BB%BFy',
          const DecodeOptions(comma: true),
        ),
        {
          'a': ['\uFEFFx', '\uFEFFy'],
        },
      );
    });

    test('changes nothing for other text', () {
      expect(Utils.decode('%EF%BB%BE'), '\uFEFE');
      expect(Utils.decode('%E2%9C%93%EF%BB%BF'), '✓\uFEFF');
      expect(Utils.decode('%EF%BB%BFx%'), '%EF%BB%BFx%');
      expect(Utils.decode('%EF%BB'), '%EF%BB');
      expect(Utils.decode('%EF%BB%BFx', charset: latin1), 'ï»¿x');
    });

    test('comes back after encoding', () {
      final Map<String, dynamic> value = {'\uFEFFa': '\uFEFFx'};

      expect(QS.decode(QS.encode(value)), value);
    });
  });
}
