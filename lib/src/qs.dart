import 'dart:collection' show HashMap, HashSet, UnmodifiableListView;
import 'dart:convert' show latin1, utf8, Encoding;
import 'dart:math' show max;
import 'dart:typed_data' show ByteBuffer, Uint8List;

import 'package:qs_dart/src/enums/duplicates.dart';
import 'package:qs_dart/src/enums/encode_phase.dart';
import 'package:qs_dart/src/enums/format.dart';
import 'package:qs_dart/src/enums/list_format.dart';
import 'package:qs_dart/src/enums/sentinel.dart';
import 'package:qs_dart/src/models/decode_options.dart';
import 'package:qs_dart/src/models/encode_config.dart';
import 'package:qs_dart/src/models/encode_frame.dart';
import 'package:qs_dart/src/models/encode_options.dart';
import 'package:qs_dart/src/models/key_path_node.dart';
import 'package:qs_dart/src/models/merge_budget.dart';
import 'package:qs_dart/src/models/sparse_list.dart';
import 'package:qs_dart/src/models/structured_key_scan.dart';
import 'package:qs_dart/src/models/undefined.dart';
import 'package:qs_dart/src/models/value_sentinel.dart';
import 'package:qs_dart/src/utils.dart';

part 'extensions/decode.dart';
part 'extensions/decode_duplicates.dart';
part 'extensions/decode_keys.dart';
part 'extensions/encode.dart';
part 'extensions/encode_comma.dart';

