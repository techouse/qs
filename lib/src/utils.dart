import 'dart:collection' show HashMap, HashSet, LinkedHashMap, SplayTreeMap;
import 'dart:convert' show Encoding, utf8;

import 'package:meta/meta.dart' show internal, visibleForTesting;
import 'package:qs_dart/src/enums/format.dart';
import 'package:qs_dart/src/enums/merge_phase.dart';
import 'package:qs_dart/src/models/decode_options.dart';
import 'package:qs_dart/src/models/merge_frame.dart';
import 'package:qs_dart/src/models/sparse_list.dart';
import 'package:qs_dart/src/models/undefined.dart';
import 'package:qs_dart/src/utils/codec.dart' as codec;

part 'utils/combine.dart';
part 'utils/compact.dart';
part 'utils/copy.dart';
part 'utils/list_limits.dart';
part 'utils/map_keys.dart';
part 'utils/merge.dart';
part 'utils/merge_iter.dart';
part 'utils/merge_start.dart';
part 'utils/metadata.dart';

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
  /// Maximum safe canonical array index (`2^53 - 1`, Decision D9).
  ///
  /// ### Canonical Numeric Index Domain (Decision D9)
  /// - Canonical bracket, overflow, and conflict indices are strictly
  ///   non-negative ASCII decimal strings without leading zeros in
  ///   `0..=maxSafeArrayIndex` (`9007199254740991`).
  /// - Matches the exact lossless IEEE-754 integer domain across Dart VM,
  ///   `dart2js`, Rust, Kotlin, and Python; numeric-looking keys `>= 2^53` stay
  ///   ordinary string map keys instead of reproducing JS precision-loss
  ///   overwrites (`2^53 + 1 === 2^53`).
  /// - [parseCanonicalIndex] bounds length to `<= 16` ASCII digits before
  ///   parsing `BigInt`, and [_parseBoundedGeneratedIndex] bounds digit width
  ///   to the active overflow index width.
  /// - Overflow appends and scalar-first shifts use exact `BigInt` arithmetic,
  ///   skip occupied explicit string keys without overwriting user data, and
  ///   lazily record generated indices `> maxSafeArrayIndex` (plus exact
  ///   `String` key references via `Set<String>.identity()` on pure identity
  ///   maps) so subsequent shifts move generated slots monotonically while
  ///   leaving explicit keys untouched.
  @internal
  static final BigInt maxSafeArrayIndex = BigInt.parse('9007199254740991');

  /// Elements visited or copied while merging and compacting. It counts only
  /// when assertions are on, so that a test can check how decoding scales
  /// without timing it.
  @visibleForTesting
  static int debugDecodeWork = 0;

  /// Parses [key] as a canonical ASCII non-negative decimal integer in
  /// `0..=maxSafeArrayIndex` without leading zeros.
  @internal
  static BigInt? parseCanonicalIndex(final String key) =>
      _parseCanonicalIndex(key);

  /// Marks a map as an overflow container with the given `int` max index.
  @internal
  static T markOverflow<T extends Map<dynamic, dynamic>>(
    final T obj,
    final int maxIndex,
  ) =>
      _markOverflow<T>(obj, maxIndex);

  /// Marks a map as an overflow container with a [BigInt] max index and
  /// optional generated-index provenance.
  @internal
  static T markOverflowBigInt<T extends Map<dynamic, dynamic>>(
    final T obj,
    final BigInt maxIndex, {
    final Set<BigInt>? generatedIndices,
    final Set<String>? generatedKeyRefs,
  }) =>
      _markOverflowBigInt<T>(obj, maxIndex,
          generatedIndices: generatedIndices,
          generatedKeyRefs: generatedKeyRefs);

  /// Returns `true` if the given object is marked as an overflow container.
  @internal
  static bool isOverflow(final dynamic obj) => _isOverflow(obj);

  /// Returns the tracked max numeric index for an overflow map, or `null`.
  @internal
  static BigInt? getOverflowIndex(final Map<dynamic, dynamic> obj) =>
      _getOverflowIndexOrNull(obj);

  /// Returns the tracked generated overflow indices (`> maxSafeArrayIndex`), or `null`.
  @internal
  static Set<BigInt>? getOverflowGeneratedIndices(
    final Map<dynamic, dynamic> obj,
  ) =>
      _getOverflowGeneratedIndices(obj);

  /// Returns the tracked generated key references on pure identity maps, or `null`.
  @internal
  static Set<String>? getOverflowGeneratedKeyRefs(
    final Map<dynamic, dynamic> obj,
  ) =>
      _getOverflowGeneratedKeyRefs(obj);

  /// Marks a container (`List` or `Map`) as produced by a `strictMerge` conflict.
  @internal
  static T markConflict<T extends Object>(
    final T obj,
    final BigInt maxIndex,
  ) =>
      _markConflict<T>(obj, maxIndex);

  /// Returns `true` if [obj] is marked as a `strictMerge` conflict container.
  @internal
  static bool isConflict(final dynamic obj) => _isConflict(obj);

  /// Copies the entries of the top-level structured input map in iteration order
  /// without aliasing [input] into [memo] or [copiedContainers] and without
  /// collapsing distinct keys from identity or custom-equality top-level maps.
  @internal
  static List<MapEntry<String, dynamic>> copyTopLevelInputEntries(
    final Map<String, dynamic> input,
    final Map<Object, Object> memo,
    final Set<Object> copiedContainers,
  ) =>
      _copyTopLevelInputEntries(input, memo, copiedContainers);

  /// Resolves [value] to its latest promoted/widened container representative.
  @internal
  static dynamic resolveReplacement(
    final dynamic value,
    final Map<Object, Object>? replacements,
  ) =>
      _resolveReplacement(value, replacements);

  /// Iteratively copies structured input containers (`Map` and `List`),
  /// preserving shared references, cycles, overflow/conflict metadata, and
  /// key-equality semantics while leaving `Set`, generic non-`List` `Iterable`,
  /// and opaque objects intact by reference.
  @internal
  static dynamic copyInputValue(
    final dynamic value,
    final Map<Object, Object> memo, [
    final Set<Object>? copiedContainers,
  ]) =>
      _copyInputValue(value, memo, copiedContainers);

  /// A shallow copy of [map] with its key equality and overflow metadata.
  @internal
  static Map<dynamic, dynamic> copyMap(final Map<dynamic, dynamic> map) =>
      _copyMap(map);

  @internal
  static Map<String, dynamic> createDefinedIndexMap(final List<dynamic> list) =>
      _createDefinedIndexMap(list);

  @internal
  static Never throwListLimitExceeded(final int listLimit) =>
      _throwListLimitExceeded(listLimit);

  /// Deeply merges `source` into `target` while preserving insertion order
  /// and list semantics used by `qs`.
  ///
  /// Rules of thumb:
  /// - If `source` is [Undefined] (no value), returns `target` unchanged.
  ///   `null` is a value and is merged like any other (`merge('x', null)` is
  ///   `['x', null]`), as in Node `qs` 6.17.2.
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
    final Map<Object, Object>? copyMemo,
    final bool trackCycles = false,
    final Set<Object>? copiedContainers,
    final Map<Object, Object>? widenedReplacements,
  ]) =>
      _merge(target, source, options, copyMemo, trackCycles, copiedContainers,
          widenedReplacements);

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
  }) =>
      // ignore: deprecated_member_use_from_same_package
      codec.escape(str, format: format);

  /// Dart representation of JavaScript’s deprecated `unescape` function.
  ///
  /// See MDN: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/unescape
  ///
  /// Used only for latin1 compatibility in [decode]. Prefer
  /// `Uri.decodeComponent` for UTF‑8.
  @internal
  @visibleForTesting
  @Deprecated('Use Uri.decodeComponent instead')
  static String unescape(final String str) =>
      // ignore: deprecated_member_use_from_same_package
      codec.unescape(str);

  /// Formats a [double] like JavaScript `String(x)`.
  ///
  /// `double.toString` already writes the shortest round-trip digits with
  /// JavaScript's notation rules (plain when `1e-6 <= |x| < 1e21`, otherwise
  /// `1e+21` / `1e-7`), but on the VM it adds `.0` to whole numbers and keeps
  /// the sign of `-0.0`. JavaScript writes `2` and `0`.
  static String formatDouble(final double value) => codec.formatDouble(value);

  /// Stringifies a scalar or key like JavaScript `String(x)`: doubles via
  /// [formatDouble], anything else via `toString()`.
  static String toJsString(final Object? value) => codec.toJsString(value);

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
  static String encode(
    final dynamic value, {
    final Encoding charset = utf8,
    final Format? format = Format.rfc3986,
  }) =>
      codec.encode(value, charset: charset, format: format);

  /// Decodes a percent-encoded token back to a scalar string.
  ///
  /// - Treats `'+'` as space before decoding (URL form semantics).
  /// - UTF‑8 path uses `Uri.decodeComponent`; on parse errors the original
  ///   string (with `'+'` → space) is returned.
  /// - latin1 path replaces `%XX` sequences via [unescape]; failures fall back
  ///   to returning the input unchanged (after `'+'` handling).
  ///
  /// Returns `null` if `str` is `null`.
  static String? decode(final String? str, {final Encoding? charset = utf8}) =>
      codec.decode(str, charset: charset);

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
  ]) =>
      codec.isNonNullishPrimitive(val, skipNulls);

  /// Generic emptiness predicate for values handled by the encoder.
  ///
  /// Treats `null`, [Undefined], empty strings, empty iterables and empty maps
  /// as “empty”.
  static bool isEmpty(final dynamic val) => codec.isEmpty(val);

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
  static String interpretNumericEntities(final String s) =>
      codec.interpretNumericEntities(s);

  /// Removes [Undefined] markers from maps/lists **in place** for owned
  /// containers, and copies-on-write any borrowed (unowned) container whose
  /// reachable graph needs compaction.
  ///
  /// - Traverses iteratively with an **identity-based** visited set to tolerate
  ///   cycles without recursion.
  /// - Preserves insertion order of `Map`/`List`.
  /// - Leaves borrowed containers that need no compaction untouched by identity.
  /// - Safe for decode results (decode tracks owned containers in
  ///   [copiedContainers]); when [copiedContainers] is `null`, all visited
  ///   containers are treated as owned and mutated in place.
  ///
  /// Returns the same `root` instance for chaining.
  static Map<String, dynamic> compact(
    final Map<String, dynamic> root, [
    final Map<Object, Object>? widenedReplacements,
    final Set<Object>? copiedContainers,
  ]) =>
      _compact(root, widenedReplacements, copiedContainers);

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
  }) =>
      _combine(a, b,
          listLimit: listLimit, throwOnLimitExceeded: throwOnLimitExceeded);

  /// Applies `fn` to a scalar or maps it over an iterable, returning the result.
  ///
  /// Handy when a caller may pass a single value or a collection.
  static dynamic apply<T>(dynamic val, final T Function(T) fn) =>
      _apply<T>(val, fn);

  /// Create an index-keyed map from an iterable.
  static Map<String, dynamic> createIndexMap(final Iterable it) =>
      _createIndexMap(it);
}

bool _countWork(final int elements) {
  Utils.debugDecodeWork += elements;
  return true;
}
