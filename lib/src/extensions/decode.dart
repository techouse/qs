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

/// The decoded pairs of a query string in the order they arrived.
final class _ArrivalLog {
  final List<String> keys = <String>[];
  final List<dynamic> values = <dynamic>[];

  void add(final String key, final dynamic value) {
    keys.add(key);
    values.add(value);
  }
}

/// Prefix-tree node counting flat keys passing through or ending at a segment path.
final class _KeyTreeNode {
  int ends = 0;
  int passes = 0;
  final Map<String, _KeyTreeNode> next = <String, _KeyTreeNode>{};
}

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

  /// Applies comma-list limit handling after values have been decoded and
  /// after `[]` suffix wrapping, matching Node `qs` ordering.
  static dynamic _promoteCommaListIfNeeded(
    final dynamic val,
    final DecodeOptions options, [
    final MergeBudget? budget,
  ]) {
    if (!options.comma || val is! Iterable) {
      return val;
    }
    final Iterable<dynamic> iterable;
    final int length;
    if (val is Set && _needsMaterialize(val)) {
      final List<dynamic>? cached = budget?.snapshotOf(val);
      final List<dynamic> items;
      if (cached != null) {
        items = cached;
      } else {
        items = <dynamic>[];
        for (final dynamic item in val) {
          items.add(item);
          if (options.throwOnLimitExceeded &&
              items.length > options.listLimit) {
            Utils.throwListLimitExceeded(options.listLimit);
          }
        }
        budget?.cacheSnapshot(val, items);
      }
      if (items.length <= options.listLimit) {
        budget?.spend(items.length);
        return val;
      }
      iterable = items;
      length = items.length;
    } else {
      if (val.length <= options.listLimit) {
        return val;
      }
      iterable = val;
      length = val.length;
    }
    if (options.throwOnLimitExceeded) {
      Utils.throwListLimitExceeded(options.listLimit);
    }
    budget?.copied(val, length);
    return Utils.combine(
      [],
      iterable,
      listLimit: options.listLimit,
      throwOnLimitExceeded: options.throwOnLimitExceeded,
    );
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

  static bool _isLazyIterable(final dynamic value) =>
      value is Iterable && value is! List && value is! Set;

  /// Whether [value] must be copied by iteration before combining: a lazy
  /// iterable, or a caller's own `Set` whose `length` throws.
  static bool _needsMaterialize(final dynamic value) {
    if (value is! Iterable || value is List) return false;
    if (value is! Set) return true;
    try {
      value.length;
      return false;
    } catch (_) {
      return true;
    }
  }

  /// [_materializeLazyIterable] while a query string is read.
  static List<dynamic> _materializeReturned(
    final Iterable<dynamic> value,
    final MergeBudget budget,
  ) {
    final List<dynamic>? cached = budget.snapshotOf(value);
    final List<dynamic> list = cached != null
        ? List<dynamic>.of(cached)
        : _materializeLazyIterable(value);
    budget.materialized(value, list);
    return list;
  }

  /// Counts the copy that combining makes of the elements of [value], a list,
  /// set or overflow map. A map is added as it is, which is one entry. Returns
  /// whether the entries of [value] are counted, now or as it was built.
  ///
  /// When [target] is `true` and [value] is an overflow map whose appends scan
  /// all of its keys ([Utils.scansToAppend]), the scan is counted even after
  /// [value] is owned and no longer counted by `MergeBudget.copied`.
  static bool _countCopy(
    final MergeBudget budget,
    final dynamic value, {
    final bool target = false,
  }) {
    // Spares ordinary input the type tests.
    if (!budget.hasReturned) return false;
    bool now = false;
    switch (value) {
      case Iterable<dynamic>():
        now = budget.copied(value, value.length);
      case Map<dynamic, dynamic>():
        final bool overflow = Utils.isOverflow(value);
        now = budget.copied(value, overflow ? value.length : 1);
        if (!now && target && overflow && Utils.scansToAppend(value)) {
          budget.spend(value.length);
          now = true;
        }
    }
    return now || budget.isCounted(value);
  }

  static List<dynamic> _materializeLazyIterable(
    final Iterable<dynamic> value,
  ) =>
      <dynamic>[for (final dynamic item in value) item];

  /// Combines the duplicate value `right` into `left`, appending in place only
  /// when `own` is `true` (a list previously built by duplicate combining here).
  /// Never mutates a caller-owned list or overflow map. Callers materialize
  /// lazy iterables first, so that each is iterated once.
  static dynamic _combineDuplicate(
    final dynamic left,
    final dynamic right, {
    required final bool own,
    required final DecodeOptions options,
    required final Set<Object> copiedContainers,
  }) {
    if (own &&
        left is List &&
        !Utils.isOverflow(right) &&
        left.length + (right is Iterable ? right.length : 1) <=
            options.listLimit) {
      if (right is Iterable) {
        left.addAll(right);
      } else {
        left.add(right);
      }
      return left;
    }

    // `combine` appends to an overflow map in place, so copy one that was not
    // created as an owned combined container here. An owned one is already in
    // `copiedContainers`, and so it stays there when it is returned again.
    final dynamic base = !own && Utils.isOverflow(left)
        ? Utils.copyMap(left as Map<dynamic, dynamic>)
        : left;
    final dynamic combined = Utils.combine(
      base,
      right,
      listLimit: options.listLimit,
      throwOnLimitExceeded: options.throwOnLimitExceeded,
    );
    if (!own || !identical(combined, left)) {
      copiedContainers.add(combined as Object);
    }
    return combined;
  }

  /// Returns whether `segment` matches JS `/^\[\d+\]$/` (ASCII digits `0`-`9`).
  static bool _isBracketedAsciiDigits(final String segment) {
    if (segment.length < 3 ||
        segment.codeUnitAt(0) != 0x5B ||
        segment.codeUnitAt(segment.length - 1) != 0x5D) {
      return false;
    }
    for (int i = 1; i < segment.length - 1; i++) {
      final int cu = segment.codeUnitAt(i);
      if (cu < 0x30 || cu > 0x39) return false;
    }
    return true;
  }

  /// Rebuilds paired plain and `[]` spellings in arrival order under whichever
  /// spelling came first (upstream Node `qs` commit `0ca5fa89`, without JS-only
  /// `__proto__` substring exclusion because Dart treats all string keys as data).
  static void _foldBracketSpellings(
    final Map<String, dynamic> obj,
    final _ArrivalLog log,
    final DecodeOptions options,
    final Set<Object> copiedContainers,
    final MergeBudget budget,
  ) {
    final List<String> keys = obj.keys.toList(growable: false);
    final List<String> bases = <String>[];
    for (final String key in keys) {
      if (key.length > 2 && key.endsWith('[]')) {
        final String base = key.substring(0, key.length - 2);
        if (!base.endsWith('[]') && obj.containsKey(base)) {
          bases.add(base);
        }
      }
    }
    if (bases.isEmpty) return;

    final Map<String, List<String>> segmentsOf = <String, List<String>>{};
    final _KeyTreeNode root = _KeyTreeNode();
    try {
      for (final String key in keys) {
        final List<String> segments = _splitKeyIntoSegments(
          originalKey: key,
          allowDots: options.allowDots,
          maxDepth: options.depth,
          strictDepth: options.strictDepth,
        );
        segmentsOf[key] = segments;
        _KeyTreeNode node = root;
        for (final String seg in segments) {
          node = node.next.putIfAbsent(seg, _KeyTreeNode.new);
          node.passes++;
        }
        node.ends++;
      }
    } on RangeError {
      // `strictDepth` throws here; leave keys intact so `_parseKeys` throws in original order.
      return;
    }

    final Map<String, List<dynamic>> valsByGroup = <String, List<dynamic>>{};
    for (final String base in bases) {
      final List<String> baseSegments = segmentsOf[base]!;
      final String bracketKey = '$base[]';
      final List<String> bracketSegments = segmentsOf[bracketKey]!;
      bool foldable = bracketSegments.length == baseSegments.length + 1 &&
          bracketSegments.last == '[]' &&
          !_isBracketedAsciiDigits(baseSegments.last);
      _KeyTreeNode node = root;
      if (foldable) {
        for (int s = 0; s < baseSegments.length; s++) {
          final String seg = baseSegments[s];
          if (seg == '[]' || (s > 0 && node.ends != 0)) {
            foldable = false;
            break;
          }
          node = node.next[seg]!;
        }
      }
      final dynamic bracketVal = obj[bracketKey];
      if (foldable &&
          node.passes == 2 &&
          !(options.allowEmptyLists &&
              (bracketVal == '' ||
                  (options.strictNullHandling && bracketVal == null)))) {
        valsByGroup[base] = <dynamic>[];
      }
    }
    if (valsByGroup.isEmpty) return;

    final Map<String, String> firstByGroup = <String, String>{};
    for (int e = 0; e < log.keys.length; e++) {
      final String entryKey = log.keys[e];
      final dynamic entryVal = log.values[e];
      final String group = entryKey.endsWith('[]')
          ? entryKey.substring(0, entryKey.length - 2)
          : entryKey;
      final List<dynamic>? groupVals = valsByGroup[group];
      if (groupVals != null) {
        firstByGroup.putIfAbsent(group, () => entryKey);
        groupVals.add(entryVal);
      }
    }

    firstByGroup.forEach((final String group, final String survivor) {
      final List<dynamic> vals = valsByGroup[group]!;
      dynamic folded = vals[0];
      for (int v = 1; v < vals.length; v++) {
        // An overflow map that must not grow is refused before `vals[v]` is read.
        if (options.throwOnLimitExceeded && Utils.isOverflow(folded)) {
          Utils.throwListLimitExceeded(options.listLimit);
        }
        // Materialised here, so that the count below does not iterate again.
        final dynamic left = v == 1 && _needsMaterialize(folded)
            ? _materializeReturned(folded as Iterable<dynamic>, budget)
            : folded;
        final dynamic right = _needsMaterialize(vals[v])
            ? _materializeReturned(vals[v] as Iterable<dynamic>, budget)
            : vals[v];
        final bool countedLeft = _countCopy(budget, left, target: true);
        final bool countedRight = _countCopy(budget, right);
        // `vals[0]` can belong to a custom decoder, so only append in place after `v == 1`.
        folded = _combineDuplicate(
          left,
          right,
          own: v > 1,
          options: options,
          copiedContainers: copiedContainers,
        );
        if (countedLeft || countedRight) {
          budget.markCounted(folded as Object);
        }
      }
      final String otherKey = survivor == group ? '$group[]' : group;
      obj.remove(otherKey);
      obj[survivor] = folded;
    });
  }

  /// Reduces a list of key segments (e.g. `["a", "[b]", "[0]"]`) and a
  /// leaf value into a nested structure. Operates right-to-left, constructing
  /// maps or lists based on segment content and `DecodeOptions`.
  ///
  /// Notes:
  /// - When `parseLists` is false, numeric segments are treated as string keys.
  /// - When `allowEmptyLists` is true, an empty string (or `null` under
  ///   `strictNullHandling`) under a `[]` segment yields an empty list.
  /// - `listLimit` applies to explicit numeric indices and list growth via `[]`;
  ///   when exceeded, lists are converted into maps with string indices.
  /// - A negative `listLimit` disables numeric‑index parsing (bracketed numbers become map keys).
  /// - List-growth context is forwarded to `_parseListValue` before reduction:
  ///   when `chain.last == '[]'` and `chain.sublist(0, chain.length - 1).join()`
  ///   parses as a canonical non-negative numeric index into a `List` `val`
  ///   (independent of `options.parseLists`), the referenced `List` or `String`
  ///   UTF-16 code-unit length is forwarded to `_parseListValue` and can cause
  ///   strict limit checks to throw under `options.throwOnLimitExceeded`.
  ///   Reviewers should trace `chain`/`options` into `_parseObject` and then into
  ///   `_parseListValue` for the exact throw paths.
  /// - Keys have been decoded per `DecodeOptions.decodeKey`; top‑level splitting applies to
  ///   literal `.` only (including those produced by percent‑decoding). Percent‑encoded dots may
  ///   still appear inside bracket segments here; we normalize `%2E`/`%2e` to `.` below when
  ///   `decodeDotInKeys` is enabled.
  ///   Whether top‑level dots split was decided earlier by `_splitKeyIntoSegments` (based on
  ///   `allowDots`). Numeric list indices are only honored for *bracketed* numerics like `[3]`.
  static dynamic _parseObject(
    final List<String> chain,
    final dynamic val,
    final DecodeOptions options,
    final bool valuesParsed, {
    final Map<Object, Object>? copyMemo,
    final Set<Object>? copiedContainers,
    final Map<Object, Object>? widenedReplacements,
    final MergeBudget? budget,
  }) {
    final dynamic resolvedVal =
        Utils.resolveReplacement(val, widenedReplacements);

    // Determine the current list length if we are appending into `[]` with a
    // canonical numeric root path (matching Node qs `lib/parse.js`, independent
    // of `options.parseLists`; Decision D10: only `List` and `String` UTF-16
    // code-unit lengths are measured, not map-owned `"length"` keys).
    int currentListLength = 0;
    if (chain.isNotEmpty && chain.last == '[]') {
      final String parentPath = chain.sublist(0, chain.length - 1).join();
      final BigInt? parentIndex = Utils.parseCanonicalIndex(parentPath);

      if (parentIndex != null &&
          resolvedVal is List &&
          parentIndex < BigInt.from(resolvedVal.length)) {
        final dynamic parent = Utils.resolveReplacement(
          resolvedVal[parentIndex.toInt()],
          widenedReplacements,
        );
        if (parent is List) {
          currentListLength = parent.length;
        } else if (parent is String) {
          currentListLength = parent.length;
        }
      }
    }

    // Lazily parse comma-lists once per leaf unless the caller already did.
    dynamic leaf = valuesParsed
        ? resolvedVal
        : _parseListValue(
            resolvedVal,
            options,
            currentListLength,
          );
    // A comma group split here (object input) is subject to `listLimit` like
    // one split while tokenizing a query string: past it, it becomes an object.
    // Keep the unpromoted `List<String>` outside `copiedContainers` because
    // `Utils.merge` expects owned lists to be `List<dynamic>`.
    if (!valuesParsed && !identical(leaf, resolvedVal) && leaf is List) {
      final dynamic promoted = _promoteCommaListIfNeeded(leaf, options);
      if (!identical(promoted, leaf) && promoted is Object) {
        copiedContainers?.add(promoted);
      }
      leaf = promoted;
    }

    for (int i = chain.length - 1; i >= 0; --i) {
      dynamic obj;
      final String root = chain[i];

      // Anonymous list segment `[]` — either an empty list (when allowed) or a
      // single-element list with the leaf combined in.
      if (root == '[]' && options.parseLists) {
        if (Utils.isOverflow(leaf)) {
          // leaf can already be overflow (e.g. duplicates combine/listLimit),
          // so preserve it instead of re-wrapping into a list.
          obj = leaf;
        } else if (leaf is SparseList) {
          budget?.spend(leaf.definedCount);
          if (leaf.length > options.listLimit) {
            if (options.throwOnLimitExceeded) {
              Utils.throwListLimitExceeded(options.listLimit);
            }
            obj = Utils.markOverflow(
              Utils.createDefinedIndexMap(leaf),
              leaf.length - 1,
            );
          } else if (leaf.origin != null || Utils.isConflict(leaf)) {
            // Detach a promoted/conflict list with ordinary list semantics,
            // matching dense `Utils.combine([], ...)` and Node `[].concat(s)`.
            obj = leaf.cloneDetached();
          } else {
            obj = leaf;
          }
        } else {
          // A set or lazy value is also read into a list to be counted: a set
          // of the caller may have no length, and what combining keeps of a
          // lazy value does not tell how many elements were read.
          final dynamic combineLeaf = leaf is Iterable &&
                  leaf is! List &&
                  (copyMemo != null || budget != null)
              ? <dynamic>[
                  for (final dynamic item in budget?.watched(leaf) ?? leaf)
                    copyMemo == null
                        ? item
                        : Utils.resolveReplacement(
                            Utils.copyInputValue(
                              item,
                              copyMemo,
                              copiedContainers,
                              budget,
                            ),
                            widenedReplacements,
                          ),
                ]
              : leaf;
          obj = options.allowEmptyLists &&
                  (leaf == '' || (options.strictNullHandling && leaf == null))
              ? List<dynamic>.empty(growable: true)
              : Utils.combine(
                  [],
                  combineLeaf,
                  listLimit: options.listLimit,
                  throwOnLimitExceeded: options.throwOnLimitExceeded,
                );
          // The elements of a list, set or other iterable are copied.
          if (budget != null && leaf is Iterable) {
            // How many were read is taken from what was built, as an overflow map
            // keeps the last index of it: asking [leaf] would run the code of a
            // caller's own class.
            final int read = obj is List
                ? obj.length
                : Utils.getOverflowIndex(obj as Map)!.toInt() + 1;
            budget.readCopy(leaf, obj as Object, read);
          }
        }
      } else {
        obj = <String, dynamic>{};
        // Normalize bracketed segments ("[k]"). Note: depending on how key decoding is configured,
        // percent‑encoded dots *may still be present here* (e.g. `%2E` / `%2e`). We intentionally
        // handle the `%2E`→`.` mapping in this phase (see `decodedRoot` below) so that encoded
        // dots inside bracket segments can be treated as literal `.` without introducing extra
        // dot‑splits. Top‑level dot splitting (which only applies to literal `.`) already
        // happened in `_splitKeyIntoSegments`.
        final bool wasBracketed = root.startsWith('[') && root.endsWith(']');
        final String cleanRoot =
            wasBracketed ? root.substring(1, root.length - 1) : root;
        final String decodedRoot =
            options.decodeDotInKeys && cleanRoot.contains('%2')
                ? cleanRoot.replaceAll('%2E', '.').replaceAll('%2e', '.')
                : cleanRoot;
        final BigInt? index = (wasBracketed && options.parseLists)
            ? Utils.parseCanonicalIndex(decodedRoot)
            : null;
        final bool isValidListIndex = index != null && options.parseLists;

        if (!options.parseLists && decodedRoot == '') {
          obj = <String, dynamic>{'0': leaf};
        } else if (isValidListIndex && index < BigInt.from(options.listLimit)) {
          // Numeric segment treated as list index when lists are enabled and the
          // token was actually bracketed (to disambiguate bare numeric keys).
          final int listIndex = index.toInt();
          // Index 0 is a plain one-element list. A later index stands for the
          // `Undefined`-padded list without allocating the padding (see
          // `SparseList`), so a run of `a[i]=…` keys stays linear.
          obj = listIndex == 0
              ? <dynamic>[leaf]
              : (SparseList()..put(listIndex, leaf));
        } else if (isValidListIndex && options.throwOnLimitExceeded) {
          Utils.throwListLimitExceeded(options.listLimit);
        } else if (isValidListIndex) {
          final Map<String, dynamic> overflowMap = obj as Map<String, dynamic>;
          overflowMap[decodedRoot] = leaf;
          Utils.markOverflowBigInt(overflowMap, index);
        } else {
          obj[decodedRoot] = leaf;
        }
      }

      if (!identical(obj, leaf)) {
        copiedContainers?.add(obj as Object);
      }
      leaf = obj;
    }

    return leaf;
  }

  /// Splits a raw key into bracket segments (respecting dot-notation and
  /// depth constraints) and delegates to `_parseObject` to build the value.
  /// Returns `null` for empty keys.
  static dynamic _parseKeys(
    final String? givenKey,
    final dynamic val,
    final DecodeOptions options, [
    final bool valuesParsed = false,
    final Map<Object, Object>? copyMemo,
    final Set<Object>? copiedContainers,
    final Map<Object, Object>? widenedReplacements,
    final MergeBudget? budget,
  ]) {
    if (givenKey == null || givenKey.isEmpty) return null;

    final segments = _splitKeyIntoSegments(
      originalKey: givenKey,
      allowDots: options.allowDots,
      maxDepth: options.depth,
      strictDepth: options.strictDepth,
    );

    return _parseObject(
      segments,
      val,
      options,
      valuesParsed,
      copyMemo: copyMemo,
      copiedContainers: copiedContainers,
      widenedReplacements: widenedReplacements,
      budget: budget,
    );
  }

  /// Splits a key like `a[b][0][c]` into `['a', '[b]', '[0]', '[c]']` with:
  /// - dot‑notation normalization (`a.b` → `a[b]`) when `allowDots` is true,
  ///   before depth limiting
  /// - depth limiting (depth=0 returns the normalized key as a single segment)
  /// - balanced bracket grouping; an unterminated `[` causes the raw remainder
  ///   to be wrapped as one literal segment (matching `qs`)
  /// - when there are additional bracket groups beyond `maxDepth`:
  ///     • if `strictDepth` is true, we throw;
  ///     • otherwise the remainder is wrapped as one final bracket segment (e.g., `"[rest]"`)
  static List<String> _splitKeyIntoSegments({
    required final String originalKey,
    required final bool allowDots,
    required final int maxDepth,
    required final bool strictDepth,
  }) {
    // Optionally normalize `a.b` to `a[b]` before splitting or depth limiting.
    final String key =
        allowDots ? _dotToBracketTopLevel(originalKey) : originalKey;

    // Depth==0 → do not split, but preserve the dot-normalized key.
    if (maxDepth <= 0) {
      return <String>[key];
    }

    final List<String> segments = [];

    // Parent token before the first '[' (may be empty when key starts with '[')
    final int first = key.indexOf('[');
    final String parent = first >= 0 ? key.substring(0, first) : key;
    if (parent.isNotEmpty) segments.add(parent);

    final int n = key.length;
    int open = first;
    int collected = 0;

    while (open >= 0 && collected < maxDepth) {
      int level = 1;
      int i = open + 1;
      int close = -1;

      // Balance nested '[' and ']' within this group.
      while (i < n) {
        final int cu = key.codeUnitAt(i);

        if (cu == 0x5B /* '[' */) {
          level++;
        } else if (cu == 0x5D /* ']' */) {
          level--;
          if (level == 0) {
            close = i;
            break;
          }
        }
        i++;
      }

      if (close < 0) {
        // Unterminated group: keep the already-captured parent (if any),
        // and wrap the raw remainder starting at `open` as a single synthetic
        // bracket segment. Do not throw even if `strictDepth=true`.
        segments.add('[${key.substring(open)}]');
        return segments;
      }

      // balanced group, includes [ ]
      segments.add(key.substring(open, close + 1));
      collected++;

      // Find the next '[' after this balanced group.
      open = key.indexOf('[', close + 1);
    }

    if (open >= 0) {
      if (strictDepth) {
        throw RangeError(
          'Input depth exceeded $maxDepth and strictDepth is true',
        );
      }
      segments.add('[${key.substring(open)}]');
    }

    return segments;
  }

  /// Convert top‑level dots to bracket segments (depth‑aware), as Node `qs` does.
  /// - Only dots at depth == 0 split.
  /// - Dots inside `[...]` are preserved.
  /// - A segment runs from its dot to the next `.` or `[`. Apart from those two,
  ///   it may start with any character.
  /// - Degenerate cases are preserved and do not create empty segments:
  ///   * ".[" (e.g., "a.[b]") keeps the dot literal so "a.[b]" has parent key "a." (matching Node `qs`).
  ///   * leading '.' (e.g., ".a") starts a new segment → "[a]" (leading dot is ignored).
  ///   * double dots ("a..b") keep the first dot literal.
  ///   * trailing dot ("a.") keeps the trailing dot (ignored by the splitter).
  /// - Only literal `.` are considered for splitting here. In this library, keys are normally
  ///   percent‑decoded before this step; thus a top‑level `%2E` typically becomes a literal `.`
  ///   and will split when `allowDots` is true.
  static String _dotToBracketTopLevel(final String s) {
    if (s.isEmpty || !s.contains('.')) return s;

    final StringBuffer sb = StringBuffer();
    int depth = 0;
    int i = 0;

    while (i < s.length) {
      final String ch = s[i];

      if (ch == '[') {
        depth++;
        sb.write(ch);
        i++;
      } else if (ch == ']') {
        if (depth > 0) depth--;
        sb.write(ch);
        i++;
      } else if (ch == '.') {
        if (depth == 0) {
          final bool hasNext = i + 1 < s.length;
          final String next = hasNext ? s[i + 1] : '\u0000';

          if (!hasNext || next == '.' || next == '[') {
            // Preserve literal dot for trailing/duplicate dots or a dot right
            // before '[' (e.g., "a.[b]" -> "a.[b]", matching Node qs).
            sb.write('.');
            i++;
          } else {
            // Normal split: convert top-level ".a" or "a.b" into a bracket
            // segment that runs to the next '.' or '[', whatever it starts
            // with (Node's `/\.([^.[]+)/g`).
            final int start = ++i;
            int j = start;
            while (j < s.length && s[j] != '.' && s[j] != '[') {
              j++;
            }
            sb.write('[');
            sb.write(s.substring(start, j));
            sb.write(']');
            i = j;
          }
        } else {
          // Inside brackets, keep '.' as content.
          sb.write('.');
          i++;
        }
      } else {
        sb.write(ch);
        i++;
      }
    }
    return sb.toString();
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

  /// Returns the earliest index in [key] that signals structured syntax.
  ///
  /// Structured syntax is:
  /// - `[` always
  /// - `.` when [allowDots] is true
  /// - `%2E`/`%2e` when [allowDots] is true and keys are still encoded
  ///
  /// Returns `-1` when no structured marker is present.
  static int _firstStructuredSplitIndex(
    final String key,
    final bool allowDots,
  ) {
    int splitAt = key.indexOf('[');
    if (!allowDots) return splitAt;

    final int dotIndex = key.indexOf('.');
    if (dotIndex >= 0 && (splitAt < 0 || dotIndex < splitAt)) {
      splitAt = dotIndex;
    }

    int encodedDotIndex = -1;
    if (key.contains('%')) {
      final int upper = key.indexOf('%2E');
      final int lower = key.indexOf('%2e');
      if (upper >= 0 && lower >= 0) {
        encodedDotIndex = upper < lower ? upper : lower;
      } else {
        encodedDotIndex = upper >= 0 ? upper : lower;
      }
    }

    if (encodedDotIndex >= 0 && (splitAt < 0 || encodedDotIndex < splitAt)) {
      splitAt = encodedDotIndex;
    }

    return splitAt;
  }

  /// Records the top-level root key(s) that a leading structured [key]
  /// (one with `_firstStructuredSplitIndex == 0`) can materialize in `obj`.
  ///
  /// Uses `_splitKeyIntoSegments` with `strictDepth: false` so pre-scanning
  /// mirrors `_parseObject` without throwing depth errors ahead of earlier
  /// keys' limit checks.
  ///
  /// Returns the dense slot count contributed by an all-empty bracket chain
  /// (`[]`, `[][]`, ...) when `options.parseLists` is true, or `0` otherwise.
  static int _recordLeadingStructuredRoots(
    final String key,
    final dynamic value,
    final DecodeOptions options,
    final Set<String> roots,
    final Set<Object> visitedEmptyContainers,
  ) {
    final List<String> segments = _$Decode._splitKeyIntoSegments(
      originalKey: key,
      allowDots: options.allowDots,
      maxDepth: options.depth,
      strictDepth: false,
    );
    if (segments.isEmpty) {
      roots.add(key);
      return 0;
    }

    final String first = segments.first;
    if (first != '[]') {
      if (!first.startsWith('[')) {
        roots.add(first);
        return 0;
      }
      final bool wasBracketed = first.endsWith(']');
      final String cleanRoot =
          wasBracketed ? first.substring(1, first.length - 1) : first;
      final String decodedRoot =
          options.decodeDotInKeys && cleanRoot.contains('%2')
              ? cleanRoot.replaceAll('%2E', '.').replaceAll('%2e', '.')
              : cleanRoot;
      roots.add(decodedRoot.isEmpty ? '0' : decodedRoot);
      return 0;
    }

    // `first == '[]'`: when list parsing is disabled, `[]` maps solely to `'0'`.
    if (!options.parseLists) {
      roots.add('0');
      return 0;
    }

    int emptyPrefix = 0;
    while (emptyPrefix < segments.length && segments[emptyPrefix] == '[]') {
      emptyPrefix++;
    }

    if (emptyPrefix < segments.length) {
      final String next = segments[emptyPrefix];
      if (next.startsWith('[') && next.endsWith(']')) {
        final String cleanNext = next.substring(1, next.length - 1);
        final String decodedNext =
            options.decodeDotInKeys && cleanNext.contains('%2')
                ? cleanNext.replaceAll('%2E', '.').replaceAll('%2e', '.')
                : cleanNext;
        if (Utils.parseCanonicalIndex(decodedNext) != null) {
          roots.add(decodedNext);
          return 0;
        }
      }
      roots.add('0');
      return 0;
    }

    // All segments are `[]` (`[]`, `[][]`, `[][][]`, ...).
    if (Utils.isOverflow(value)) {
      if (value is Map && visitedEmptyContainers.add(value)) {
        for (final dynamic k in value.keys) {
          if (k is String) {
            roots.add(k);
          }
        }
      }
      return 0;
    }

    if (value is SparseList) {
      if (visitedEmptyContainers.add(value)) {
        for (final int idx in value.definedIndices) {
          roots.add(idx.toString());
        }
      }
      return 0;
    }

    if (options.allowEmptyLists &&
        (value == '' || (options.strictNullHandling && value == null))) {
      return 0;
    }

    if (value is List) {
      return value.length;
    }

    // Scalar, non-overflow map (GrFPV), or lazy Iterable (never consumed here):
    // wraps into a 1-element list at slot `'0'`.
    return 1;
  }

  /// Pre-scans tokenized keys for decode fast-path decisions.
  ///
  /// Produces:
  /// - [StructuredKeyScan.hasAnyStructuredSyntax] for flat-query early return
  /// - [StructuredKeyScan.structuredKeys] for per-key bypass checks
  /// - [StructuredKeyScan.structuredRoots] to preserve flat/structured root
  ///   collision behavior (for example `a=1` with `a[b]=2`, `[][1]=x` with
  ///   `1=y`, or repeated all-empty chains `[][]=x&[][]=b` with `1=y`)
  static StructuredKeyScan _scanStructuredKeys(
    final Map<String, dynamic> tempObj,
    final DecodeOptions options,
  ) {
    if (tempObj.isEmpty) return const StructuredKeyScan.empty();

    final bool allowDots = options.allowDots;
    final Set<String> roots = <String>{};
    final Set<String> structuredKeys = <String>{};
    final Set<Object> visitedEmptyContainers = Set<Object>.identity();
    int maxDenseEmptyListLen = 0;

    for (final MapEntry<String, dynamic> entry in tempObj.entries) {
      final String key = entry.key;
      final int splitAt = _firstStructuredSplitIndex(key, allowDots);

      if (splitAt < 0) continue;
      structuredKeys.add(key);

      if (splitAt == 0) {
        final int denseLen = _recordLeadingStructuredRoots(
          key,
          entry.value,
          options,
          roots,
          visitedEmptyContainers,
        );
        if (denseLen > maxDenseEmptyListLen) {
          maxDenseEmptyListLen = denseLen;
        }
      } else {
        roots.add(key.substring(0, splitAt));
      }
    }

    if (structuredKeys.isEmpty) return const StructuredKeyScan.empty();

    if (maxDenseEmptyListLen > 0) {
      final BigInt denseLimit = BigInt.from(maxDenseEmptyListLen);
      for (final String key in tempObj.keys) {
        if (structuredKeys.contains(key)) continue;
        final BigInt? index = Utils.parseCanonicalIndex(key);
        if (index != null && index < denseLimit) {
          roots.add(key);
        }
      }
    }

    return StructuredKeyScan(
      hasAnyStructuredSyntax: true,
      structuredRoots: roots,
      structuredKeys: structuredKeys,
    );
  }
}
