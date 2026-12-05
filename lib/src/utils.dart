// ignore_for_file: deprecated_member_use_from_same_package

import 'dart:collection' show SplayTreeMap, HashSet;
import 'dart:convert' show latin1, utf8, Encoding;
import 'dart:typed_data' show ByteBuffer;

import 'package:meta/meta.dart' show internal, visibleForTesting;
import 'package:qs_dart/src/enums/format.dart';
import 'package:qs_dart/src/enums/merge_phase.dart';
import 'package:qs_dart/src/extensions/extensions.dart';
import 'package:qs_dart/src/models/decode_options.dart';
import 'package:qs_dart/src/models/merge_frame.dart';
import 'package:qs_dart/src/models/undefined.dart';

part 'constants/hex_table.dart';

/// Internal utilities and helpers used by the library.
///
/// This class gathers low-level building blocks used by the public
/// encoder/decoder. A few important notes about behavior:
///
/// - Unless explicitly stated, functions here are **pure** (no side effects).
///   The notable exception is [compact], which **mutates** the provided
///   map/list graph in place to remove `Undefined` markers.
/// - [encode] and [decode] here operate on **scalar tokens** only; traversal
///   and joining of keys/values is handled at a higher level.
/// - Several functions accept/return `dynamic` for performance and to match
///   the permissive behavior of the original Node.js `qs` implementation.
@internal
final class Utils {
  static const int _segmentLimit = 1024;

  /// Tracks array-overflow objects (from listLimit) without mutating user data.
  static final Expando<int> _overflowIndex = Expando<int>('qsOverflowIndex');

  /// Marks a map as an overflow container with the given max index.
  @internal
  static Map<String, dynamic> markOverflow(
    final Map<String, dynamic> obj,
    final int maxIndex,
  ) {
    _overflowIndex[obj] = maxIndex;
    return obj;
  }

  /// Returns `true` if the given object is marked as an overflow container.
  @internal
  static bool isOverflow(final dynamic obj) =>
      obj is Map && _overflowIndex[obj] != null;

  /// Returns the tracked max numeric index for an overflow map, or -1 if absent.
  static int _getOverflowIndex(final Map obj) => _overflowIndex[obj] ?? -1;

  /// Updates the tracked max numeric index for an overflow map.
  static void _setOverflowIndex(final Map obj, final int maxIndex) =>
      _overflowIndex[obj] = maxIndex;

  /// Returns the larger of the current max and the parsed numeric key (if any).
  static int _updateOverflowMax(final int current, final String key) {
    final int? parsed = int.tryParse(key);
    if (parsed == null || parsed < 0) {
      return current;
    }
    return parsed > current ? parsed : current;
  }

  @internal
  static Never throwListLimitExceeded(final int listLimit) => throw RangeError(
        listLimit < 0
            ? 'List parsing is disabled (listLimit < 0).'
            : 'List limit exceeded. Only $listLimit '
                'element${listLimit == 1 ? '' : 's'} allowed in a list.',
      );

  static dynamic _enforceListLimit(
    final List<dynamic> result,
    final DecodeOptions? options,
  ) {
    if (options == null || result.length <= options.listLimit) {
      return result;
    }
    if (options.throwOnLimitExceeded) {
      throwListLimitExceeded(options.listLimit);
    }
    return markOverflow(createIndexMap(result), result.length - 1);
  }

