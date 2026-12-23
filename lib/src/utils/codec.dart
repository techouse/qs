/// Pure scalar codec helpers extracted from `Utils`.
///
/// Owns percent-encoding and decoding (UTF-8 and Latin-1), JavaScript-compatible
/// scalar/double formatting, decimal numeric HTML entity decoding, scalar
/// primitive/emptiness predicates, legacy JS `escape`/`unescape`, and the
/// precomputed [hexTable] part.
///
/// Dependencies: `dart:convert`, `dart:typed_data`, `Format`, and `Undefined`
/// only. This library has zero dependency on parser-managed `Expando` metadata,
/// `dart:collection`, or merge/compaction state.
library;

import 'dart:convert' show Encoding, latin1, utf8;
import 'dart:typed_data' show ByteBuffer, Uint8List;

import 'package:meta/meta.dart' show internal;
import 'package:qs_dart/src/enums/format.dart';
import 'package:qs_dart/src/models/undefined.dart';

part '../constants/hex_table.dart';

const int _segmentLimit = 1024;

/// Dart representation of JavaScript’s deprecated `escape` function.
///
/// See MDN: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/escape
///
/// - Kept only for RFC1738/latin1 compatibility paths.
/// - Prefer `Uri.encodeComponent`; this helper is used internally when
///   `charset == latin1` to mirror legacy behavior.
@internal
@Deprecated('Use Uri.encodeComponent instead')
String escape(
  final String str, {
  final Format? format = Format.rfc3986,
}) {
  final StringBuffer buffer = StringBuffer();

  for (int i = 0; i < str.length; ++i) {
    final int c = str.codeUnitAt(i);

    // These 69 characters are safe for escaping.
    // ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789@*_+-./
    if ((c >= 0x30 && c <= 0x39) || // 0-9
        (c >= 0x41 && c <= 0x5A) || // A-Z
        (c >= 0x61 && c <= 0x7A) || // a-z
        c == 0x40 || // @
        c == 0x2A || // *
        c == 0x5F || // _
        c == 0x2D || // -
        c == 0x2B || // +
        c == 0x2E || // .
        c == 0x2F || // /
        (format == Format.rfc1738 && (c == 0x28 || c == 0x29))) {
      buffer.writeCharCode(c);
      continue;
    }

    if (c < 256) {
      buffer.write(hexTable[c]);
      continue;
    }

    buffer.writeAll(
      [
        '%u',
        c.toRadixString(16).padLeft(4, '0').toUpperCase(),
      ],
    );
  }

  return buffer.toString();
}

/// Dart representation of JavaScript’s deprecated `unescape` function.
///
/// See MDN: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/unescape
///
/// Used only for latin1 compatibility in [decode]. Prefer
/// `Uri.decodeComponent` for UTF‑8.
@internal
@Deprecated('Use Uri.decodeComponent instead')
String unescape(final String str) {
  if (!str.contains('%')) return str;
  final StringBuffer buffer = StringBuffer();
  int i = 0;

  while (i < str.length) {
    final int c = str.codeUnitAt(i);

    if (c == 0x25) {
      // '%'
      // Ensure there's at least one character after '%'
      if (i + 1 < str.length) {
        if (str[i + 1] == 'u') {
          // Check that there are at least 6 characters for "%uXXXX"
          if (i + 6 <= str.length) {
            try {
              final int charCode =
                  int.parse(str.substring(i + 2, i + 6), radix: 16);
              buffer.writeCharCode(charCode);
              i += 6;
              continue;
            } on FormatException {
              // Not a valid %u escape: treat '%' as literal.
              buffer.writeCharCode(0x25);
              i++;
              continue;
            }
          } else {
            // Not enough characters for a valid %u escape: treat '%' as literal.
            buffer.writeCharCode(0x25);
            i++;
            continue;
          }
        } else {
          // For %XX escape: check that there are at least 3 characters.
          if (i + 3 <= str.length) {
            try {
              final int charCode =
                  int.parse(str.substring(i + 1, i + 3), radix: 16);
              buffer.writeCharCode(charCode);
              i += 3;
              continue;
            } on FormatException {
              // Parsing failed: treat '%' as literal.
              buffer.writeCharCode(0x25);
              i++;
              continue;
            }
          } else {
            // Not enough characters for a valid %XX escape: treat '%' as literal.
            buffer.writeCharCode(0x25);
            i++;
            continue;
          }
        }
      } else {
        // '%' is the last character; treat it as literal.
        buffer.writeCharCode(0x25);
        i++;
        continue;
      }
    }

    buffer.writeCharCode(c);
    i++;
  }

  return buffer.toString();
}

