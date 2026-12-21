part of '../qs.dart';

/// Encoding engine used by [QS.encode].
///
/// This module mirrors the shape and behavior of the Node `qs` encoder:
/// - Stable output: caller-supplied traversal order and optional sort callback.
/// - Rich key syntax: bracket/indices/repeat/comma list formats; dotted keys; dot-encoding.
/// - Safety: cycle detection via a side-channel; depth driven by the object graph only.
/// - Ergonomics: optional custom value encoder, date serializer, and formatter.
///
/// Implementation notes:
/// - *undefined* (bool parameter): marks a missing value (e.g., absent map key) rather than
///   a present-but-null value. This affects whether we emit a key or skip it.
/// - *sideChannel* (`Set<Object>`): tracks the active traversal path for O(1)
///   cycle detection.
/// - *prefix*: seeds the root [KeyPathNode] for traversal; child paths are
///   advanced via `KeyPathNode.append(...)`.

extension _$Encode on QS {
  /// Pre-instantiated generators for built-in list formats, so we can compare by
  /// identity rather than stringly-typed name checks in hot code paths.
  static final ListFormatGenerator _indicesGenerator =
      ListFormat.indices.generator;
  static final ListFormatGenerator _bracketsGenerator =
      ListFormat.brackets.generator;
  static final ListFormatGenerator _repeatGenerator =
      ListFormat.repeat.generator;
  static final ListFormatGenerator _commaGenerator = ListFormat.comma.generator;

  /// Decodes a byte buffer using the configured charset.
  static String _byteBufferToString(
    final ByteBuffer buffer,
    final Encoding charset,
  ) =>
      charset == utf8
          ? utf8.decode(buffer.asUint8List(), allowMalformed: true)
          : latin1.decode(buffer.asUint8List());

  static const int _minCacheSubtreeWork = 16;

  static final Type _dynGrowableListType = <dynamic>[].runtimeType;

  /// Exact runtime types of built-in Dart `List` implementations across VM,
  /// AOT, `dart2js`, and Dart 3.0.0. Custom `List` subclasses, views such as
  /// `UnmodifiableListView`, `Set`s, and lazy `Iterable`s are excluded.
  static final Set<Type> _trustedListTypes = <Type>{
    _dynGrowableListType,
    List<dynamic>.filled(0, null).runtimeType,
    List<dynamic>.unmodifiable(const <dynamic>[]).runtimeType,
    const <dynamic>[].runtimeType,
    <Object?>[].runtimeType,
    List<Object?>.filled(0, null).runtimeType,
    List<Object?>.unmodifiable(const <Object?>[]).runtimeType,
    const <Object?>[].runtimeType,
    <Object>[].runtimeType,
    List<Object>.filled(0, 0).runtimeType,
    List<Object>.unmodifiable(const <Object>[]).runtimeType,
    const <Object>[].runtimeType,
    <String>[].runtimeType,
    List<String>.filled(0, '').runtimeType,
    List<String>.unmodifiable(const <String>[]).runtimeType,
    const <String>[].runtimeType,
    <String?>[].runtimeType,
    <int>[].runtimeType,
    <int?>[].runtimeType,
    <double>[].runtimeType,
    <double?>[].runtimeType,
    <num>[].runtimeType,
    <num?>[].runtimeType,
    <bool>[].runtimeType,
    <bool?>[].runtimeType,
    <DateTime>[].runtimeType,
    <DateTime?>[].runtimeType,
    <List<dynamic>>[].runtimeType,
    List<List<dynamic>>.filled(0, const <dynamic>[]).runtimeType,
    <List<Object?>>[].runtimeType,
    <List<Object>>[].runtimeType,
    <List<String>>[].runtimeType,
    <List<String?>>[].runtimeType,
    <Iterable<dynamic>>[].runtimeType,
    <Iterable<Object?>>[].runtimeType,
    <Iterable<Object>>[].runtimeType,
  };