/// # QS (Dart)
///
/// Reference-style query‑string codec that mirrors the semantics of the
/// popular Node `qs` library. Provides two entry points: [decode] and
/// [encode].
///
/// Highlights
/// - RFC 3986, RFC 1738, and WHATWG `URLSearchParams` output formatting via [Format].
/// - Multiple list notations via [ListFormat].
/// - Duplicate handling on decode via [Duplicates].
/// - Pluggable encoder/decoder, custom key sorting and filtering hooks.
/// - Optional query prefix and charset sentinel emission.
/// - Targets Node `qs` v6.17.2 compatibility across Dart VM and `dart2js`.
final class QS {
  /// Decode a query string or a pre-parsed map into a structured map.
  ///
  /// - `input` may be:
  ///   * a query [String] (e.g. `"a=1&b[c]=2"`), or
  ///   * a pre-tokenized `Map<String, dynamic>` produced by a custom tokenizer.
  /// - When `input` is `null` or the empty string, `{}` is returned.
  /// - Throws [ArgumentError] if `input` is neither a `String` nor a
  ///   `Map<String, dynamic>`.
  /// - Throws [RangeError] when merging or copying repeated references to one
  ///   container (held by a `Map` input, or returned by a custom decoder) visits
  ///   too many entries: more than 100,000 and more than ten times the size of
  ///   the input. This does not depend on
  ///   [DecodeOptions.throwOnLimitExceeded].
  ///
  /// See [DecodeOptions] for delimiter, nesting depth, numeric-entity handling,
  /// duplicates policy, and other knobs.
  static Map<String, dynamic> decode(
    final dynamic input, [
    DecodeOptions? options,
  ]) {
    options ??= const DecodeOptions();
    // Default to the library's safe, Node-`qs` compatible settings.
    options.validate();

    // Fail fast on unsupported input shapes to avoid ambiguous behavior.
    if (!(input is String? || input is Map<String, dynamic>?)) {
      throw ArgumentError.value(
        input,
        'input',
        'The input must be a String or a Map<String, dynamic>',
      );
    }

    // Normalize `null` / empty string to an empty map.
    if (input?.isEmpty ?? true) {
      return <String, dynamic>{};
    }

    final bool decodeFromString = input is String;
    final Map<Object, Object>? copyMemo =
        decodeFromString ? null : Map<Object, Object>.identity();
    // Containers the decoder created itself (or copied from the input) and may
    // therefore mutate in place while merging; caller-owned values never enter
    // this set, so they are still copied before any change.
    final Set<Object> copiedContainers = Set<Object>.identity();
    final Map<Object, Object>? widenedReplacements =
        decodeFromString ? null : Map<Object, Object>.identity();

    final MergeBudget budget = MergeBudget(
      copiedContainers,
      splitCommas: !decodeFromString && options.comma,
    );
    final Map<String, dynamic>? tempObj = decodeFromString
        ? _$Decode._parseQueryStringValues(
            input,
            options,
            copiedContainers,
            budget,
          )
        : null;
    if (!decodeFromString) budget.input = input as Map<String, dynamic>;
    final List<MapEntry<String, dynamic>>? structuredEntries = decodeFromString
        ? null
        : Utils.copyTopLevelInputEntries(
            input as Map<String, dynamic>,
            copyMemo!,
            copiedContainers,
            budget,
          );

    final StructuredKeyScan structuredKeyScan =
        decodeFromString && tempObj!.isNotEmpty
            ? _scanStructuredKeys(tempObj, options)
            : const StructuredKeyScan.empty();

    if (decodeFromString && !structuredKeyScan.hasAnyStructuredSyntax) {
      copiedContainers.add(tempObj!);
      return Utils.compact(tempObj, null, copiedContainers);
    }

    Map<String, dynamic> obj = {};
    copiedContainers.add(obj);

    // Merge each parsed key into the accumulator using the same rules as Node `qs`.
    final DecodeOptions effectiveOptions = options;
    void processEntry(final String key, final dynamic value) {
      if (decodeFromString &&
          !structuredKeyScan.structuredKeys.contains(key) &&
          !structuredKeyScan.structuredRoots.contains(key) &&
          !obj.containsKey(key)) {
        obj[key] = value;
        return;
      }

      // Node `qs` makes nothing of an empty key, which only a `Map` input has.
      if (key.isEmpty) return;

      final dynamic parsed = _parseKeys(
        key,
        value,
        effectiveOptions,
        decodeFromString,
        copyMemo,
        copiedContainers,
        widenedReplacements,
        budget,
      );

      // Adopt the first parsed map, unless it is a value a custom decoder
      // returned for a `[]` key (which later keys must not change) or an
      // overflow list fragment (which must merge into the root object).
      if (obj.isEmpty &&
          parsed is Map<String, dynamic> &&
          copiedContainers.contains(parsed) &&
          !Utils.isOverflow(parsed)) {
        obj = parsed;
      } else {
        obj = Utils.merge(
          obj,
          parsed,
          effectiveOptions,
          copyMemo,
          !decodeFromString,
          copiedContainers,
          widenedReplacements,
          budget,
        ) as Map<String, dynamic>;
      }
    }

    if (decodeFromString) {
      // JavaScript enumerates array-index property names (< 2^32 - 1) before
      // bracket and dot keys. Move only plain canonical-index keys that collide
      // with a structured root (including positions from a top-level `[]`
      // group) while keeping insertion order for unrelated keys.
      final List<(BigInt, String)> prioritizedList = <(BigInt, String)>[];
      final Set<String> prioritizedKeys = <String>{};
      final BigInt jsMaxArrayIndex = BigInt.from(4294967295);
      for (final String key in tempObj!.keys) {
        if (structuredKeyScan.structuredKeys.contains(key) ||
            !structuredKeyScan.structuredRoots.contains(key)) {
          continue;
        }
        final BigInt? index = Utils.parseCanonicalIndex(key);
        if (index != null && index < jsMaxArrayIndex) {
          prioritizedList.add((index, key));
          prioritizedKeys.add(key);
        }
      }
      if (prioritizedList.length > 1) {
        prioritizedList.sort((a, b) => a.$1.compareTo(b.$1));
      }
      for (final (_, String key) in prioritizedList) {
        processEntry(key, tempObj[key]);
      }
      for (final MapEntry<String, dynamic> entry in tempObj.entries) {
        if (!prioritizedKeys.contains(entry.key)) {
          processEntry(entry.key, entry.value);
        }
      }
    } else {
      for (final MapEntry<String, dynamic> entry in structuredEntries!) {
        processEntry(entry.key, entry.value);
      }
    }

    // Drop undefined/empty leaves (and rewrite any widened map aliases) to match reference behavior.
    return Utils.compact(obj, widenedReplacements, copiedContainers);
  }

