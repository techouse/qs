// ignore_for_file: deprecated_member_use_from_same_package
part of '../qs.dart';

/// Decoder: query-string → nested Dart maps/lists (Node `qs` parity)
///
/// This module mirrors the semantics of the original `qs` (https://github.com/ljharb/qs):
/// - Bracket notation drives structure (e.g. `a[b][0]=1`).
/// - Optional dot-notation can be accepted and normalized to brackets when
///   `DecodeOptions.allowDots` is true (e.g. `a.b` → `a[b]`).
/// - Depth limiting (`depth`) behaves like `qs`: depth=0 disables splitting;
///   `strictDepth=true` throws when nesting exceeds the limit; otherwise the
///   remainder is kept as a single segment.
/// - Charset sentinel (`utf8=`) handling matches `qs`.
/// - Duplicate key handling (`duplicates`) and list parsing (`parseLists`,
///   `allowEmptyLists`, `allowSparseLists`, `listLimit`) follow the reference.
///
/// Implementation notes:
/// - We decode key parts lazily and then "reduce" right-to-left to build the
///   final structure in `_parseObject`.
/// - We never mutate caller-provided containers; fresh maps/lists are allocated for merges.
/// - The implementation aims to match `qs` semantics; comments explain how each phase maps
///   to the reference behavior.

/// Internal decoding surface grouped under the `QS` extension.
///
/// These static helpers are private to the library and orchestrate the
/// string → structure pipeline used by `QS.decode`.
extension _$Decode on QS {
  /// The charset sentinels, lowercased: percent escapes are case-insensitive,
  /// so a sentinel part is compared after lowercasing it.
  static final String _charsetSentinel = Sentinel.charset.encoded.toLowerCase();
  static final String _isoSentinel = Sentinel.iso.encoded.toLowerCase();

  /// Interprets a single scalar value as a list element when the `comma`
  /// option is enabled and a comma is present, and enforces `listLimit`.
  ///
  /// If `throwOnLimitExceeded` is true, exceeding `listLimit` will throw a
  /// `RangeError`; otherwise the caller can decide how to degrade.
  ///
  /// The `currentListLength` is used to guard incremental growth when we are
  /// already building a list for a given key path.
  /// Nested `[]=` comma groups count as one outer element, but their own
  /// elements still obey the strict limit.
  ///
  /// **Negative `listLimit` semantics:** a negative value disables numeric-index parsing
  /// elsewhere (e.g. `[2]` segments become string keys). For comma‑splits specifically:
  /// over-limit values are promoted after value decoding, so all split values are
  /// preserved unless `throwOnLimitExceeded` is `true`.
  static dynamic _parseListValue(
    final dynamic val,
    final DecodeOptions options,
    final int currentListLength,
  ) {
    // Fast-path: split comma-separated scalars into a list when requested.
    if (val is String && val.isNotEmpty && options.comma && val.contains(',')) {
      if (options.throwOnLimitExceeded) {
        int commaCount = 0;
        int commaIndex = val.indexOf(',');
        while (commaIndex >= 0) {
          commaCount++;
          if (commaCount >= options.listLimit) {
            Utils.throwListLimitExceeded(options.listLimit);
          }
          commaIndex = val.indexOf(',', commaIndex + 1);
        }
      }
      return _splitCommaValue(val);
    }

    // Guard incremental growth of an existing list as we parse additional items.
    if (options.throwOnLimitExceeded &&
        currentListLength > 0 &&
        currentListLength >= options.listLimit) {
      Utils.throwListLimitExceeded(options.listLimit);
    }

    return val;
  }

  /// Splits a comma-separated value into parts, respecting an optional `maxParts` limit.
  static List<String> _splitCommaValue(
    final String value, {
    final int? maxParts,
  }) {
    if (maxParts != null && maxParts <= 0) return const <String>[];

    final List<String> parts = <String>[];
    int start = 0;
    while (true) {
      if (maxParts != null && parts.length >= maxParts) break;

      final int comma = value.indexOf(',', start);
      final int end = comma == -1 ? value.length : comma;
      parts.add(value.substring(start, end));

      if (comma == -1) break;
      start = comma + 1;
    }

    return parts;
  }

  /// Splits the input string by the specified delimiter (string or pattern),
  /// collecting only non-empty parts and respecting an optional `maxParts` limit.
  static List<String> _collectNonEmptyParts(
    final String input,
    final Pattern delimiter, {
    final int? maxParts,
  }) =>
      switch (delimiter) {
        String d => _collectNonEmptyStringParts(input, d, maxParts: maxParts),
        _ => _collectNonEmptyPatternParts(input, delimiter, maxParts: maxParts),
      };