  static bool _isTrustedCleanList(final Object value) {
    if (value is! List || value is UnmodifiableListView || value is TypedData) {
      return false;
    }
    final Type runtimeType = value.runtimeType;
    return identical(runtimeType, _dynGrowableListType) ||
        _trustedListTypes.contains(runtimeType);
  }

  static bool _isInertCommaScalar(final dynamic value) =>
      value == null ||
      value is String ||
      value is num ||
      value is bool ||
      value is ByteBuffer;

  /// Prepares one element of a comma-format list, as Node `qs` does before it
  /// calls the encoder: a `DateTime` becomes its serialized text, also inside
  /// nested lists, and an `Iterable` that is already being joined becomes `''`,
  /// which ends a cycle. Containers keep their type; one that needed a change
  /// is returned as a copy.
  ///
  /// [level] is the nesting depth of [value]. Traversal uses its own stack, so
  /// deeply nested input cannot overflow the call stack, and it stops at
  /// [EncodeConfig.depth] like the rest of the encoder.
  ///
  /// Trusted built-in `List` subgraphs that complete acyclic, unchanged, and
  /// without user callbacks are memoised by object identity for the lifetime of
  /// this preparation pass together with their maximum non-empty subtree depth
  /// (so reuse at a deeper level preserves [EncodeConfig.depth] identically).
  static dynamic _serializeJoined(
    final dynamic value,
    final EncodeConfig config,
    final int level, {
    final _CommaDatePrepState? prepState,
  }) {
    if (value is! Iterable) {
      if (value is DateTime) {
        if (config.serializeDate != null) {
          prepState?.invalidate();
          return config.serializeDate!(value);
        }
        return value.toIso8601String();
      }
      return value;
    }

    final bool ownsState = prepState == null;
    final _CommaDatePrepState state = prepState ?? _CommaDatePrepState();
    final bool hasDepthLimit = config.depth != double.infinity;
    final Set<Object>? seen = state.cacheDisabled
        ? null
        : (state.seen ??= HashSet<Object>.identity());

    try {
      if (!state.cacheDisabled) {
        if (state.cachingActive) {
          final int? cachedRoot = state.cleanMeta?[value];
          if (cachedRoot != null) {
            final int cachedDepth = cachedRoot >> 1;
            if (cachedDepth > 0 &&
                hasDepthLimit &&
                level + cachedDepth > config.depth) {
              throw RangeError(
                'Input depth exceeded depth option of ${config.depth}',
              );
            }
            state.lastTopLevelInert = (cachedRoot & 1) != 0;
            return value;
          }
        } else if (!seen!.add(value)) {
          state.cachingActive = true;
        }
      }

      final bool rootTrusted;
      if (state.cachingActive && !state.cacheDisabled) {
        rootTrusted = _isTrustedCleanList(value);
        if (!rootTrusted) {
          state.invalidate();
        }
      } else {
        rootTrusted = false;
      }

      final Set<Object> ancestors = HashSet<Object>.identity();
      final List<_Joining> stack = <_Joining>[];

      void enter(final Iterable<dynamic> source, final bool cacheable) {
        ancestors.add(source);
        final _Joining frame = _Joining(source, cacheable: cacheable);
        stack.add(frame);
        if (frame.items.isNotEmpty &&
            hasDepthLimit &&
            level + stack.length > config.depth) {
          throw RangeError(
            'Input depth exceeded depth option of ${config.depth}',
          );
        }
      }

      enter(value, rootTrusted);
      while (true) {
        final _Joining frame = stack.last;
        if (frame.index < frame.items.length) {
          final dynamic element = frame.items[frame.index];
          if (element is! Iterable) {
            frame.work++;
            if (element is DateTime) {
              if (config.serializeDate != null && !state.cacheDisabled) {
                state.invalidate();
              }
              frame.cacheable = false;
              frame.accept(
                config.serializeDate?.call(element) ??
                    element.toIso8601String(),
              );
            } else {
              if (frame.inertForJoin && !_isInertCommaScalar(element)) {
                frame.inertForJoin = false;
              }
              frame.accept(element);
            }
          } else if (ancestors.contains(element)) {
            frame.work++;
            frame.cacheable = false;
            frame.accept('');
          } else if (state.cacheDisabled) {
            enter(element, false);
          } else if (state.cachingActive) {
            final int? cachedChild = state.cleanMeta?[element];
            if (cachedChild != null) {
              final int cachedDepth = cachedChild >> 1;
              if (cachedDepth > 0 &&
                  hasDepthLimit &&
                  level + stack.length + cachedDepth > config.depth) {
                throw RangeError(
                  'Input depth exceeded depth option of ${config.depth}',
                );
              }
              final int childTotal = 1 + cachedDepth;
              if (childTotal > frame.maxSubtreeDepth) {
                frame.maxSubtreeDepth = childTotal;
              }
              if ((cachedChild & 1) == 0) {
                frame.inertForJoin = false;
              }
              frame.work += _minCacheSubtreeWork;
              frame.accept(element);
            } else {
              final bool childTrusted = _isTrustedCleanList(element);
              if (!childTrusted) {
                state.invalidate();
                frame.cacheable = false;
              }
              enter(element, childTrusted);
            }
          } else if (!seen!.add(element)) {
            state.cachingActive = true;
            final bool childTrusted = _isTrustedCleanList(element);
            if (!childTrusted) {
              state.invalidate();
              frame.cacheable = false;
            }
            enter(element, childTrusted);
          } else {
            enter(element, false);
          }
          continue;
        }

        stack.removeLast();
        ancestors.remove(frame.source);
        final bool changed = frame.copy != null;
        final dynamic done = frame.copy ?? frame.source;
        if (!changed &&
            frame.cacheable &&
            !state.cacheDisabled &&
            frame.work >= _minCacheSubtreeWork) {
          final Map<Object, int> meta =
              state.cleanMeta ??= HashMap<Object, int>.identity();
          meta[frame.source] =
              (frame.maxSubtreeDepth << 1) | (frame.inertForJoin ? 1 : 0);
        }
        if (stack.isEmpty) {
          state.lastTopLevelInert =
              !changed && frame.cacheable && frame.inertForJoin;
          return done;
        }
        final _Joining parent = stack.last;
        parent.work += frame.work;
        final int childTotal = 1 + frame.maxSubtreeDepth;
        if (childTotal > parent.maxSubtreeDepth) {
          parent.maxSubtreeDepth = childTotal;
        }
        if (!frame.inertForJoin) {
          parent.inertForJoin = false;
        }
        if (changed || !frame.cacheable) {
          parent.cacheable = false;
        }
        parent.accept(done);
      }
    } finally {
      if (ownsState) {
        state.invalidate();
      }
    }
  }