  /// Deeply merges `source` into `target` while preserving insertion order
  /// and list semantics used by `qs`.
  ///
  /// Rules of thumb:
  /// - If `source == null`, returns `target` unchanged.
  /// - When **both** sides are maps, keys are stringified and values are merged
  ///   recursively.
  /// - When `target` is an **Iterable** and `source` is **not** a map:
  ///   - If either side is a list/set of maps, items are merged **by index**.
  ///   - Otherwise values are **appended** (keeping iteration order).
  ///   - Presence of [Undefined] acts like a hole; if `options.parseLists == false`
  ///     and any `Undefined` remain after merging, the result is normalized to
  ///     a map with string indices (`"0"`, `"1"`, …) to force object-shape.
  /// - When `target` is a **map** and `source` is an **Iterable**, the iterable
  ///   is promoted to an object using string indices and merged in.
  /// - If neither side is a map/iterable, the two values are wrapped into a
  ///   two-element list `[target, source]`.
  ///
  /// Ordering guarantees:
  /// - Uses `SplayTreeMap` for temporary index maps to keep keys predictable.
  ///
  /// This mirrors the behavior of the original Node.js `qs` merge routine,
  /// including treatment of `Undefined` sentinels.
  static dynamic merge(
    final dynamic target,
    final dynamic source, [
    final DecodeOptions? options = const DecodeOptions(),
  ]) {
    late dynamic result;
    final List<MergeFrame> stack = [
      MergeFrame(
        target: target,
        source: source,
        options: options,
        onResult: (final dynamic value) => result = value,
      ),
    ];

    while (stack.isNotEmpty) {
      final MergeFrame frame = stack.last;

      if (frame.phase == MergePhase.start) {
        final dynamic currentTarget = frame.target;
        final dynamic currentSource = frame.source;

        if (_isFalsyMergeSource(currentSource)) {
          stack.removeLast();
          frame.onResult(currentTarget);
          continue;
        }

        if (currentSource is! Map) {
          if (currentTarget is Iterable) {
            final bool sourceIsIterable = currentSource is Iterable;
            bool hasHoles = false;
            bool targetMaps = true;
            bool targetHasMap = false;
            for (final el in currentTarget) {
              if (el is Undefined) {
                hasHoles = true;
                continue;
              }
              if (el is Map) {
                targetHasMap = true;
                continue;
              }
              targetMaps = false;
            }

            bool sourceMaps = false;
            bool sourceHasMap = false;
            if (sourceIsIterable) {
              sourceMaps = true;
              for (final dynamic el in currentSource) {
                if (el is Undefined) {
                  continue;
                }
                if (el is Map) {
                  sourceHasMap = true;
                  continue;
                }
                sourceMaps = false;
              }
            }

            final bool canMergeMapLists =
                sourceIsIterable && targetMaps && sourceMaps;
            final bool hasAnyMap = targetHasMap || sourceHasMap;

            if (hasHoles && !(canMergeMapLists && hasAnyMap)) {
              final SplayTreeMap<int, dynamic> indexedTarget =
                  _toIndexedTreeMap(currentTarget);

              if (sourceIsIterable) {
                for (final (int i, dynamic item) in currentSource.indexed) {
                  if (item is! Undefined) {
                    indexedTarget[i] = item;
                  }
                }
              } else {
                indexedTarget[indexedTarget.length] = currentSource;
              }

              if (frame.options?.parseLists == false &&
                  indexedTarget.values.any((final el) => el is Undefined)) {
                final Map<String, dynamic> normalized = {
                  for (final MapEntry<int, dynamic> entry
                      in indexedTarget.entries)
                    if (entry.value is! Undefined)
                      entry.key.toString(): entry.value,
                };
                stack.removeLast();
                frame.onResult(normalized);
                continue;
              }

              stack.removeLast();
              frame.onResult(currentTarget is Set
                  ? indexedTarget.values.toSet()
                  : _enforceListLimit(
                      indexedTarget.values.toList(),
                      frame.options,
                    ));
              continue;
            }

            if (sourceIsIterable) {
              if (canMergeMapLists && hasAnyMap) {
                frame.indexedTarget = _toIndexedTreeMap(currentTarget);
                frame.sourceList = currentSource is List
                    ? currentSource
                    : currentSource.toList(growable: false);
                frame.targetIsSet = currentTarget is Set;
                frame.listIndex = 0;
                frame.phase = MergePhase.listIter;
                continue;
              }

              stack.removeLast();
              frame.onResult(currentTarget is Set
                  ? (Set.of(currentTarget)
                    ..addAll(currentSource.whereNotType<Undefined>()))
                  : _enforceListLimit(
                      List.of(currentTarget)
                        ..addAll(currentSource.whereNotType<Undefined>()),
                      frame.options,
                    ));
              continue;
            }

            if (currentTarget is List) {
              final List<dynamic> merged = List<dynamic>.of(currentTarget)
                ..add(currentSource);
              stack.removeLast();
              frame.onResult(_enforceListLimit(merged, frame.options));
              continue;
            }
            if (currentTarget is Set) {
              final Set<dynamic> merged = Set<dynamic>.of(currentTarget)
                ..add(currentSource);
              stack.removeLast();
              frame.onResult(merged);
              continue;
            }
            stack.removeLast();
            frame.onResult([currentTarget, currentSource]);
            continue;
          } else if (currentTarget is Map) {
            if (currentSource is Iterable) {
              final Map<String, dynamic> sourceMap = {
                for (final (int i, dynamic item) in currentSource.indexed)
                  if (item is! Undefined) i.toString(): item,
              };
              frame.source = sourceMap;
              frame.phase = MergePhase.start;
              continue;
            }
            if (isOverflow(currentTarget)) {
              final int newIndex = _getOverflowIndex(currentTarget) + 1;
              currentTarget[newIndex.toString()] = currentSource;
              _setOverflowIndex(currentTarget, newIndex);
              stack.removeLast();
              frame.onResult(currentTarget);
              continue;
            }
            if (frame.options?.strictMerge ?? true) {
              stack.removeLast();
              frame.onResult([currentTarget, currentSource]);
              continue;
            }
            final String? key = _legacyScalarMergeKey(currentSource);
            if (key == null || _isProtectedObjectKey(key)) {
              stack.removeLast();
              frame.onResult(currentTarget);
              continue;
            }
            final Map<String, dynamic> mergeTarget = {
              for (final MapEntry entry in currentTarget.entries)
                entry.key.toString(): entry.value,
            };
            mergeTarget[key] = true;
            stack.removeLast();
            frame.onResult(mergeTarget);
            continue;
          } else {
            if (currentTarget is! Iterable && currentSource is Iterable) {
              final List<dynamic> merged = [
                currentTarget,
                ...currentSource.whereNotType<Undefined>(),
              ];
              stack.removeLast();
              frame.onResult(_enforceListLimit(merged, frame.options));
              continue;
            }
            stack.removeLast();
            frame.onResult([currentTarget, currentSource]);
            continue;
          }
        }

        if (currentTarget == null || currentTarget is! Map) {
          if (currentTarget is Iterable) {
            final Map<String, dynamic> mergeTarget = {
              for (final (int i, dynamic item) in currentTarget.indexed)
                if (item is! Undefined) i.toString(): item,
            };
            frame.mergeTarget = mergeTarget;
            frame.mapIterator = currentSource.entries.iterator;
            frame.overflowMax = isOverflow(currentSource)
                ? _getOverflowIndex(currentSource)
                : null;
            frame.phase = MergePhase.mapIter;
            continue;
          }

          if (isOverflow(currentSource)) {
            final int sourceMax = _getOverflowIndex(currentSource);
            final Map<String, dynamic> resultMap = {
              if (currentTarget != null) '0': currentTarget,
            };
            for (final MapEntry entry in currentSource.entries) {
              final String key = entry.key.toString();
              final int? oldIndex = int.tryParse(key);
              if (oldIndex == null) {
                resultMap[key] = entry.value;
              } else {
                resultMap[(oldIndex + 1).toString()] = entry.value;
              }
            }
            stack.removeLast();
            frame.onResult(markOverflow(resultMap, sourceMax + 1));
            continue;
          }

          stack.removeLast();
          final List<dynamic> combined = [
            if (currentTarget is Iterable)
              ...currentTarget.whereNotType<Undefined>()
            else if (currentTarget != null)
              currentTarget,
            if (currentSource is Iterable)
              ...(currentSource as Iterable).whereNotType<Undefined>()
            else
              currentSource,
          ];
          frame.onResult(_enforceListLimit(combined, frame.options));
          continue;
        }

        final bool targetOverflow = isOverflow(currentTarget);
        final bool sourceOverflow = isOverflow(currentSource);
        final int? overflowMax = targetOverflow
            ? _getOverflowIndex(currentTarget)
            : sourceOverflow
                ? _getOverflowIndex(currentSource)
                : null;

        final Map<String, dynamic> mergeTarget =
            currentTarget is Iterable && currentSource is! Iterable
                ? {
                    for (final (int i, dynamic item)
                        in (currentTarget as Iterable).indexed)
                      if (item is! Undefined) i.toString(): item,
                  }
                : {
                    for (final MapEntry entry in currentTarget.entries)
                      entry.key.toString(): entry.value,
                  };

        frame.mergeTarget = mergeTarget;
        frame.mapIterator = currentSource.entries.iterator;
        frame.overflowMax = overflowMax;
        frame.phase = MergePhase.mapIter;
        continue;
      }

      if (frame.phase == MergePhase.mapIter) {
        if (frame.mapIterator!.moveNext()) {
          final MapEntry entry = frame.mapIterator!.current;
          final String key = entry.key.toString();

          if (frame.overflowMax != null) {
            frame.overflowMax = _updateOverflowMax(frame.overflowMax!, key);
          }

          if (frame.mergeTarget!.containsKey(key)) {
            final dynamic childTarget = frame.mergeTarget![key];
            stack.add(
              MergeFrame(
                target: childTarget,
                source: entry.value,
                options: frame.options,
                onResult: (dynamic value) {
                  frame.mergeTarget![key] = value;
                },
              ),
            );
            continue;
          }

          frame.mergeTarget![key] = entry.value;
          continue;
        }

        if (frame.overflowMax != null) {
          markOverflow(frame.mergeTarget!, frame.overflowMax!);
        }

        stack.removeLast();
        frame.onResult(frame.mergeTarget!);
        continue;
      }

      if (frame.phase != MergePhase.listIter) {
        throw StateError('Invalid merge phase: ${frame.phase}');
      }

      if (frame.listIndex >= frame.sourceList!.length) {
        if (frame.options?.parseLists == false &&
            frame.indexedTarget!.values.any((final el) => el is Undefined)) {
          final Map<String, dynamic> normalized = {
            for (final MapEntry<int, dynamic> entry
                in frame.indexedTarget!.entries)
              if (entry.value is! Undefined) entry.key.toString(): entry.value,
          };
          stack.removeLast();
          frame.onResult(normalized);
          continue;
        }
        final resultList = frame.targetIsSet
            ? frame.indexedTarget!.values.toSet()
            : _enforceListLimit(
                frame.indexedTarget!.values.toList(),
                frame.options,
              );
        stack.removeLast();
        frame.onResult(resultList);
        continue;
      }

      final int idx = frame.listIndex++;
      final dynamic item = frame.sourceList![idx];

      if (frame.indexedTarget!.containsKey(idx)) {
        final dynamic childTarget = frame.indexedTarget![idx];
        if (childTarget is Undefined) {
          if (item is! Undefined) {
            frame.indexedTarget![idx] = item;
          }
          continue;
        }
        if (item is Undefined) {
          continue;
        }
        stack.add(
          MergeFrame(
            target: childTarget,
            source: item,
            options: frame.options,
            onResult: (dynamic value) {
              frame.indexedTarget![idx] = value;
            },
          ),
        );
        continue;
      }

      frame.indexedTarget![idx] = item;
    }

    return result;
  }