/// Formats a [double] like JavaScript `String(x)`.
///
/// `double.toString` already writes the shortest round-trip digits with
/// JavaScript's notation rules (plain when `1e-6 <= |x| < 1e21`, otherwise
/// `1e+21` / `1e-7`), but on the VM it adds `.0` to whole numbers and keeps
/// the sign of `-0.0`. JavaScript writes `2` and `0`.
@internal
String formatDouble(final double value) {
  if (value == 0) return '0';
  final String text = value.toString();
  return text.endsWith('.0') ? text.substring(0, text.length - 2) : text;
}

/// Stringifies a scalar or key like JavaScript `String(x)`: doubles via
/// [formatDouble], anything else via `toString()`.
@internal
String toJsString(final Object? value) =>
    value is double ? formatDouble(value) : value.toString();

/// The bytes of [buffer] as text in [charset], which is `utf8` or `latin1`.
///
/// UTF-8 is read like Node's `Buffer.toString('utf8')`: a malformed sequence is
/// replaced, where strict decoding would throw, and a leading byte order mark is
/// kept.
@internal
String bytesToString(final ByteBuffer buffer, final Encoding charset) {
  final Uint8List bytes = buffer.asUint8List();
  if (charset != utf8) return latin1.decode(bytes);
  // `utf8.decode` drops a leading mark, but not one that follows an `_`.
  return bytes.length > 2 &&
          bytes[0] == 0xEF &&
          bytes[1] == 0xBB &&
          bytes[2] == 0xBF
      ? utf8.decode([0x5F, ...bytes], allowMalformed: true).substring(1)
      : utf8.decode(bytes, allowMalformed: true);
}

/// Percent-encodes a **scalar** value into a query-safe token.
///
/// - Returns `''` for container/sentinel types (Map/Iterable/Symbol/Record/Future/Undefined).
/// - Accepts `ByteBuffer` (decoded using `charset`) and any other scalar via
///   `toString()`; doubles are written like JavaScript (see [formatDouble]).
/// - Chunks long strings in `_segmentLimit` pieces for throughput.
/// - When `format == Format.rfc1738` and `charset == utf8`, allows `(` and `)` as unreserved.
/// - When `charset == latin1`, encodes per ISO-8859-1 rules (`A-Za-z0-9@*_-./` unreserved,
///   `(` and `)` percent-encoded in every format, and code points beyond Latin-1 as
///   percent-encoded numeric entities `%26%23NNNN%3B`) to match Node’s `qs`.
///
/// Note: Higher-level encoders are responsible for key assembly and joining.
@internal
String encode(
  final dynamic value, {
  final Encoding charset = utf8,
  final Format? format = Format.rfc3986,
}) {
  if (charset != utf8 && charset != latin1) {
    throw ArgumentError.value(
      charset,
      'charset',
      'Invalid charset; only utf8 and latin1 are supported',
    );
  }

  // These values cannot be encoded.
  if (value is Iterable ||
      value is Map ||
      value is Symbol ||
      value is Record ||
      value is Future ||
      value is Undefined) {
    return '';
  }

  final String? str = value is ByteBuffer
      ? bytesToString(value, charset)
      : value == null
          ? null
          : toJsString(value);

  if (str?.isEmpty ?? true) {
    return '';
  }

  if (charset == latin1) return _encodeLatin1(str!);

  final StringBuffer buffer = StringBuffer();
  final String s = str!;
  final int len = s.length;
  if (len <= _segmentLimit) {
    _writeEncodedSegment(s, buffer, format);
  } else {
    int j = 0;
    while (j < len) {
      int end = j + _segmentLimit;
      if (end > len) end = len;
      // Avoid splitting a UTF-16 surrogate pair across segment boundary.
      if (end < len) {
        final int last = s.codeUnitAt(end - 1);
        if (last >= 0xD800 && last <= 0xDBFF) {
          // Keep the high surrogate with its low surrogate in the next segment.
          end--;
        }
      }
      _writeEncodedSegment(s.substring(j, end), buffer, format);
      // Advance to the adjusted end.
      j = end;
    }
  }

  return buffer.toString();
}