  /// The text of a prepared comma-list element: a nested list is its elements
  /// joined by `,` the way JavaScript joins a nested array, a `Map` is its Dart
  /// text, and `null` inside a list is empty.
  static String _joinedText(final dynamic value, final EncodeConfig config) {
    String scalar(final dynamic v) => v is ByteBuffer
        ? _byteBufferToString(v, config.charset)
        : Utils.toJsString(v);

    if (value is! Iterable) return scalar(value);

    final StringBuffer out = StringBuffer();
    final Set<Object> active = HashSet<Object>.identity()..add(value);
    final List<Object> sources = <Object>[value];
    final List<Iterator<dynamic>> stack = <Iterator<dynamic>>[value.iterator];
    bool first = true;
    while (stack.isNotEmpty) {
      final Iterator<dynamic> items = stack.last;
      if (!items.moveNext()) {
        stack.removeLast();
        active.remove(sources.removeLast());
        // An empty list still occupied its place in the parent.
        first = false;
        continue;
      }
      if (!first) out.write(',');
      first = false;
      final dynamic item = items.current;
      if (item is Iterable) {
        if (!active.contains(item)) {
          active.add(item);
          sources.add(item);
          stack.add(item.iterator);
          first = true;
        }
      } else if (item != null) {
        out.write(scalar(item));
      }
    }
    return out.toString();
  }

