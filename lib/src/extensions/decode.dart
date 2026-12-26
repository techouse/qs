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
    final DecodeOptions options,
    final MergeBudget budget,
  ) {
    if (!options.comma || val is! Iterable) return val;
    final int length = val.length;
    if (length <= options.listLimit) return val;
    if (options.throwOnLimitExceeded) {
      Utils.throwListLimitExceeded(options.listLimit);
    }
    final int held = budget.needed ? budget.entries(val, length) : 0;
    Iterable<dynamic> source = val;
    if (held > 0) {
      // Only reading any other iterable tells what it holds, so it is read
      // here, in place of the read that combining would make.
      if (val is! List && val is! Set) {
        source = List<dynamic>.of(val);
        budget.size(val, length, source);
      }
      budget.spend(held);
    }
    final dynamic promoted = Utils.combine(
      [],
      source,
      listLimit: options.listLimit,
      throwOnLimitExceeded: options.throwOnLimitExceeded,
    );
    if (budget.needed) budget.built(promoted as Object, held);
    return promoted;
  }

  /// [Utils.combine] for a repeated key of a query string, once the decoder has
  /// returned a container. A list built here grows in place, so that only the
  /// new value is read, and the entries of the input that are read are counted.
  static dynamic _combineRepeated(
    dynamic a,
    dynamic b,
    final DecodeOptions options,
    final MergeBudget budget,
  ) {
    // An overflow map that must not grow is refused before `b` is read.
    if (options.throwOnLimitExceeded && Utils.isOverflow(a)) {
      Utils.throwListLimitExceeded(options.listLimit);
    }
    // Also a set, as one of the caller may have no length.
    final bool materializedA = a is Iterable && a is! List;
    if (materializedA) a = _materialize(a, budget);
    if (b is Iterable && b is! List) b = _materialize(b, budget);
    final bool overflow = Utils.isOverflow(a);
    final int heldA = a is Iterable
        ? budget.entries(a, a.length)
        : (overflow ? budget.entries(a, (a as Map).length) : 0);
    final int added = b is Iterable ? b.length : 1;
    // A map joins as one element; only an iterable is spread.
    final int heldB = b is Iterable ? budget.entries(b, added) : 0;
    final bool inPlace =
        a is List && budget.isBuilt(a) && a.length + added <= options.listLimit;

    // A map joins as one element, which is one entry however much it holds.
    int entries = b is Map ? 1 : heldB;
    // What is appended to in place is not read again.
    if (overflow ? Utils.scansToAppend(a) : materializedA || !inPlace) {
      entries += heldA;
    }
    budget.spend(entries);

    // An overflow map of the decoder is measured before it grows.
    final bool decoders = overflow && !budget.isBuilt(a as Object);
    if (decoders) budget.size(a, (a as Map).length, a.values);

    final dynamic combined;
    if (inPlace) {
      b is Iterable ? a.addAll(b) : a.add(b);
      combined = a;
    } else {
      combined = Utils.combine(
        a,
        b,
        listLimit: options.listLimit,
        throwOnLimitExceeded: options.throwOnLimitExceeded,
      );
    }
    if (!decoders) {
      budget.built(combined as Object, heldA + heldB);
      if (heldA + heldB > 0) budget.counted(combined);
    }
    return combined;
  }

  /// Reads a set or lazy iterable of the decoder into a list, once.
  static List<dynamic> _materialize(
    final Iterable<dynamic> value,
    final MergeBudget budget,
  ) {
    // Iterate without asking for `length`: `List.of` asks `SetBase` for it on
    // the Dart VM, and a caller's own set may throw there.
    final List<dynamic> list = <dynamic>[
      for (final dynamic item in value) item
    ];
    budget.size(value, list.length, list);
    budget.built(list, budget.entries(value, list.length));
    return list;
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

  /// Where [part] splits into key and value, or -1 when it is a bare key.
  static int _splitPosition(final String part) {
    final int bracketEqualsPos = part.indexOf(']=');
    return bracketEqualsPos == -1 ? part.indexOf('=') : bracketEqualsPos + 1;
  }

  /// What all of [parts] add to the input size of the merge limit: the length of
  /// each distinct key as it is written, one for each value, as each may be
  /// merged as one entry, and one for each further item of a comma value. No
  /// decoder is called for it.
  static int _querySize(
    final List<String> parts,
    final int skipIndex, {
    required final bool comma,
  }) {
    final Set<String> keys = <String>{};
    int size = 0;
    for (int i = 0; i < parts.length; i++) {
      if (i == skipIndex) continue;
      final String part = parts[i];
      final int pos = _splitPosition(part);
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
    final MergeBudget budget,
  ) {
    // 1) Normalize the incoming string (drop `?`, normalize %5B/%5D to brackets).
    final String cleanStr =
        _cleanQueryString(str, ignoreQueryPrefix: options.ignoreQueryPrefix);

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
          if (p == Sentinel.charset.toString()) {
            charset = utf8;
          } else if (p == Sentinel.iso.toString()) {
            charset = latin1;
          }
          skipIndex = i;
          break;
        }
      }
    }

    budget.wholeQuery =
        () => _querySize(parts, skipIndex, comma: options.comma);

    // 5) Parse each `key=value` pair, honoring bracket-`]=` short-circuit for speed.
    final Map<String, dynamic> obj = {};

    for (i = 0; i < parts.length; ++i) {
      if (i == skipIndex) continue;

      final String part = parts[i];
      final int pos = _splitPosition(part);

      // `[]` belongs to the key, so anchor strictly at the key/value split point
      // (after %5B/%5D normalization) and do not gate on `options.parseLists`.
      final bool isEmptyBracketKey = pos > 1 &&
          part.codeUnitAt(pos - 2) == 0x5B /* '[' */ &&
          part.codeUnitAt(pos - 1) == 0x5D /* ']' */;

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
        // Decode the substring *after* '=', applying list parsing and the configured decoder.
        final bool existingKey = obj.containsKey(key);
        final bool combiningDuplicates = existingKey &&
            (options.duplicates == Duplicates.combine || isEmptyBracketKey);
        final dynamic existingValue = obj[key];
        final int currentListLength =
            combiningDuplicates && existingValue is Iterable
                ? existingValue.length
                : 0;

        final dynamic listValue = _parseListValue(
          part.substring(pos + 1),
          options,
          currentListLength,
        );
        val = Utils.apply<dynamic>(
          listValue,
          (final dynamic v) =>
              options.decodeValue(v as String?, charset: charset),
        );
        // Containers can only come from a custom decoder.
        if (listValue is List) {
          for (final dynamic item in val as List<dynamic>) {
            // Strings, the usual case, are ruled out first: that is cheaper.
            if (item is! String && (item is Map || item is Iterable)) {
              budget.returned(item as Object, obj);
            }
          }
          if (budget.needed) budget.built(val, 0);
        } else if (val is! String && (val is Map || val is Iterable)) {
          budget.returned(val as Object, obj);
        }
      }
      if (key.isEmpty) continue;

      // Optional HTML numeric entity interpretation (legacy Latin-1 queries).
      // Map one level over comma-split elements so lists and falsy decoder
      // outputs (null, 0, false, '') are preserved.
      if (!_isFalsyEntityValue(val) &&
          options.interpretNumericEntities &&
          charset == latin1) {
        if (val is Iterable) {
          final Object original = val;
          val = <dynamic>[
            for (final dynamic item in val)
              _isFalsyEntityValue(item)
                  ? item
                  : Utils.interpretNumericEntities(item.toString()),
          ];
          // Turning the entries into text is not counted; copies of them are.
          if (budget.needed) {
            budget.size(original, val.length);
            budget.built(val, budget.entries(original, val.length));
          }
        } else {
          val = Utils.interpretNumericEntities(val.toString());
        }
      }

      // Quirk: a key ending in `[]=` wraps list values and always combines duplicates.
      if (isEmptyBracketKey && val is Iterable) {
        val = [val];
        if (budget.needed) budget.built(val, 0);
      }

      val = _promoteCommaListIfNeeded(val, options, budget);

      // Duplicate key policy: combine/first/last (default: combine).
      final bool existing = obj.containsKey(key);
      switch ((existing, options.duplicates)) {
        case (true, Duplicates.combine):
        case (true, _) when isEmptyBracketKey:
          // Combine by policy, and always combine bracket-notation duplicates.
          obj[key] = budget.needed
              ? _combineRepeated(obj[key], val, options, budget)
              : Utils.combine(
                  obj[key],
                  val,
                  listLimit: options.listLimit,
                  throwOnLimitExceeded: options.throwOnLimitExceeded,
                );
          break;
        case (false, _):
        case (true, Duplicates.last):
          // New key, or `last` policy: store the current value.
          if (!existing) budget.addKey(key, pos == -1 ? part.length : pos);
          obj[key] = val;
          break;
        case (true, Duplicates.first):
          // Existing key + `first` policy: keep the original value.
          break;
      }
    }

    return obj;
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
    final MergeBudget? budget,
  }) {
    // Determine the current list length if we are appending into `[]` with a
    // canonical numeric root path (matching Node qs `lib/parse.js`, independent
    // of `options.parseLists`; Decision D10: only `List` and `String` UTF-16
    // code-unit lengths are measured, not map-owned `"length"` keys).
    int currentListLength = 0;
    if (chain.isNotEmpty && chain.last == '[]') {
      final String parentPath = chain.sublist(0, chain.length - 1).join();
      final BigInt? parentIndex = Utils.parseCanonicalIndex(parentPath);

      if (parentIndex != null &&
          val is List &&
          parentIndex < BigInt.from(val.length)) {
        final dynamic parent = val[parentIndex.toInt()];
        if (parent is List) {
          currentListLength = parent.length;
        } else if (parent is String) {
          currentListLength = parent.length;
        }
      }
    }

    // Lazily parse comma-lists once per leaf unless the caller already did.
    dynamic leaf = valuesParsed
        ? val
        : _parseListValue(
            val,
            options,
            currentListLength,
          );
    if (budget != null && !identical(leaf, val)) {
      budget.built(leaf as Object, 0);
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
        } else {
          // A set or lazy value is also read into a list to be counted: a set of
          // the caller may have no length, and what combining keeps of a lazy
          // value does not tell how many elements were read.
          final dynamic combineLeaf = leaf is Iterable &&
                  leaf is! List &&
                  (copyMemo != null || budget != null)
              ? <dynamic>[
                  for (final dynamic item in budget?.watched(leaf) ?? leaf)
                    copyMemo == null
                        ? item
                        : Utils.copyInputValue(
                            item,
                            copyMemo,
                            copiedContainers,
                            budget,
                          ),
                ]
              : leaf;
          if (budget != null && leaf is Iterable) {
            // The copy where there is one: asking a caller's own set for its
            // length would run code that decoding a `Map` input did not need.
            final Iterable<dynamic> read = combineLeaf as Iterable<dynamic>;
            budget.copying(leaf, read.length, read);
          }
          obj = options.allowEmptyLists &&
                  (leaf == '' || (options.strictNullHandling && leaf == null))
              ? List<dynamic>.empty(growable: true)
              : Utils.combine(
                  [],
                  combineLeaf,
                  listLimit: options.listLimit,
                  throwOnLimitExceeded: options.throwOnLimitExceeded,
                );
          if (budget != null) {
            final int length = obj is List ? obj.length : (obj as Map).length;
            final int held =
                leaf is Iterable ? budget.entries(leaf, length) : 0;
            budget.built(obj as Object, held);
            if (held > 0) budget.counted(obj);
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
          obj = List<dynamic>.filled(
            listIndex + 1,
            const Undefined(),
            growable: true,
          );
          obj[listIndex] = leaf;
        } else if (isValidListIndex && options.throwOnLimitExceeded) {
          Utils.throwListLimitExceeded(options.listLimit);
        } else if (isValidListIndex) {
          final Map<String, dynamic> overflowMap = obj as Map<String, dynamic>;
          overflowMap[decodedRoot] = leaf;
          Utils.markOverflowBigInt(overflowMap, index);
        } else {
          obj[decodedRoot] = leaf;
        }
        // A wrapper refers to its value without reading it.
        budget?.built(obj as Object, 0);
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

  /// Returns whether [cu] can start an allowDots segment after `.`.
  static bool _isDotSegmentStart(final int cu) => switch (cu) {
        (>= 0x41 && <= 0x5A) || // A-Z
        (>= 0x61 && <= 0x7A) || // a-z
        (>= 0x30 && <= 0x39) || // 0-9
        0x5F || // _
        0x2D => // -
          true,
        _ => false,
      };

  /// Convert top‑level dots to bracket segments (depth‑aware).
  /// - Only dots at depth == 0 split.
  /// - Dots inside `[...]` are preserved.
  /// - Degenerate cases are preserved and do not create empty segments:
  ///   * ".[" (e.g., "a.[b]") skips the dot so "a.[b]" behaves like "a[b]".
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

          if (hasNext && next == '[') {
            // Degenerate ".[" → skip the dot so "a.[b]" behaves like "a[b]".
            i++; // consume the '.'
          } else if (!hasNext || next == '.') {
            // Preserve literal dot for trailing/duplicate dots.
            sb.write('.');
            i++;
          } else {
            // Normal split: convert top-level ".a" or "a.b" into a bracket segment.
            final int start = ++i;
            int j = start;
            if (start >= s.length || !_isDotSegmentStart(s.codeUnitAt(start))) {
              // keep as literal if next char isn't an ident start
              sb.write('.');
              continue;
            }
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

  /// Normalizes the raw query-string prior to tokenization:
  /// - Optionally drops exactly one leading `?` (when `ignoreQueryPrefix` is true).
  /// - Rewrites percent-encoded bracket characters (%5B/%5b → '[', %5D/%5d → ']')
  ///   in a single pass for faster downstream bracket parsing.
  static String _cleanQueryString(
    String str, {
    required final bool ignoreQueryPrefix,
  }) {
    // Drop exactly one leading '?' (qs semantics) — not all leading question marks.
    if (ignoreQueryPrefix &&
        str.isNotEmpty &&
        str.codeUnitAt(0) == 0x3F /* '?' */) {
      str = str.substring(1);
    }

    if (str.length < 3) return str;

    // Single-pass scan; we avoid full percent-decoding and only normalize
    // bracket tokens that matter for key splitting.
    final StringBuffer sb = StringBuffer();
    final int n = str.length;
    int i = 0;

    while (i < n) {
      final int c = str.codeUnitAt(i);

      // Match "%5B" / "%5b" -> '['  and  "%5D" / "%5d" -> ']'
      if (c == 0x25 /* '%' */ && i + 2 < n) {
        final int c1 = str.codeUnitAt(i + 1);

        if (c1 == 0x35 /* '5' */) {
          final int c2 = str.codeUnitAt(i + 2);
          if (c2 == 0x42 /* 'B' */ || c2 == 0x62 /* 'b' */) {
            sb.writeCharCode(0x5B); // '['
            i += 3;
            continue;
          } else if (c2 == 0x44 /* 'D' */ || c2 == 0x64 /* 'd' */) {
            sb.writeCharCode(0x5D); // ']'
            i += 3;
            continue;
          }
        }
      }

      sb.writeCharCode(c);
      i++;
    }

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

  /// Computes the collision root for a structured [key].
  ///
  /// This uses `_splitKeyIntoSegments` so root extraction follows the same
  /// dot/bracket/depth rules as full decode. For leading bracket keys like
  /// `[]` the root normalizes to `'0'` to match existing merge semantics.
  static String _leadingStructuredRoot(
    final String key,
    final DecodeOptions options,
  ) {
    final List<String> segments = _$Decode._splitKeyIntoSegments(
      originalKey: key,
      allowDots: options.allowDots,
      maxDepth: options.depth,
      strictDepth: options.strictDepth,
    );
    if (segments.isEmpty) return key;

    final String first = segments.first;
    if (!first.startsWith('[')) return first;

    final int last = first.lastIndexOf(']');
    final String cleanRoot =
        last > 0 ? first.substring(1, last) : first.substring(1);
    return cleanRoot.isEmpty ? '0' : cleanRoot;
  }

  /// Pre-scans tokenized keys for decode fast-path decisions.
  ///
  /// Produces:
  /// - [StructuredKeyScan.hasAnyStructuredSyntax] for flat-query early return
  /// - [StructuredKeyScan.structuredKeys] for per-key bypass checks
  /// - [StructuredKeyScan.structuredRoots] to preserve flat/structured root
  ///   collision behavior (for example `a=1` with `a[b]=2`)
  static StructuredKeyScan _scanStructuredKeys(
    final Map<String, dynamic> tempObj,
    final DecodeOptions options,
  ) {
    if (tempObj.isEmpty) return const StructuredKeyScan.empty();

    final bool allowDots = options.allowDots;
    final Set<String> roots = <String>{};
    final Set<String> structuredKeys = <String>{};
    for (final String key in tempObj.keys) {
      final int splitAt = _firstStructuredSplitIndex(key, allowDots);

      if (splitAt < 0) continue;
      structuredKeys.add(key);

      if (splitAt == 0) {
        roots.add(_leadingStructuredRoot(key, options));
      } else {
        roots.add(key.substring(0, splitAt));
      }
    }

    if (structuredKeys.isEmpty) return const StructuredKeyScan.empty();
    return StructuredKeyScan(
      hasAnyStructuredSyntax: true,
      structuredRoots: roots,
      structuredKeys: structuredKeys,
    );
  }
}