/// Percent-encodes [s] for ISO-8859-1, as Node qs does: `A-Za-z0-9@*_-./`
/// stay as they are, other Latin-1 characters become `%XX`, and everything
/// beyond Latin-1 becomes a numeric entity (`&#NNNN;`, itself percent-encoded
/// as `%26%23NNNN%3B`).
///
/// Browsers write one entity per code point, so a surrogate pair is one
/// entity and a lone surrogate (not a character) is `U+FFFD`. `+` is
/// `%2B` (it would otherwise decode back to a space), and `(` / `)` are
/// percent-encoded in every format, matching Node `qs` `6.17.2`.
String _encodeLatin1(final String s) {
  final StringBuffer buffer = StringBuffer();
  final int len = s.length;
  for (int i = 0; i < len; ++i) {
    int c = s.codeUnitAt(i);
    if ((c >= 0x30 && c <= 0x39) || // 0-9
        (c >= 0x41 && c <= 0x5A) || // A-Z
        (c >= 0x61 && c <= 0x7A) || // a-z
        c == 0x40 || // @
        c == 0x2A || // *
        c == 0x5F || // _
        c == 0x2D || // -
        c == 0x2E || // .
        c == 0x2F) {
      // /
      buffer.writeCharCode(c);
    } else if (c < 256) {
      buffer.write(hexTable[c]);
    } else {
      if (c >= 0xD800 && c <= 0xDBFF && i + 1 < len) {
        final int low = s.codeUnitAt(i + 1);
        if (low >= 0xDC00 && low <= 0xDFFF) {
          c = 0x10000 + (((c & 0x3FF) << 10) | (low & 0x3FF));
          i++;
        }
      }
      if (c >= 0xD800 && c <= 0xDFFF) c = 0xFFFD; // lone surrogate
      buffer
        ..write('%26%23')
        ..write(c)
        ..write('%3B');
    }
  }
  return buffer.toString();
}

void _writeEncodedSegment(
  final String segment,
  final StringBuffer buffer,
  final Format? format,
) {
  for (int i = 0; i < segment.length; ++i) {
    int c = segment.codeUnitAt(i);

    switch (c) {
      case 0x2D: // -
      case 0x2E: // .
      case 0x5F: // _
      case 0x7E when format != Format.whatwg: // ~
      case int v when v >= 0x30 && v <= 0x39: // 0-9
      case int v when v >= 0x41 && v <= 0x5A: // A-Z
      case int v when v >= 0x61 && v <= 0x7A: // a-z
      case int v
          when format == Format.rfc1738 && (v == 0x28 || v == 0x29): // ( )
      case 0x2A when format == Format.whatwg: // *
        buffer.writeCharCode(c);
        continue;
      case int v when v < 0x80: // ASCII
        buffer.write(hexTable[v]);
        continue;
      case int v when v < 0x800: // 2 bytes
        buffer.writeAll([
          hexTable[0xC0 | (v >> 6)],
          hexTable[0x80 | (v & 0x3F)],
        ]);
        continue;
      case int v
          when v < 0xD800 || v >= 0xE000: // 3 bytes (BMP, non-surrogates)
        buffer.writeAll([
          hexTable[0xE0 | (v >> 12)],
          hexTable[0x80 | ((v >> 6) & 0x3F)],
          hexTable[0x80 | (v & 0x3F)],
        ]);
        continue;

      case int v when v >= 0xD800 && v <= 0xDBFF: // high surrogate
        if (i + 1 < segment.length) {
          final int w = segment.codeUnitAt(i + 1);
          if (w >= 0xDC00 && w <= 0xDFFF) {
            final int code = 0x10000 + (((v & 0x3FF) << 10) | (w & 0x3FF));
            buffer.writeAll([
              hexTable[0xF0 | (code >> 18)],
              hexTable[0x80 | ((code >> 12) & 0x3F)],
              hexTable[0x80 | ((code >> 6) & 0x3F)],
              hexTable[0x80 | (code & 0x3F)],
            ]);
            i++; // consume low surrogate
            continue;
          }
        }
        // Lone high surrogate: emit U+FFFD replacement bytes (matching URLSearchParams / TextEncoder).
        buffer.write('%EF%BF%BD');
        continue;

      case int v when v >= 0xDC00 && v <= 0xDFFF: // lone low surrogate
        buffer.write('%EF%BF%BD');
        continue;

      default:
        // Fallback: encode as 3 bytes of the code unit (should not be hit)
        buffer.writeAll([
          hexTable[0xE0 | (c >> 12)],
          hexTable[0x80 | ((c >> 6) & 0x3F)],
          hexTable[0x80 | (c & 0x3F)],
        ]);
        continue;
    }
  }
}