  /// Optimized splitter for string delimiters that collects only non-empty
  /// parts and respects `maxParts`.
  static List<String> _collectNonEmptyStringParts(
    final String input,
    final String delimiter, {
    final int? maxParts,
  }) {
    if (delimiter.isEmpty) {
      throw ArgumentError('Delimiter must not be empty.');
    }

    if (maxParts != null && maxParts <= 0) {
      return const <String>[];
    }

    final List<String> parts = <String>[];
    int start = 0;

    while (true) {
      if (maxParts != null && parts.length >= maxParts) break;

      final int next = input.indexOf(delimiter, start);
      final int end = next == -1 ? input.length : next;
      if (end > start) {
        parts.add(input.substring(start, end));
      }

      if (next == -1) break;
      start = next + delimiter.length;
    }

    return parts;
  }

  /// General splitter for pattern delimiters that collects only non-empty parts
  static List<String> _collectNonEmptyPatternParts(
    final String input,
    final Pattern delimiter, {
    final int? maxParts,
  }) {
    if (maxParts != null && maxParts <= 0) {
      return const <String>[];
    }

    final List<String> out = <String>[];
    int start = 0;

    for (final Match match in delimiter.allMatches(input)) {
      final int matchStart = match.start;
      final int matchEnd = match.end;

      if (matchStart < start) continue;

      if (matchStart > start) {
        out.add(input.substring(start, matchStart));
        if (maxParts != null && out.length >= maxParts) return out;
      }

      // Defensive handling for zero-width matches to guarantee forward progress.
      if (matchEnd <= start) {
        if (start >= input.length) break;
        start++;
      } else {
        start = matchEnd;
      }
    }

    if (start < input.length && (maxParts == null || out.length < maxParts)) {
      out.add(input.substring(start));
    }

    return out;
  }

  /// What all of [parts] add to the input size of the merge limit: the length of
  /// each distinct key as it is written, one for each value, and one for each
  /// further item of a comma value. No decoder is called for it.
  static int _querySize(
    final List<String> parts,
    final int skipIndex, {
    required final int Function(int index) splitPosition,
    required final bool comma,
  }) {
    final Set<String> keys = <String>{};
    int size = 0;
    for (int i = 0; i < parts.length; i++) {
      if (i == skipIndex) continue;
      final String part = parts[i];
      final int pos = splitPosition(i);
      if (pos == 0) continue;
      final String key = pos == -1 ? part : part.substring(0, pos);
      if (keys.add(key)) size += key.length;
      size++;
      if (comma && pos != -1) size += ','.allMatches(part, pos + 1).length;
    }
    return size;
  }

