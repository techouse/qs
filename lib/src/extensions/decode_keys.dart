// Key splitting, dot conversion, and structure building from key segments.
//
// Responsibilities:
// - Splits a key into bracket segments (`_splitKeyIntoSegments`), after
//   converting top-level dots (`_dotToBracketTopLevel`).
// - Builds the nested value of one key (`_parseKeys`, `_parseObject`).
// - Finds the structured keys and the roots they use (`_scanStructuredKeys`).
//
// Dependencies: `_$Decode._parseListValue` (`decode.dart`) and
// `_promoteCommaListIfNeeded` (`decode_duplicates.dart`).

part of '../qs.dart';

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
dynamic _parseObject(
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
      : _$Decode._parseListValue(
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
dynamic _parseKeys(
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
List<String> _splitKeyIntoSegments({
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
String _dotToBracketTopLevel(final String s) {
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

/// Returns the earliest index in [key] that signals structured syntax.
///
/// Structured syntax is:
/// - `[` always
/// - `.` when [allowDots] is true
/// - `%2E`/`%2e` when [allowDots] is true and keys are still encoded
///
/// Returns `-1` when no structured marker is present.
int _firstStructuredSplitIndex(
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
int _recordLeadingStructuredRoots(
  final String key,
  final dynamic value,
  final DecodeOptions options,
  final Set<String> roots,
  final Set<Object> visitedEmptyContainers,
) {
  final List<String> segments = _splitKeyIntoSegments(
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
StructuredKeyScan _scanStructuredKeys(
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