/// Fast latin1 percent-decoder
String _decodeLatin1Percent(final String s) {
  final StringBuffer sb = StringBuffer();
  for (int i = 0; i < s.length; i++) {
    final int ch = s.codeUnitAt(i);
    if (ch == 0x25 /* % */ && i + 2 < s.length) {
      final int h1 = _hexVal(s.codeUnitAt(i + 1));
      final int h2 = _hexVal(s.codeUnitAt(i + 2));
      if (h1 >= 0 && h2 >= 0) {
        sb.writeCharCode((h1 << 4) | h2);
        i += 2;
        continue;
      }
    }
    sb.writeCharCode(ch);
  }
  return sb.toString();
}

/// Returns the numeric value of a hex digit character code, or -1 if invalid.
int _hexVal(final int cu) {
  if (cu >= 0x30 && cu <= 0x39) return cu - 0x30; // '0'..'9'
  if (cu >= 0x41 && cu <= 0x46) return cu - 0x41 + 10; // 'A'..'F'
  if (cu >= 0x61 && cu <= 0x66) return cu - 0x61 + 10; // 'a'..'f'
  return -1;
}

/// Decodes a percent-encoded token back to a scalar string.
///
/// - Treats `'+'` as space before decoding (URL form semantics).
/// - UTF‑8 path decodes as JavaScript's `decodeURIComponent` does, keeping
///   literal non-ASCII characters; if an escape is malformed, the original
///   string (with `'+'` → space) is returned.
/// - latin1 path replaces `%XX` sequences via [unescape]; failures fall back
///   to returning the input unchanged (after `'+'` handling).
///
/// Returns `null` if `str` is `null`.
@internal
String? decode(final String? str, {final Encoding? charset = utf8}) {
  if (str == null) return null;

  final bool hasPlus = str.contains('+');
  final bool hasPercent = str.contains('%');
  if (!hasPlus && !hasPercent) return str;

  final String strWithoutPlus = hasPlus ? str.replaceAll('+', ' ') : str;
  if (charset == latin1) {
    if (!hasPercent) return strWithoutPlus;
    try {
      return _decodeLatin1Percent(strWithoutPlus);
    } catch (_) {
      return strWithoutPlus;
    }
  }

  if (!hasPercent) return strWithoutPlus;

  try {
    return _startsWithEscapedByteOrderMark(strWithoutPlus)
        ? _decodeKeepingByteOrderMark(strWithoutPlus)
        : Uri.decodeComponent(strWithoutPlus);
  } catch (_) {
    return _decodeAroundNonAscii(strWithoutPlus) ?? strWithoutPlus;
  }
}

/// `Uri.decodeComponent` rejects literal non-ASCII characters, so this decodes
/// the ASCII runs between them. An escaped UTF-8 sequence cannot continue
/// across such a character. Returns `null` if [s] is all ASCII or one of its
/// escapes is malformed.
///
/// No `RegExp` here: compiled ahead of time, it is interpreted and much slower.
String? _decodeAroundNonAscii(final String s) {
  final StringBuffer buffer = StringBuffer();
  int start = 0; // of the ASCII run being read
  try {
    for (int i = 0; i < s.length; i++) {
      final int unit = s.codeUnitAt(i);
      if (unit < 0x80) continue;
      if (i > start) {
        buffer.write(_decodeKeepingByteOrderMark(s.substring(start, i)));
      }
      buffer.writeCharCode(unit);
      start = i + 1;
    }
    // Nothing but ASCII, so `Uri.decodeComponent` failed on a malformed escape.
    if (start == 0) return null;
    if (start < s.length) {
      buffer.write(_decodeKeepingByteOrderMark(s.substring(start)));
    }
  } catch (_) {
    return null;
  }
  return buffer.toString();
}

/// `Uri.decodeComponent`, keeping an escaped U+FEFF at the start of [s], which
/// it would otherwise drop as a byte order mark. The "_" moves it off the start.
String _decodeKeepingByteOrderMark(final String s) =>
    Uri.decodeComponent('_$s').substring(1);

/// Whether [s] starts with an escaped U+FEFF. The first three characters are
/// compared on their own, so that other text does not pay for a substring.
bool _startsWithEscapedByteOrderMark(final String s) =>
    s.length >= 9 &&
    s.codeUnitAt(0) == 0x25 /* '%' */ &&
    (s.codeUnitAt(1) | 0x20) == 0x65 /* 'e' */ &&
    (s.codeUnitAt(2) | 0x20) == 0x66 /* 'f' */ &&
    s.substring(0, 9).toUpperCase() == '%EF%BB%BF';