  /// Tokenizes the raw query-string into a flat key→value map before any
  /// structural reconstruction. Handles:
  /// - query prefix removal (`?`), and kind‑aware decoding via `DecodeOptions.decodeKey` /
  ///   `DecodeOptions.decodeValue` (by default these percent‑decode)
  /// - charset sentinel detection (`utf8=`) per `qs`
  /// - duplicate key policy (combine/first/last)
  /// - parameter and list limits with optional throwing behavior
  /// - Comma‑split growth honors `throwOnLimitExceeded` (see `_parseListValue`);
  ///   empty‑bracket pushes (`[]=`) are created during structure building in `_parseObject`.
  static Map<String, dynamic> _parseQueryStringValues(
    final String str,
    final DecodeOptions options,
    final Set<Object> copiedContainers,
    final MergeBudget budget,
  ) {
    // 1) Normalize the incoming string (drop `?`, normalize %5B/%5D to brackets).
    //    The raw string is kept: only a literal `]=` may end a key after the
    //    first `=` (see the split-point rule in step 5).
    final String rawStr =
        _stripQueryPrefix(str, ignoreQueryPrefix: options.ignoreQueryPrefix);
    final String cleanStr = _normalizeEncodedBrackets(rawStr);

    // 2) Resolve the parameter limit; `double.infinity` denotes no limit.
    final int? limit = options.parameterLimit == double.infinity
        ? null
        : options.parameterLimit.toInt();

    // `qs` treats non-positive limits as programmer error when enforced.
    if (limit != null && limit <= 0) {
      throw ArgumentError('Parameter limit must be a positive integer.');
    }

    // 3) Split by delimiter once; optionally truncate, optionally throw on overflow.
    final int? takeCount = limit == null
        ? null
        : (options.throwOnLimitExceeded ? limit + 1 : limit);

    final List<String> parts =
        _collectNonEmptyParts(cleanStr, options.delimiter, maxParts: takeCount);

    // Only a literal `]=` still ends the key after the first `=`. Splitting the
    // raw string is deferred to the rare part that needs it.
    List<String>? rawParts;
    bool hasLiteralBracketEquals(final int index) {
      rawParts ??= identical(rawStr, cleanStr)
          ? parts
          : _collectNonEmptyParts(
              rawStr,
              options.delimiter,
              maxParts: takeCount,
            );
      return rawParts!.length != parts.length ||
          rawParts![index].contains(']=');
    }

    if (options.throwOnLimitExceeded && limit != null && parts.length > limit) {
      throw RangeError(
        'Parameter limit exceeded. Only $limit parameter${limit == 1 ? '' : 's'} allowed.',
      );
    }

    // Charset probing (utf8=✓ / utf8=X). Skip the sentinel pair later.
    int skipIndex = -1; // Keep track of where the utf8 sentinel was found
    int i;

    Encoding charset = options.charset;

    // 4) Scan once for a charset sentinel and adjust decoder charset accordingly.
    if (options.charsetSentinel) {
      for (i = 0; i < parts.length; ++i) {
        final String p = parts[i];

        if (p.startsWith('utf8=')) {
          // Percent escapes are case-insensitive, so the sentinel matches in
          // either hex case.
          final String sentinel = p.toLowerCase();
          if (sentinel == _charsetSentinel) {
            charset = utf8;
          } else if (sentinel == _isoSentinel) {
            charset = latin1;
          }
          skipIndex = i;
          break;
        }
      }
    }

    // Where the part at [index] splits into key and value, or -1 when it is a
    // bare key. `]=` lets a bracket group contain `=` (`a[>=]=23`), but only a
    // group that opens before the first `=`; an encoded bracket after it is
    // data.
    int splitPosition(final int index) {
      final String part = parts[index];
      final int equalsPos = part.indexOf('=');
      final int bracketEqualsPos = part.indexOf(']=');
      return bracketEqualsPos == -1 ||
              bracketEqualsPos + 1 == equalsPos ||
              (part.lastIndexOf('[', equalsPos) == -1 &&
                  !hasLiteralBracketEquals(index))
          ? equalsPos
          : bracketEqualsPos + 1;
    }

    budget.wholeQuery = () => _querySize(
          parts,
          skipIndex,
          splitPosition: splitPosition,
          comma: options.comma,
        );

    // 5) Parse each `key=value` pair, honoring bracket-`]=` short-circuit for speed.
    final Map<String, dynamic> obj = {};
    copiedContainers.add(obj);
    // Track containers created by duplicate combining for each key so in-place
    // growth never mutates an initial token list recorded in `log`. Made only
    // when combining returns a container to remember.
    Map<String, Object>? combinedByKey;
    final _ArrivalLog? log =
        options.duplicates == Duplicates.combine && options.parseLists
            ? _ArrivalLog()
            : null;
    Map<String, int>? lazyFirstLogIndex;
    bool hasBracketKey = false;
    bool hasPair = false;

    for (i = 0; i < parts.length; ++i) {
      if (i == skipIndex) continue;

      final String part = parts[i];

      final int pos = splitPosition(i);

      // `[]` belongs to the key, so anchor strictly at the key/value split point
      // (after %5B/%5D normalization) and do not gate on `options.parseLists`.
      final int keyEnd = pos == -1 ? part.length : pos;
      final bool isEmptyBracketKey = keyEnd > 1 &&
          part.codeUnitAt(keyEnd - 2) == 0x5B /* '[' */ &&
          part.codeUnitAt(keyEnd - 1) == 0x5D /* ']' */;

      late final String key;
      dynamic val;
      // Decode key/value via DecodeOptions.decodeKey/decodeValue (kind-aware).
      if (pos == -1) {
        // Decode bare key (no '=') using key-aware decoding
        key = options.decodeKey(part, charset: charset) ?? '';
        val = options.strictNullHandling ? null : '';
      } else {
        // Decode the key slice as a key; values decode as values
        final String rawKey = part.substring(0, pos);
        key = options.decodeKey(rawKey, charset: charset) ?? '';
      }
      if (key.isEmpty) continue;
      budget.addValues(1);

      // These escapes are decoded case-insensitively later, so give each one a
      // single spelling for `duplicates`.
      final String mapKey = options.decodeDotInKeys && key.contains('%2e')
          ? key.replaceAll('%2e', '%2E')
          : key;

      if (pos != -1) {
        // Decode the substring *after* '=', applying list parsing and the configured decoder.
        final bool existingKey = obj.containsKey(mapKey);
        final bool combiningDuplicates = existingKey &&
            (options.duplicates == Duplicates.combine || isEmptyBracketKey);
        dynamic existingValue = obj[mapKey];
        if (combiningDuplicates && _needsMaterialize(existingValue)) {
          existingValue =
              _materializeReturned(existingValue as Iterable<dynamic>, budget);
          obj[mapKey] = existingValue;
          final int? firstIdx = lazyFirstLogIndex?.remove(mapKey);
          if (firstIdx != null && log != null) {
            log.values[firstIdx] = existingValue;
          }
        }
        final int currentListLength =
            combiningDuplicates && existingValue is Iterable
                ? existingValue.length
                : 0;

        final dynamic parsedListValue = _parseListValue(
          part.substring(pos + 1),
          options,
          currentListLength,
        );
        val = Utils.apply<dynamic>(
          parsedListValue,
          (final dynamic v) =>
              options.decodeValue(v as String?, charset: charset),
        );
        if (parsedListValue is List && val is Object) {
          copiedContainers.add(val);
          budget.addValues(parsedListValue.length - 1);
          for (final dynamic item in val as List<dynamic>) {
            if (item is! String && (item is Iterable || item is Map)) {
              budget.returned(item as Object);
            }
          }
        } else if (val is! String && (val is Iterable || val is Map)) {
          budget.returned(val as Object);
        }
      }

      final bool existing = obj.containsKey(mapKey);
      final bool dropIncoming = existing &&
          options.duplicates == Duplicates.first &&
          !isEmptyBracketKey;

      // Optional HTML numeric entity interpretation (legacy Latin-1 queries).
      // Map one level over comma-split elements so lists and falsy decoder
      // outputs (null, 0, false, '') are preserved.
      // The falsy check compares a value with `false`, `''` and zero, which runs
      // a custom value's `==`. A string has none to run, so it is only checked
      // when entities are to be interpreted.
      final bool interpret = options.interpretNumericEntities;
      if (!dropIncoming &&
          (interpret || val is! String) &&
          !_isFalsyEntityValue(val) &&
          interpret &&
          charset == latin1) {
        if (val is Iterable) {
          final Object original = val;
          List<dynamic>? snap = budget.snapshotOf(original);
          if (snap == null && _needsMaterialize(val)) {
            snap = _materializeLazyIterable(val);
            budget.cacheSnapshot(original, snap);
          }
          val = <dynamic>[
            for (final dynamic item in snap ?? val)
              _isFalsyEntityValue(item)
                  ? item
                  : Utils.interpretNumericEntities(item.toString()),
          ];
          copiedContainers.add(val as Object);
          budget.converted(original, val);
        } else {
          val = Utils.interpretNumericEntities(val.toString());
        }
      }

      // Quirk: a key ending in `[]=` wraps list values and always combines duplicates.
      if (isEmptyBracketKey && val is Iterable) {
        val = [val];
        copiedContainers.add(val as Object);
      }

      // Logged before soft comma-overflow promotion below, since later duplicates
      // grow that overflow map in place.
      final int logIdx = log?.keys.length ?? -1;
      if ((!dropIncoming || options.throwOnLimitExceeded) &&
          options.comma &&
          _isLazyIterable(val)) {
        val = _materializeReturned(val as Iterable<dynamic>, budget);
      }
      log?.add(mapKey, val);

      // Only a value that is stored by itself has to be made a map past
      // `listLimit`: combining spreads the list, and `first` drops it. The call
      // is still made where it throws.
      if (!existing ||
          (options.duplicates == Duplicates.last && !isEmptyBracketKey) ||
          options.throwOnLimitExceeded) {
        final dynamic promoted =
            _promoteCommaListIfNeeded(val, options, budget);
        if (!identical(promoted, val) && promoted is Object) {
          copiedContainers.add(promoted);
        }
        val = promoted;
      }

      // Duplicate key policy: combine/first/last (default: combine).
      if (log != null && !existing && !hasPair) {
        if (mapKey.endsWith('[]')) {
          hasBracketKey = true;
          hasPair = obj.containsKey(mapKey.substring(0, mapKey.length - 2));
        } else if (hasBracketKey) {
          hasPair = obj.containsKey('$mapKey[]');
        }
      }
      switch ((existing, options.duplicates)) {
        case (true, Duplicates.combine):
        case (true, _) when isEmptyBracketKey:
          // Combine by policy, and always combine bracket-notation duplicates.
          dynamic current = obj[mapKey];
          final bool own =
              current is Object && identical(current, combinedByKey?[mapKey]);
          // An overflow map that must not grow is refused before `val` is read.
          if (options.throwOnLimitExceeded && Utils.isOverflow(current)) {
            Utils.throwListLimitExceeded(options.listLimit);
          }
          if (!own && _needsMaterialize(current)) {
            current =
                _materializeReturned(current as Iterable<dynamic>, budget);
            final int? firstIdx = lazyFirstLogIndex?.remove(mapKey);
            if (firstIdx != null && log != null) {
              log.values[firstIdx] = current;
            }
          }
          dynamic incoming = val;
          if (_needsMaterialize(incoming)) {
            incoming =
                _materializeReturned(incoming as Iterable<dynamic>, budget);
            if (log != null) {
              log.values[logIdx] = incoming;
            }
          }
          final bool countedCurrent = _countCopy(budget, current, target: true);
          final bool countedIncoming = _countCopy(budget, incoming);
          final dynamic combined = _combineDuplicate(
            current,
            incoming,
            own: own,
            options: options,
            copiedContainers: copiedContainers,
          );
          obj[mapKey] = combined;
          if (combined is Object) {
            if (!identical(combined, current)) {
              (combinedByKey ??= <String, Object>{})[mapKey] = combined;
            }
            if (countedCurrent || countedIncoming) budget.markCounted(combined);
          }
          break;
        case (false, _):
        case (true, Duplicates.last):
          // New key, or `last` policy: store the current value.
          if (!existing) {
            budget.addKey(mapKey, pos == -1 ? part.length : pos);
          }
          obj[mapKey] = val;
          combinedByKey?.remove(mapKey);
          if (log != null) {
            if (_isLazyIterable(val) || val is Set) {
              (lazyFirstLogIndex ??= <String, int>{})[mapKey] = logIdx;
            } else {
              lazyFirstLogIndex?.remove(mapKey);
            }
          }
          break;
        case (true, Duplicates.first):
          // Existing key + `first` policy: keep the original value.
          break;
      }
    }

    if (hasPair && log != null) {
      _foldBracketSpellings(obj, log, options, copiedContainers, budget);
    }

    return obj;
  }