  /// Encode a map/iterable into a query string.
  ///
  /// - `object` may be:
  ///   * a `Map` (encoded as key/value pairs; keys are written as text, as in
  ///     a nested map),
  ///   * an `Iterable` (encoded as an index‑keyed map: `0`, `1`, …), or
  ///   * `null` or anything else (returns the empty string).
  /// - If [EncodeOptions.filter] is a function, it is invoked like the
  ///   Node `qs` filter; if it's an iterable, it specifies the exact
  ///   key order/selection.
  /// - Keys are optionally sorted via [EncodeOptions.sort].
  /// - [EncodeOptions.addQueryPrefix] and [EncodeOptions.charsetSentinel]
  ///   control the leading `?` and sentinel token emission.
  ///
  /// See [EncodeOptions] for details about list formats, output format, and hooks.
  static String encode(final Object? object, [EncodeOptions? options]) {
    options ??= const EncodeOptions();
    // Use default encoding settings unless overridden by the caller.
    options.validate();

    // Normalize supported inputs into a map we can traverse. A map that is not
    // a `Map<String, dynamic>` is used as it is, like a nested map: a copy
    // could drop entries or change how its keys compare.
    Map<dynamic, dynamic> obj = switch (object) {
      Map<String, dynamic> map => <String, dynamic>{...map},
      Map<dynamic, dynamic> map => map,
      Iterable iterable => Utils.createIndexMap(iterable),
      _ => <String, dynamic>{},
    };

    final StringBuffer payload = StringBuffer();
    bool hasPayload = false;
    final String delimiter = options.delimiter;

    void addFragment(String value) {
      if (hasPayload) {
        payload.write(delimiter);
      }
      payload.write(value);
      hasPayload = true;
    }

    // Nothing to encode.
    if (obj.isEmpty) {
      return '';
    }

    List? objKeys;
    dynamic effectiveFilter = options.filter;

    // Support the two `qs` filter forms: function and whitelist iterable.
    if (options.filter is Function) {
      obj = options.filter?.call('', obj);
    } else if (options.filter is Iterable) {
      // Copy so `sort` never mutates the caller's iterable and nested levels
      // inherit the sorted whitelist order.
      objKeys = List<dynamic>.of(options.filter as Iterable);
      effectiveFilter = objKeys;
    }

    objKeys ??= obj.keys.toList();

    // Deterministic key order if a sorter is provided.
    if (options.sort is Function) {
      objKeys.sort(options.sort);
    }

    // Active-path set used by the encoder for cycle detection across frames.
    final Set<Object> sideChannel = HashSet<Object>.identity();
    final ListFormatGenerator gen = options.listFormat.generator;
    final bool commaRoundTrip = identical(gen, ListFormat.comma.generator) &&
        options.commaRoundTrip == true;
    final bool commaCompactNulls = identical(gen, ListFormat.comma.generator) &&
        options.commaCompactNulls == true;
    final EncodeConfig rootConfig = EncodeConfig(
      generateArrayPrefix: gen,
      commaRoundTrip: commaRoundTrip,
      commaCompactNulls: commaCompactNulls,
      depth: options.depth,
      allowEmptyLists: options.allowEmptyLists,
      strictNullHandling: options.strictNullHandling,
      skipNulls: options.skipNulls,
      encodeDotInKeys: options.encodeDotInKeys,
      encoder: options.encode ? options.encoder : null,
      customEncoder: options.hasCustomEncoder,
      serializeDate: options.serializeDate,
      sort: options.sort,
      filter: effectiveFilter,
      allowDots: options.allowDots,
      format: options.format,
      formatter: options.formatter,
      encodeValuesOnly: options.encodeValuesOnly,
      charset: options.charset,
    );

    final bool stringKeys = obj is Map<String, dynamic>;
    for (int i = 0; i < objKeys.length; i++) {
      final key = objKeys[i];

      // A `Map<String, dynamic>` takes String keys only. Any other map is read
      // like a nested one, where only a null `filter` entry names no key.
      if (stringKeys
          ? key is! String
          : key == null && options.filter is Iterable) {
        continue;
      }

      dynamic value;
      bool undefined;
      try {
        value = obj[key];
        undefined = !obj.containsKey(key);
      } catch (_) {
        // A `Map<String, dynamic>` is asked only for its own kind of key, so
        // its error is not about the key. Pass it on.
        if (stringKeys) rethrow;
        // As below the root: a key the map cannot look up is not there.
        value = null;
        undefined = true;
      }

      if (value == null && options.skipNulls) {
        continue;
      }

      final String keyString = key is String ? key : Utils.toJsString(key);
      final encoded = _$Encode._encode(
        value,
        undefined: undefined,
        sideChannel: sideChannel,
        prefix: options.encodeDotInKeys && keyString.contains('.')
            ? keyString.replaceAll('.', '%2E')
            : keyString,
        rootConfig: rootConfig,
      );

      if (encoded is Iterable) {
        for (final e in encoded) {
          if (e != null) {
            addFragment(e as String);
          }
        }
      } else if (encoded != null) {
        addFragment(encoded as String);
      }
    }
    // Nothing was written: no prefix and no sentinel either (Node qs).
    if (payload.isEmpty) {
      return '';
    }

    final StringBuffer out = StringBuffer();

    if (options.addQueryPrefix) {
      out.write('?');
    }

    // Optionally emit the charset sentinel (mirrors Node `qs`).
    if (options.charsetSentinel) {
      out.write(switch (options.charset) {
        // encodeURIComponent('&#10003;')
        // the "numeric entity" representation of a checkmark
        latin1 => '${Sentinel.iso}$delimiter',

        // encodeURIComponent('✓')
        utf8 => '${Sentinel.charset}$delimiter',
        _ => '',
      });
    }

    // Append the payload after any optional prefix/sentinel.
    out.write(payload);

    return out.toString();
  }
}