/// Returns `true` if `val` is a scalar we should encode as-is.
///
/// Scalars include: `num`, `BigInt`, `bool`, `Enum`, `DateTime`, `Duration`,
/// `String` (optionally empty handling via `skipNulls`), and `Uri`.
/// Containers (`Iterable`, `Map`) and special cases (`Symbol`, `Record`,
/// `Future`, [Undefined]) return `false`.
///
/// When `skipNulls == true`, empty strings and empty `Uri.toString()` return `false`.
@internal
bool isNonNullishPrimitive(
  final dynamic val, [
  final bool skipNulls = false,
]) {
  if (val is String) {
    return skipNulls ? val.isNotEmpty : true;
  }

  if (val is num ||
      val is BigInt ||
      val is bool ||
      val is Enum ||
      val is DateTime ||
      val is Duration) {
    return true;
  }

  if (val is Uri) {
    return skipNulls ? val.toString().isNotEmpty : true;
  }

  if (val is Object) {
    if (val is Iterable ||
        val is Map ||
        val is Symbol ||
        val is Record ||
        val is Future ||
        val is Undefined) {
      return false;
    }
    return true;
  }

  return false;
}

/// Generic emptiness predicate for values handled by the encoder.
///
/// Treats `null`, [Undefined], empty strings, empty iterables and empty maps
/// as “empty”.
@internal
bool isEmpty(final dynamic val) =>
    val == null ||
    val is Undefined ||
    (val is String && val.isEmpty) ||
    (val is Iterable && val.isEmpty) ||
    (val is Map && val.isEmpty);

/// Decodes decimal numeric HTML entities like `&#169;` into Unicode characters.
///
/// - Only decimal entities are recognized (`&#NNN;`); malformed or partial
///   sequences stay untouched.
/// - Code points above `U+FFFF` become surrogate pairs.
/// - A value above `U+10FFFF` is not a code point and decodes to `U+FFFD`,
///   however many digits it has: digit parsing saturates, so a run of
///   thousands of digits costs one linear scan and no big integers.
/// - A surrogate-half entity decodes to `U+FFFD` unless it is a high half
///   (`&#55357;`) immediately followed by a low half (`&#56832;`): older
///   ISO-8859-1 `stringify` output wrote an astral character as two such
///   entities, and they still combine into that one character.
@internal
String interpretNumericEntities(final String s) {
  final int n = s.length;
  if (n < 4) return s;
  int i = s.indexOf('&#');
  if (i < 0) return s;

  final StringBuffer sb = StringBuffer();
  int copied = 0;
  while (i >= 0) {
    final (int code, int end) = _scanNumericEntity(s, i);
    if (end < 0) {
      // Not a well-formed entity: keep the literal '&' and look further.
      i = s.indexOf('&#', i + 1);
      continue;
    }
    sb.write(s.substring(copied, i));
    int next = end;
    if (code > 0x10FFFF) {
      sb.writeCharCode(0xFFFD);
    } else if (code >= 0xD800 && code <= 0xDFFF) {
      bool paired = false;
      if (code <= 0xDBFF) {
        final (int low, int lowEnd) = _scanNumericEntity(s, end);
        if (lowEnd >= 0 && low >= 0xDC00 && low <= 0xDFFF) {
          sb
            ..writeCharCode(code)
            ..writeCharCode(low);
          next = lowEnd;
          paired = true;
        }
      }
      if (!paired) sb.writeCharCode(0xFFFD);
    } else {
      // `StringBuffer.writeCharCode` writes a surrogate pair for `> 0xFFFF`.
      sb.writeCharCode(code);
    }
    copied = next;
    i = next < n ? s.indexOf('&#', next) : -1;
  }
  sb.write(s.substring(copied));
  return sb.toString();
}

/// Scans a decimal entity `&#digits;` starting at [start].
///
/// Returns `(codePoint, endExclusive)`, with the value saturated at
/// `0x110000` (anything above `U+10FFFF`), or `(0, -1)` when there is no
/// well-formed entity at [start].
(int, int) _scanNumericEntity(final String s, final int start) {
  final int n = s.length;
  if (start + 3 >= n ||
      s.codeUnitAt(start) != 0x26 /* & */ ||
      s.codeUnitAt(start + 1) != 0x23 /* # */) {
    return (0, -1);
  }
  int j = start + 2;
  int code = 0;
  while (j < n) {
    final int cu = s.codeUnitAt(j);
    if (cu < 0x30 || cu > 0x39) break; // 0..9
    if (code <= 0x10FFFF) {
      code = code * 10 + (cu - 0x30);
      if (code > 0x10FFFF) code = 0x110000;
    }
    j++;
  }
  if (j == start + 2 || j >= n || s.codeUnitAt(j) != 0x3B /* ; */) {
    return (0, -1);
  }
  return (code, j + 1);
}