  /// Core encoder (iterative, stack-based).
  ///
  /// Returns encoded fragments as either a single `String` or a `List<String>`;
  /// the top-level caller joins fragments with the configured delimiter.
  ///
  /// Parameters (most mirror Node `qs`):
  /// - [object]: The current value to encode (map/iterable/scalar/byte buffer/date).
  /// - [undefined]: Marks a *missing* value (e.g., absent map key). When `true`, nothing is emitted.
  /// - [sideChannel]: Active-path set used for cycle detection across traversal frames.
  /// - [prefix]: Root path seed used to initialize the first [KeyPathNode].
  /// - [rootConfig]: Immutable encode options shared across traversal frames.
  static dynamic _encode(
    final dynamic object, {
    required final bool undefined,
    required final Set<Object> sideChannel,
    required final String prefix,
    required final EncodeConfig rootConfig,
  }) {
    // Guarded fast path for deep single-key map chains under compatible options.
    final String? linear = _tryEncodeLinearChain(
      object,
      undefined: undefined,
      sideChannel: sideChannel,
      prefix: prefix,
      config: rootConfig,
    );
    if (linear != null) return linear;

    // Explicit DFS stack for iterative encode traversal.
    final List<EncodeFrame> stack = [
      EncodeFrame(
        object: object,
        undefined: undefined,
        sideChannel: sideChannel,
        path: KeyPathNode.fromMaterialized(prefix),
        config: rootConfig,
      ),
    ];

    // Child-to-parent result handoff for phase-driven frame traversal.
    dynamic lastResult;
    // Last key seen by bracketSegment() MRU cache.
    String? lastBracketKey;
    // Last computed bracket segment (for example "[a]") for MRU reuse.
    String? lastBracketSegment;
    // Last key seen by dotSegment() MRU cache.
    String? lastDotKey;
    // Last computed dot segment (for example ".a") for MRU reuse.
    String? lastDotSegment;

    // Single-entry MRU cache for bracket key segments:
    // if the current key matches the previous key, reuse the last "[key]"
    // string; otherwise build a new one and update the cached pair.
    String bracketSegment(final String encodedKey) {
      if (lastBracketKey == encodedKey && lastBracketSegment != null) {
        return lastBracketSegment!;
      }
      final String segment = '[$encodedKey]';
      lastBracketKey = encodedKey;
      lastBracketSegment = segment;
      return segment;
    }

    // Single-entry MRU cache for dot key segments, mirroring bracketSegment.
    String dotSegment(final String encodedKey) {
      if (lastDotKey == encodedKey && lastDotSegment != null) {
        return lastDotSegment!;
      }
      final String segment = '.$encodedKey';
      lastDotKey = encodedKey;
      lastDotSegment = segment;
      return segment;
    }

    // Finalize a frame: clear active-path cycle tracking for this node,
    // pop it from the stack, and publish its encoded result to the parent.
    void finishFrame(final EncodeFrame frame, final dynamic result) {
      final Object? tracked = frame.trackedObject;
      if (tracked != null) {
        frame.sideChannel.remove(tracked);
        frame.trackedObject = null;
      }
      stack.removeLast();
      lastResult = result;
    }

    while (stack.isNotEmpty) {
      final EncodeFrame frame = stack.last;
      final EncodeConfig config = frame.config;

      switch (frame.phase) {
        case EncodePhase.start:
          if (config.depth != double.infinity &&
              stack.length - 1 > config.depth) {
            throw RangeError(
              'Input depth exceeded depth option of ${config.depth}',
            );
          }

          dynamic obj = frame.object;
          String? pathText;
          String materializedPath() => pathText ??= frame.path.materialize();

          final bool trackObject =
              obj is Map || (obj is Iterable && obj is! String);
          if (trackObject) {
            final Object tracked = obj as Object;
            if (frame.sideChannel.contains(tracked)) {
              throw RangeError('Cyclic object value');
            }
            frame.sideChannel.add(tracked);
            frame.trackedObject = tracked;
          }

          // After cycle detection on the original node identity, apply filter/date/comma transforms.
          if (config.filter is Function) {
            obj = config.filter.call(materializedPath(), obj);
          }
          if (obj is DateTime) {
            obj = switch (config.serializeDate) {
              null => obj.toIso8601String(),
              _ => config.serializeDate!(obj),
            };
          }

          // Present-but-null handling:
          // - If the value is *present* and null and strictNullHandling is on, emit only the key.
          // - Otherwise, treat null as an empty string.
          if (!frame.undefined && obj == null) {
            if (config.strictNullHandling) {
              final String keyOnly =
                  config.encoder != null && !config.encodeValuesOnly
                      ? config.encoder!(materializedPath())
                      : materializedPath();
              finishFrame(frame, config.formatter(keyOnly));
              continue;
            }
            obj = '';
          }

          // Fast path for primitives and byte buffers → return a single key=value fragment.
          if (Utils.isNonNullishPrimitive(obj, config.skipNulls) ||
              obj is ByteBuffer) {
            late final String fragment;
            if (config.encoder != null) {
              final String keyValue = config.encodeValuesOnly
                  ? materializedPath()
                  : config.encoder!(materializedPath());
              // A comma-joined value was encoded item by item already, so it
              // is written as it is. A string a `filter` returned in its place
              // is encoded like any other (except under `encodeValuesOnly`,
              // where Node qs writes it as given).
              final String valueText = frame.valueEncoded &&
                      obj is String &&
                      (config.encodeValuesOnly || obj == frame.object)
                  ? obj
                  : config.encoder!(obj);
              fragment =
                  '${config.formatter(keyValue)}=${config.formatter(valueText)}';
            } else {
              final String valueString = obj is ByteBuffer
                  ? _byteBufferToString(obj, config.charset)
                  : Utils.toJsString(obj);
              fragment =
                  '${config.formatter(materializedPath())}=${config.formatter(valueString)}';
            }
            finishFrame(frame, fragment);
            continue;
          }

          // Collect per-branch fragments; empty list signifies "emit nothing" for this path.
          if (frame.undefined) {
            finishFrame(frame, const <String>[]);
            continue;
          }

          // Cache list form once for non-Map, non-String iterables to avoid repeated enumeration.
          List<dynamic>? seqList;
          int? commaEffectiveLength;
          final bool isSeq = obj is Iterable && obj is! String && obj is! Map;
          if (isSeq) {
            seqList = obj is List ? obj : obj.toList(growable: false);
          }

          late final List<dynamic> objKeys;
          bool keysFromFilter = false;
          // Determine the set of keys/indices to traverse at this depth:
          // - For `.comma` lists we join values in-place.
          // - If `filter` is Iterable, it constrains the key set.
          // - Otherwise derive keys from Map/Iterable, and optionally sort them.
          if (identical(config.generateArrayPrefix, _commaGenerator) &&
              obj is Iterable) {
            final List<dynamic> commaItems =
                seqList ?? (obj is List ? obj : obj.toList(growable: false));

            final List<dynamic> filteredItems = config.commaCompactNulls
                ? [
                    for (final dynamic item in commaItems)
                      if (item != null) item,
                  ]
                : commaItems;

            commaEffectiveLength = filteredItems.length;

            if (filteredItems.isEmpty) {
              objKeys = [
                const ValueSentinel(Undefined()),
              ];
            } else if (filteredItems.length == 1 && filteredItems[0] == null) {
              // A lone null is the null value (a lone "" is not).
              objKeys = [
                const ValueSentinel(null),
              ];
            } else {
              // Each item is encoded on its own and the separator is a literal
              // comma (Node qs 6.17.2), so a comma inside an item stays `%2C`.
              // Share one per-pass clean cache across top-level elements only
              // when the outer list itself is trusted and has multiple items
              // without a custom encoder (which can run arbitrary mutations
              // between elements); invalidate deterministically in `finally`.
              final _CommaDatePrepState? prepState = filteredItems.length > 1 &&
                      !config.customEncoder &&
                      _isTrustedCleanList(filteredItems)
                  ? _CommaDatePrepState()
                  : null;
              final StringBuffer joined = StringBuffer();
              try {
                for (int i = 0; i < filteredItems.length; i++) {
                  if (i > 0) joined.write(',');
                  final dynamic item = _serializeJoined(
                    filteredItems[i],
                    config,
                    stack.length,
                    prepState: prepState,
                  );
                  if (item == null) continue;
                  if (prepState != null &&
                      prepState.cachingActive &&
                      !prepState.cacheDisabled) {
                    if (item is Iterable) {
                      if (!prepState.lastTopLevelInert) {
                        prepState.invalidate();
                      }
                    } else if (!_isInertCommaScalar(item)) {
                      prepState.invalidate();
                    }
                  }
                  if (config.encoder == null) {
                    joined.write(_joinedText(item, config));
                    continue;
                  }
                  // A custom encoder gets containers as they are, like Node's;
                  // the default one has no scalar form for them.
                  joined.write(
                    config.encoder!(
                      !config.customEncoder && (item is Iterable || item is Map)
                          ? _joinedText(item, config)
                          : item,
                    ),
                  );
                }
              } finally {
                prepState?.invalidate();
              }
              objKeys = [
                ValueSentinel(joined.toString(), encoded: true),
              ];
            }
          } else if (config.filter is Iterable) {
            objKeys = List<dynamic>.of(config.filter as Iterable);
            keysFromFilter = true;
          } else if (obj is Map) {
            if (config.sort != null) {
              objKeys = obj.keys.toList(growable: false);
              objKeys.sort(config.sort);
            } else if (obj.length == 1) {
              objKeys = [obj.keys.first];
            } else {
              objKeys = obj.keys.toList(growable: false);
            }
          } else if (seqList != null) {
            if (config.sort != null) {
              objKeys = List<int>.generate(seqList.length, (final i) => i,
                  growable: false);
              objKeys.sort(config.sort);
            } else if (seqList.length == 1) {
              objKeys = [0];
            } else {
              objKeys = List<int>.generate(seqList.length, (final i) => i,
                  growable: false);
            }
          } else {
            objKeys = const [];
          }

          // Key-path formatting:
          // - Individual segments already encode literal dots when `encodeDotInKeys` is set;
          //   structural separator dots in the accumulated path are not re-encoded.
          // - Under `.comma` with single-element lists and round-trip enabled, append [].
          final bool shouldAppendRoundTripMarker = config.commaRoundTrip &&
              seqList != null &&
              (identical(config.generateArrayPrefix, _commaGenerator) &&
                      commaEffectiveLength != null
                  ? commaEffectiveLength == 1
                  : seqList.length == 1);

          final KeyPathNode adjustedPath = shouldAppendRoundTripMarker
              ? frame.path.append('[]')
              : frame.path;

          // Emit `key[]` when an empty list is allowed, to preserve shape on round-trip.
          if (config.allowEmptyLists && seqList != null && seqList.isEmpty) {
            final String prefixPath = adjustedPath.materialize();
            final String encodedPrefix =
                config.encoder != null && !config.encodeValuesOnly
                    ? config.encoder!(prefixPath)
                    : prefixPath;
            finishFrame(frame, '${config.formatter(encodedPrefix)}[]');
            continue;
          }

          frame.object = obj;
          frame.objKeys = objKeys;
          frame.keysFromFilter = keysFromFilter;
          frame.seqList = seqList;
          frame.commaEffectiveLength = commaEffectiveLength;
          frame.adjustedPath = adjustedPath;
          frame.index = 0;
          frame.phase = EncodePhase.iterate;
          continue;

        case EncodePhase.iterate:
          if (frame.index >= frame.objKeys.length) {
            finishFrame(frame, frame.values);
            continue;
          }

          final dynamic key = frame.objKeys[frame.index++];
          // A null whitelist (`filter`) entry names no key, at any depth; a
          // null key of a Map is a real key and is written as "null".
          if (key == null && frame.keysFromFilter) continue;
          late final dynamic value;
          late final bool valueUndefined;

          if (key is ValueSentinel) {
            if (key.value is Undefined) {
              value = null;
              valueUndefined = true;
            } else {
              value = key.value;
              valueUndefined = false;
            }
          } else {
            // Resolve value for the current key/index.
            try {
              if (frame.object is Map) {
                final Map map = frame.object as Map;
                value = map[key];
                valueUndefined = !map.containsKey(key);
              } else if (frame.seqList != null) {
                final int? idx =
                    key is int ? key : int.tryParse(key.toString());
                if (idx != null && idx >= 0 && idx < frame.seqList!.length) {
                  value = frame.seqList![idx];
                  valueUndefined = false;
                } else {
                  value = null;
                  valueUndefined = true;
                }
              } else {
                // Best-effort dynamic indexer for user-defined classes that expose `operator []`.
                // If it throws (no indexer / wrong type), we fall through to the catch and mark undefined.
                value = (frame.object as dynamic)[key];
                valueUndefined = false;
              }
            } catch (_) {
              value = null;
              valueUndefined = true;
            }
          }

          if (config.skipNulls && value == null) {
            continue;
          }

          // Build the next key path segment using either bracket or dot notation.
          final String keyString = Utils.toJsString(key);
          final String encodedKey = config.allowDots &&
                  config.encodeDotInKeys &&
                  keyString.contains('.')
              ? keyString.replaceAll('.', '%2E')
              : keyString;

          final bool isCommaSentinel = key is ValueSentinel;
          final KeyPathNode adjustedPath = frame.adjustedPath!;
          // Comma lists collapse to a sentinel key and reuse `frame.adjustedPath`,
          // so `_buildSequenceChildPath` is not called with `_commaGenerator`.
          final KeyPathNode keyPath = (isCommaSentinel &&
                  identical(config.generateArrayPrefix, _commaGenerator))
              ? adjustedPath
              : (frame.seqList != null
                  ? _buildSequenceChildPath(
                      adjustedPath,
                      encodedKey,
                      config.generateArrayPrefix,
                      bracketSegment: bracketSegment,
                    )
                  : (config.allowDots
                      ? adjustedPath.append(dotSegment(encodedKey))
                      : adjustedPath.append(bracketSegment(encodedKey))));

          final Encoder? childEncoder = identical(
                    config.generateArrayPrefix,
                    _commaGenerator,
                  ) &&
                  config.encodeValuesOnly &&
                  frame.seqList != null
              ? null
              : config.encoder;
          final EncodeConfig childConfig =
              identical(childEncoder, config.encoder)
                  ? config
                  : config.withEncoder(childEncoder);

          frame.phase = EncodePhase.awaitChild;
          stack.add(
            EncodeFrame(
              object: value,
              undefined: valueUndefined,
              sideChannel: frame.sideChannel,
              path: keyPath,
              config: childConfig,
              valueEncoded: key is ValueSentinel && key.encoded,
            ),
          );
          continue;

        case EncodePhase.awaitChild:
          final dynamic encoded = lastResult;
          if (encoded is Iterable) {
            for (final dynamic e in encoded) {
              if (e != null) {
                frame.values.add(e as String);
              }
            }
          } else if (encoded != null) {
            frame.values.add(encoded as String);
          }

          frame.phase = EncodePhase.iterate;
          continue;
      }
    }

    return lastResult ?? const <String>[];
  }