  /// Converts an iterable to a zero-indexed [SplayTreeMap].
  static SplayTreeMap<int, dynamic> _toIndexedTreeMap(final Iterable iterable) {
    final SplayTreeMap<int, dynamic> map = SplayTreeMap<int, dynamic>();
    int i = 0;
    for (final v in iterable) {
      map[i++] = v;
    }
    return map;
  }

  /// Dart representation of JavaScript’s deprecated `escape` function.
  ///
  /// See MDN: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/escape
  ///
  /// - Kept only for RFC1738/latin1 compatibility paths.
  /// - Prefer `Uri.encodeComponent`; this helper is used internally when
  ///   `charset == latin1` to mirror legacy behavior.
  @internal
  @visibleForTesting
  @Deprecated('Use Uri.encodeComponent instead')
  static String escape(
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
  @visibleForTesting
  @Deprecated('Use Uri.decodeComponent instead')
  static String unescape(final String str) {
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

  /// Percent-encodes a **scalar** value into a query-safe token.
  ///
  /// - Returns `''` for container/sentinel types (Map/Iterable/Symbol/Record/Future/Undefined).
  /// - Accepts `ByteBuffer` (decoded using `charset`) and any other scalar via `toString()`.
  /// - Chunks long strings in `_segmentLimit` pieces for throughput.
  /// - When `format == Format.rfc1738`, allows `(` and `)` as unreserved.
  /// - When `charset == latin1`, falls back to [escape] and converts JavaScript
  ///   `%uXXXX` sequences into percent-encoded numeric entities
  ///   (`%26%23NNNN%3B`, i.e. `&#NNNN;`) to match Node’s `qs`.
  ///
  /// Note: Higher-level encoders are responsible for key assembly and joining.
  static String encode(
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
        ? (charset == utf8
            // Match Node Buffer.toString('utf8'): replace malformed sequences.
            // Strict decoding would throw and break Node qs parity for raw byte buffers.
            ? utf8.decode(value.asUint8List(), allowMalformed: true)
            : latin1.decode(value.asUint8List()))
        : value?.toString();

    if (str?.isEmpty ?? true) {
      return '';
    }

    if (charset == latin1) {
      // `escape` leaves `+` untouched, but a literal `+` is decoded back to a
      // space, so percent-encode `+` as `%2B` to round-trip (matching utf8).
      return Utils.escape(str!, format: format)
          .replaceAllMapped(
            RegExp(r'%u[0-9a-f]{4}', caseSensitive: false),
            (final Match match) =>
                '%26%23${int.parse(match.group(0)!.substring(2), radix: 16)}%3B',
          )
          .replaceAll('+', '%2B');
    }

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

  static void _writeEncodedSegment(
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
  static String _decodeLatin1Percent(final String s) {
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
  static int _hexVal(final int cu) {
    if (cu >= 0x30 && cu <= 0x39) return cu - 0x30; // '0'..'9'
    if (cu >= 0x41 && cu <= 0x46) return cu - 0x41 + 10; // 'A'..'F'
    if (cu >= 0x61 && cu <= 0x66) return cu - 0x61 + 10; // 'a'..'f'
    return -1;
  }

  /// Decodes a percent-encoded token back to a scalar string.
  ///
  /// - Treats `'+'` as space before decoding (URL form semantics).
  /// - UTF‑8 path uses `Uri.decodeComponent`; on parse errors the original
  ///   string (with `'+'` → space) is returned.
  /// - latin1 path replaces `%XX` sequences via [unescape]; failures fall back
  ///   to returning the input unchanged (after `'+'` handling).
  ///
  /// Returns `null` if `str` is `null`.
  static String? decode(final String? str, {final Encoding? charset = utf8}) {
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
      return Uri.decodeComponent(strWithoutPlus);
    } catch (_) {
      return strWithoutPlus;
    }
  }

  /// Removes [Undefined] markers from maps/lists **in place**.
  ///
  /// - Traverses iteratively with an **identity-based** visited set to tolerate
  ///   cycles without recursion.
  /// - Preserves insertion order of `Map`/`List`.
  /// - Safe for decode results (decode builds a fresh structure), but be careful
  ///   when calling with shared objects because this mutates them.
  ///
  /// Returns the same `root` instance for chaining.
  static Map<String, dynamic> compact(final Map<String, dynamic> root) {
    final List<Object> stack = [root];

    // Identity-based visited set: ensures each concrete object is processed once
    final HashSet visited = HashSet.identity()..add(root);

    while (stack.isNotEmpty) {
      final Object node = stack.removeLast();

      if (node is Map) {
        for (final key in List<String>.from(node.keys)) {
          final value = node[key];
          switch (value) {
            case Undefined():
              node.remove(key);
            case Map() || List() when visited.add(value):
              stack.add(value);
            default:
              break;
          }
        }
      } else if (node is List) {
        for (int i = node.length - 1; i >= 0; i--) {
          final v = node[i];
          switch (v) {
            case Undefined():
              node.removeAt(i);
            case Map() || List() when visited.add(v):
              stack.add(v);
            default:
              break;
          }
        }
      }
    }

    return root;
  }

  /// Concatenates two values, spreading iterables.
  ///
  /// When [listLimit] is provided and exceeded, returns a map with string keys.
  /// When [throwOnLimitExceeded] is true, throws instead of returning an
  /// overflow map.
  ///
  /// **Note:** If [a] is already an overflow object, this method mutates [a]
  /// in place by appending entries from [b], unless strict limit enforcement
  /// throws first.
  ///
  /// Examples:
  /// ```dart
  /// combine([1,2], 3); // [1,2,3]
  /// combine('a', ['b','c']); // ['a','b','c']
  /// ```
  static dynamic combine(
    final dynamic a,
    final dynamic b, {
    final int? listLimit,
    final bool throwOnLimitExceeded = false,
  }) {
    if (isOverflow(a)) {
      if (throwOnLimitExceeded && listLimit != null) {
        throwListLimitExceeded(listLimit);
      }
      int newIndex = _getOverflowIndex(a);
      if (b is Iterable) {
        for (final dynamic item in b) {
          newIndex++;
          a[newIndex.toString()] = item;
        }
      } else {
        newIndex++;
        a[newIndex.toString()] = b;
      }
      _setOverflowIndex(a, newIndex);
      return a;
    }

    final List<dynamic> result = <dynamic>[
      if (a is Iterable) ...a else a,
      if (b is Iterable) ...b else b,
    ];

    if (listLimit != null && result.length > listLimit) {
      if (throwOnLimitExceeded) {
        throwListLimitExceeded(listLimit);
      }
      final Map<String, dynamic> overflow = createIndexMap(result);
      return markOverflow(overflow, result.length - 1);
    }

    return result;
  }

  /// Applies `fn` to a scalar or maps it over an iterable, returning the result.
  ///
  /// Handy when a caller may pass a single value or a collection.
  static dynamic apply<T>(dynamic val, final T Function(T) fn) =>
      val is Iterable ? val.map((item) => fn(item)) : fn(val);

  static bool _isFalsyMergeSource(final dynamic source) =>
      source == null ||
      source is Undefined ||
      source == false ||
      source == '' ||
      source == 0 ||
      source == BigInt.zero ||
      source is double && source.isNaN;

  static String? _legacyScalarMergeKey(final dynamic source) {
    if (_isFalsyMergeSource(source)) return null;
    return switch (source) {
      String value => value,
      num value => value.toString(),
      BigInt value => value.toString(),
      bool value => value.toString(),
      Enum value => value.name,
      _ => null,
    };
  }

  static bool _isProtectedObjectKey(final String key) => const <String>{
        '__defineGetter__',
        '__defineSetter__',
        '__lookupGetter__',
        '__lookupSetter__',
        '__proto__',
        'constructor',
        'hasOwnProperty',
        'isPrototypeOf',
        'propertyIsEnumerable',
        'toLocaleString',
        'toString',
        'valueOf',
      }.contains(key);

  /// Returns `true` if `val` is a scalar we should encode as-is.
  ///
  /// Scalars include: `num`, `BigInt`, `bool`, `Enum`, `DateTime`, `Duration`,
  /// `String` (optionally empty handling via `skipNulls`), and `Uri`.
  /// Containers (`Iterable`, `Map`) and special cases (`Symbol`, `Record`,
  /// `Future`, [Undefined]) return `false`.
  ///
  /// When `skipNulls == true`, empty strings and empty `Uri.toString()` return `false`.
  static bool isNonNullishPrimitive(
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
  static bool isEmpty(final dynamic val) =>
      val == null ||
      val is Undefined ||
      (val is String && val.isEmpty) ||
      (val is Iterable && val.isEmpty) ||
      (val is Map && val.isEmpty);

  /// Decodes numeric HTML entities like `&#169;` into Unicode characters.
  ///
  /// - Only decimal entities are recognized.
  /// - Gracefully leaves malformed/partial sequences untouched.
  /// - Produces surrogate pairs for code points &gt; `0xFFFF`.
  static String interpretNumericEntities(final String s) {
    if (s.length < 4) return s;
    if (!s.contains('&#')) return s;
    final StringBuffer sb = StringBuffer();
    int i = 0;
    while (i < s.length) {
      final int ch = s.codeUnitAt(i);
      if (ch == 0x26 /* & */ &&
          i + 2 < s.length &&
          s.codeUnitAt(i + 1) == 0x23 /* # */) {
        int j = i + 2;
        if (j < s.length) {
          int code = 0;
          bool overflow = false;
          final int start = j;
          while (j < s.length) {
            final int cu = s.codeUnitAt(j);
            if (cu < 0x30 || cu > 0x39) break; // 0..9
            if (!overflow) {
              code = code * 10 + (cu - 0x30);
              if (code > 0x10FFFF) {
                overflow = true;
              }
            }
            j++;
          }
          if (j < s.length &&
              s.codeUnitAt(j) == 0x3B /* ; */ &&
              j > start &&
              !overflow) {
            if (code <= 0xFFFF) {
              sb.writeCharCode(code);
            } else {
              final v = code - 0x10000;
              sb.writeCharCode(0xD800 | (v >> 10)); // high surrogate
              sb.writeCharCode(0xDC00 | (v & 0x3FF)); // low surrogate
            }
            i = j + 1;
            continue;
          }
        }
        // not a well-formed entity: keep literal '&'
        sb.writeCharCode(0x26);
        i++;
      } else {
        sb.writeCharCode(ch);
        i++;
      }
    }
    return sb.toString();
  }

  /// Create an index-keyed map from an iterable.
  static Map<String, dynamic> createIndexMap(final Iterable it) => it is List
      ? <String, dynamic>{
          for (int i = 0; i < it.length; i++) i.toString(): it[i],
        }
      : <String, dynamic>{
          for (final (int i, dynamic value) in it.indexed) i.toString(): value,
        };
}