  /// Drops exactly one leading `?` when [ignoreQueryPrefix] is true (qs
  /// semantics: not all leading question marks).
  static String _stripQueryPrefix(
    final String str, {
    required final bool ignoreQueryPrefix,
  }) =>
      ignoreQueryPrefix && str.isNotEmpty && str.codeUnitAt(0) == 0x3F /* '?' */
          ? str.substring(1)
          : str;

  /// Rewrites percent-encoded bracket characters (%5B/%5b → '[', %5D/%5d → ']')
  /// in a single pass for faster downstream bracket parsing.
  ///
  /// Returns [str] itself (same instance) when it holds no encoded bracket, so
  /// callers can tell whether anything changed with `identical`.
  static String _normalizeEncodedBrackets(final String str) {
    final int n = str.length;
    if (n < 3) return str;

    // Single-pass scan; we avoid full percent-decoding and only normalize
    // bracket tokens that matter for key splitting.
    StringBuffer? sb;
    int copied = 0; // start of the pending, not yet copied run
    int i = str.indexOf('%');

    while (i >= 0 && i + 2 < n) {
      // Match "%5B" / "%5b" -> '['  and  "%5D" / "%5d" -> ']'
      if (str.codeUnitAt(i + 1) == 0x35 /* '5' */) {
        final int c2 = str.codeUnitAt(i + 2);
        final int? bracket = switch (c2) {
          0x42 /* B */ || 0x62 /* b */ => 0x5B,
          0x44 /* D */ || 0x64 /* d */ => 0x5D,
          _ => null,
        };
        if (bracket != null) {
          (sb ??= StringBuffer())
            ..write(str.substring(copied, i))
            ..writeCharCode(bracket);
          copied = i + 3;
          i = str.indexOf('%', copied);
          continue;
        }
      }
      i = str.indexOf('%', i + 1);
    }

    if (sb == null) return str;
    sb.write(str.substring(copied));
    return sb.toString();
  }

  /// JS-compatible falsiness predicate for `interpretNumericEntities` so falsy
  /// values (`null`, `false`, `0`, `''`, `NaN`, `Undefined`) stay untouched.
  static bool _isFalsyEntityValue(final dynamic value) =>
      value == null ||
      value is Undefined ||
      value == false ||
      value == '' ||
      value == 0 ||
      value == BigInt.zero ||
      (value is double && value.isNaN);
}