  // Fast path for deep single-key map chains under strict option constraints.
  // Returns `null` when unsupported so the caller can use the generic encoder.
  static String? _tryEncodeLinearChain(
    final dynamic object, {
    required final bool undefined,
    required final Set<Object> sideChannel,
    required final String prefix,
    required final EncodeConfig config,
  }) {
    if (undefined ||
        config.depth != double.infinity ||
        config.encoder != null ||
        config.sort != null ||
        config.filter != null ||
        config.allowDots ||
        config.encodeDotInKeys ||
        !identical(config.generateArrayPrefix, _indicesGenerator) ||
        config.commaRoundTrip ||
        config.commaCompactNulls ||
        config.allowEmptyLists ||
        config.strictNullHandling ||
        config.skipNulls ||
        config.encodeValuesOnly) {
      return null;
    }

    dynamic current = object;
    final StringBuffer path = StringBuffer(prefix);
    final List<Object> tracked = [];

    void cleanupTracked() {
      for (int i = tracked.length - 1; i >= 0; i--) {
        sideChannel.remove(tracked[i]);
      }
      tracked.clear();
    }

    try {
      while (true) {
        if (current == null) {
          final String out = '${config.formatter(path.toString())}=';
          return out;
        }

        if (current is DateTime) {
          current =
              config.serializeDate?.call(current) ?? current.toIso8601String();
          continue;
        }

        if (Utils.isNonNullishPrimitive(current, false) ||
            current is ByteBuffer) {
          final String valueString = current is ByteBuffer
              ? _byteBufferToString(current, config.charset)
              : Utils.toJsString(current);
          final String out =
              '${config.formatter(path.toString())}=${config.formatter(valueString)}';
          return out;
        }

        if (current is Map) {
          final Object trackedObject = current;
          if (sideChannel.contains(trackedObject)) {
            throw RangeError('Cyclic object value');
          }
          sideChannel.add(trackedObject);
          tracked.add(trackedObject);

          if (current.length != 1) {
            return null;
          }

          final MapEntry<dynamic, dynamic> entry = current.entries.first;
          path
            ..write('[')
            ..write(Utils.toJsString(entry.key))
            ..write(']');
          current = entry.value;
          continue;
        }

        if (current is Iterable && current is! String) {
          return null;
        }

        return null;
      }
    } finally {
      cleanupTracked();
    }
  }

  /// For custom [generator] callbacks, the callback owns the full key path
  /// string and receives `adjustedPath.materialize()` as input. The fallback
  /// uses [KeyPathNode.fromMaterialized], which creates a fresh depth-1 root
  /// without sharing ancestor nodes, so incremental path caching is not reused.
  static KeyPathNode _buildSequenceChildPath(
    final KeyPathNode adjustedPath,
    final String encodedKey,
    final ListFormatGenerator generator, {
    required final String Function(String encodedKey) bracketSegment,
  }) =>
      switch (generator) {
        ListFormatGenerator gen when identical(gen, _indicesGenerator) =>
          adjustedPath.append(bracketSegment(encodedKey)),
        ListFormatGenerator gen when identical(gen, _bracketsGenerator) =>
          adjustedPath.append('[]'),
        ListFormatGenerator gen when identical(gen, _repeatGenerator) =>
          adjustedPath,
        _ => KeyPathNode.fromMaterialized(
            generator(adjustedPath.materialize(), encodedKey),
          ),
      };
}

/// Per-walk identity cache of clean trusted built-in `List` subgraphs during
/// `_$Encode._serializeJoined`. Activates lazily on the first repeated
/// container identity so unshared trees incur zero `.runtimeType` or cache-map
/// overhead. Each entry encodes `(maxSubtreeDepth << 1) | inertBit`.
final class _CommaDatePrepState {
  Set<Object>? seen;
  Map<Object, int>? cleanMeta;
  bool cachingActive = false;
  bool cacheDisabled = false;
  bool lastTopLevelInert = true;

  void invalidate() {
    cacheDisabled = true;
    cachingActive = false;
    lastTopLevelInert = false;
    seen?.clear();
    cleanMeta?.clear();
  }
}

/// One list being walked by `_$Encode._serializeJoined`.
final class _Joining {
  _Joining(this.source, {required this.cacheable})
      : items = source is List ? source : source.toList(growable: false) {
    maxSubtreeDepth = items.isEmpty ? 0 : 1;
  }

  final Iterable<dynamic> source;
  final List<dynamic> items;
  List<dynamic>? copy;
  int index = 0;
  bool cacheable;
  bool inertForJoin = true;
  int work = 1;
  late int maxSubtreeDepth;

  /// Records the prepared form of the current element.
  void accept(final dynamic prepared) {
    if (!identical(prepared, items[index])) {
      (copy ??= List<dynamic>.of(items))[index] = prepared;
    }
    index++;
  }
}
