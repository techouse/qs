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
      Utils.bytesToString(buffer, charset);

  /// Prepares one element of a comma-format list, as Node `qs` does before it
  /// calls the encoder: a `DateTime` becomes its serialized text, also inside
  /// nested lists, and an `Iterable` that is already being joined becomes `''`,
  /// which ends a cycle. A container that needs no change is returned as it is.
  /// One that does is returned as a `List` copy, also if it was a `Set`, which
  /// would merge dates that serialize to the same text.
  ///
  /// [level] is the nesting depth of [value]. Traversal uses its own stack, so
  /// deeply nested input cannot overflow the call stack, and it stops at
  /// [EncodeConfig.depth] like the rest of the encoder.
  ///
  /// A list that is reached often is walked only a few times, see
  /// [_CommaCache]. [shared] is the cache of the comma list [value] is in, or
  /// `null` if user code can run between its elements unseen.
  static dynamic _serializeJoined(
    final dynamic value,
    final EncodeConfig config,
    final int level, [
    final _CommaCache? shared,
  ]) {
    if (value is! Iterable) {
      // The caller turns this value into text next.
      if (!_CommaCache.isInert(value)) shared?.invalidate();
      return value is DateTime ? _dateText(value, config) : value;
    }

    final _CommaCache cache = (shared ?? _CommaCache())..startElement();
    bool known = cache.find(value) != null;
    // No depth check: a known element was recorded at this level or deeper.
    if (known && cache.check()) return value;

    final Set<Object> ancestors = HashSet<Object>.identity();
    final List<_Joining> stack = <_Joining>[];
    final bool hasDepthLimit = config.depth != double.infinity;
    // Lists entered plus elements read, without the part already recorded.
    int work = 0;
    // How many of the open lists are not recorded when they are finished:
    // those that were open when a date was serialized, which may have changed
    // what they contain, or when the cache began to note lists, because then
    // some lists inside them are not noted.
    int tainted = 0;

    Iterable<dynamic> source = value;
    ancestors.add(source);
    while (true) {
      if (!known) cache.enter(source);
      _Joining frame = _Joining(source, work++, known: known);
      stack.add(frame);
      List<dynamic> items = frame.items;
      if (items.isNotEmpty && hasDepthLimit) {
        frame.depth = 1;
        _checkDepth(level + stack.length, config);
      }

      int index = 0;
      while (true) {
        if (index < items.length) {
          final dynamic element = items[index];
          dynamic prepared = element;
          if (element is Iterable) {
            if (ancestors.add(element)) {
              final int? depth = cache.find(element);
              if (depth == null || !cache.check()) {
                known = frame.known || depth != null;
                frame.index = index;
                source = element;
                break;
              }
              ancestors.remove(element);
              if (hasDepthLimit) {
                _checkDepth(level + stack.length + depth, config);
                frame.includeChild(depth);
              }
            } else {
              prepared = '';
            }
          } else if (element is DateTime) {
            cache.invalidate();
            tainted = stack.length;
            prepared = _dateText(element, config);
          }
          if (frame.copy != null ||
              index >= items.length ||
              !identical(prepared, items[index])) {
            frame.keep(index, prepared);
          }
          index++;
          continue;
        }

        stack.removeLast();
        ancestors.remove(frame.source);
        work += index;
        if (stack.length < tainted) {
          tainted = stack.length;
        } else if (work - frame.start >= _CommaCache.minWork &&
            frame.copy == null &&
            (shared != null || stack.isNotEmpty)) {
          if (cache.record(frame, work - frame.start, stack)) {
            tainted = stack.length;
          }
          work = frame.start;
        }

        frame.copy?.length = index;
        final dynamic done = frame.copy ?? frame.source;
        if (stack.isEmpty) return done;
        final int depth = frame.depth;
        frame = stack.last;
        if (hasDepthLimit) frame.includeChild(depth);
        items = frame.items;
        index = frame.index;
        if (frame.copy != null ||
            index >= items.length ||
            !identical(done, items[index])) {
          frame.keep(index, done);
        }
        index++;
      }
    }
  }

  static String _dateText(final DateTime date, final EncodeConfig config) =>
      config.serializeDate?.call(date) ?? date.toIso8601String();

  static void _checkDepth(final int depth, final EncodeConfig config) {
    if (depth > config.depth) {
      throw RangeError('Input depth exceeded depth option of ${config.depth}');
    }
  }

  /// The text of a prepared comma-list element: a nested list is its elements
  /// joined by `,` the way JavaScript joins a nested array, a `Map` is its Dart
  /// text, and `null` inside a list is empty. So is a list inside itself, which
  /// user code can bring about after the element was prepared.
  static String _joinedText(
    final dynamic value,
    final EncodeConfig config,
    final _CommaCache? shared,
  ) {
    String scalar(final dynamic v) {
      if (!_CommaCache.isInert(v)) shared?.invalidate();
      return v is ByteBuffer
          ? _byteBufferToString(v, config.charset)
          : Utils.toJsString(v);
    }

    if (value is! Iterable) return scalar(value);

    final StringBuffer out = StringBuffer();
    // The lists being written, each followed by its iterator.
    final List<Object> stack = <Object>[value, value.iterator];
    // The same lists by identity, once more are open than are quickly compared.
    Set<Object>? deep;
    bool isOpen(final Object list) {
      final Set<Object>? all = deep;
      if (all != null) return all.contains(list);
      for (int i = 0; i < stack.length; i += 2) {
        if (identical(stack[i], list)) return true;
      }
      return false;
    }

    bool first = true;
    while (stack.isNotEmpty) {
      final Iterator<dynamic> items = stack.last as Iterator<dynamic>;
      if (!items.moveNext()) {
        stack.removeLast();
        final Object closed = stack.removeLast();
        deep?.remove(closed);
        // An empty list still occupied its place in the parent.
        first = false;
        continue;
      }
      if (!first) out.write(',');
      first = false;
      final dynamic item = items.current;
      if (item is Iterable) {
        if (isOpen(item)) continue;
        stack
          ..add(item)
          ..add(item.iterator);
        if (deep != null) {
          deep.add(item);
        } else if (stack.length > 2 * _maxComparedLists) {
          deep = HashSet<Object>.identity()
            ..addAll([for (int i = 0; i < stack.length; i += 2) stack[i]]);
        }
        first = true;
      } else if (item != null) {
        out.write(scalar(item));
      }
    }
    return out.toString();
  }

  /// How many open lists [_joinedText] compares before it uses a set.
  static const int _maxComparedLists = 8;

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
              //
              // A custom encoder, or a charset object with its own `==`, can
              // run code after any item, so the cache is not shared then.
              final _CommaCache? shared = !config.customEncoder &&
                      (identical(config.charset, utf8) ||
                          identical(config.charset, latin1))
                  ? _CommaCache(filteredItems)
                  : null;
              final StringBuffer joined = StringBuffer();
              for (int i = 0; i < filteredItems.length; i++) {
                if (i > 0) joined.write(',');
                final dynamic item = _serializeJoined(
                    filteredItems[i], config, stack.length, shared);
                if (item == null) continue;
                if (config.encoder == null) {
                  joined.write(_joinedText(item, config, shared));
                  continue;
                }
                // A custom encoder gets containers as they are, like Node's;
                // the default one has no scalar form for them.
                joined.write(
                  config.encoder!(
                    !config.customEncoder && (item is Iterable || item is Map)
                        ? _joinedText(item, config, shared)
                        : item,
                  ),
                );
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

/// Remembers which lists `_$Encode._serializeJoined` found clean: no change
/// needed anywhere inside. Such a list is reused instead of walked again, so
/// lists that share sublists take linear time. A cache lives as long as one
/// comma list is joined, or one of its elements is prepared. On `dart2js` a
/// list that holds NaN is never reused, because `identical(NaN, NaN)` is false
/// there and the element counts as changed.
///
/// Reuse is only right while no user code runs, because user code can change
/// a list after it was found clean. While the cache is in use, it can run:
/// - From a value that is serialized or turned into text. [invalidate] is
///   called right before that.
/// - From a list or iterable that is not built in, whenever it is read, also
///   for rendering. Lists are kept in [_noted] when they are walked, and
///   [check] makes sure that all of them are built-in lists before anything
///   is reused. If one is not, nothing is reused in the rest of the comma
///   list.
///
/// A custom encoder or charset could run code unseen between two elements, so
/// the elements do not share a cache then.
///
/// Most input shares no lists, so none are noted until one of at least
/// [minWork] is walked for the second time. What was found clean before that
/// is forgotten. The lists open at that moment are noted then, and so is the
/// comma list itself if its elements share the cache. Those that are finished
/// are only read again if they are walked again, which notes them, or if the
/// current element is rendered, after which [startElement] forgets what was
/// found clean once more.
///
/// Checking a list costs more than walking a small one, so checks are paid for
/// by work that was repeated ([_credit]): known lists are walked again until
/// that work has reached [_checkCost] per list to check.
final class _CommaCache {
  _CommaCache([this._outer]);

  /// Lists entered plus elements read below which a list is not recorded.
  static const int minWork = 32;

  /// What checking one list costs, in the same unit.
  static const int _checkCost = 16;

  static final Type _growableDynamicList = <dynamic>[].runtimeType;

  /// Exact runtime types of common built-in lists, byte lists included, on the
  /// VM, `dart2js` and Dart 3.0.0. User classes, sets, views such as
  /// `UnmodifiableListView` and lazy iterables are not in it.
  ///
  /// Types cannot be listed for every element type. One iterable of another
  /// type turns reuse off for the whole comma list (or element, with a custom
  /// encoder), which then takes as long as walking every list each time.
  ///
  /// SDK limitation: Dart has no non-overridable way to read an object's
  /// class. A user class that implements `List` and overrides `runtimeType`
  /// to return one of these exact types is indistinguishable from a built-in
  /// list (on the VM built-in lists are themselves `ListBase`s), so such a
  /// class can be reused as if it were built-in. The getter is read only once
  /// lists repeat; if it has a side effect or throws, that shows then.
  static final Set<Type> _builtInListTypes = <Type>{
    _growableDynamicList,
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
    <List<dynamic>?>[].runtimeType,
    <List<Object?>?>[].runtimeType,
    <Iterable<dynamic>?>[].runtimeType,
    <Iterable<Object?>?>[].runtimeType,
    <List<int>>[].runtimeType,
    <List<double>>[].runtimeType,
    <List<num>>[].runtimeType,
    <List<bool>>[].runtimeType,
    <List<List<dynamic>>>[].runtimeType,
    <List<List<Object?>>>[].runtimeType,
    <List<List<String>>>[].runtimeType,
    <List<List<int>>>[].runtimeType,
    <List<List<double>>>[].runtimeType,
    <Map<String, dynamic>>[].runtimeType,
    <Map<String, Object?>>[].runtimeType,
    Uint8List(0).runtimeType,
  };

  /// The comma list whose elements share this cache, if they do.
  final List<dynamic>? _outer;

  /// Clean lists with the number of non-empty lists on the longest path into
  /// them (counted only if there is a depth limit).
  Map<Object, int>? _clean;

  /// The lists to check before the next reuse. `null` while looking for a list
  /// that is recorded twice; until then [_clean] only serves to find one.
  List<Object>? _noted;

  /// The length at which duplicates are removed from [_noted].
  int _limit = 1 << 20;

  /// Whether the current element has lists in it that were not noted.
  bool _incomplete = false;
  bool _disabled = false;
  int _credit = 0;

  /// Whether turning [value] into text runs no user code.
  static bool isInert(final dynamic value) =>
      value is String || value is num || value is bool || value == null;

  static bool _isBuiltInList(final Object value) {
    if (value is! List || value is UnmodifiableListView) {
      return false;
    }
    final Type type = value.runtimeType;
    return identical(type, _growableDynamicList) ||
        _builtInListTypes.contains(type);
  }

  void startElement() {
    if (!_incomplete) return;
    _incomplete = false;
    invalidate();
  }

  /// The depth recorded for [list], or `null` if it cannot be reused.
  int? find(final Object list) => _noted == null ? null : _clean?[list];

  /// Whether known lists can be reused now. If not, they are walked again.
  bool check() {
    final List<Object> noted = _noted!;
    final int cost = noted.length * _checkCost;
    if (_credit < cost) return false;
    if (!noted.every(_isBuiltInList)) {
      _disabled = true;
      _noted = null;
      return false;
    }
    _credit -= cost;
    noted.clear();
    return true;
  }

  /// Called when [list] is about to be walked and is not inside a known list.
  ///
  /// Small lists are noted every time they are walked. Removing duplicates now
  /// and then keeps the memory for that in proportion to the number of lists.
  void enter(final Object list) {
    final List<Object>? noted = _noted;
    if (noted == null) return;
    if (noted.length < _limit) {
      noted.add(list);
      return;
    }
    final Set<Object> once = HashSet<Object>.identity()
      ..addAll(noted)
      ..add(list);
    _noted = once.toList();
    _limit = max(_limit, once.length * 4);
  }

  /// Records a list that was walked and found clean. [work] is what this took,
  /// without the lists inside it that were recorded themselves. Returns
  /// whether this is the first repeat, so that lists are noted from now on,
  /// beginning with the [open] ones.
  bool record(
    final _Joining frame,
    final int work,
    final List<_Joining> open,
  ) {
    if (_disabled) return false;
    if (!frame.known) {
      final Map<Object, int> clean = _clean ??= HashMap<Object, int>.identity();
      final int length = clean.length;
      clean[frame.source] = frame.depth;
      if (clean.length > length) return false;
      if (_noted == null) {
        final List<dynamic>? outer = _outer;
        _noted = <Object>[
          if (outer != null) outer,
          for (final _Joining list in open) list.source,
        ];
        _incomplete = true;
        invalidate();
        return true;
      }
    }
    _credit += work;
    return false;
  }

  void invalidate() {
    // The VM allocates when it clears a HashMap, also an empty one.
    final Map<Object, int>? clean = _clean;
    if (clean != null && clean.isNotEmpty) clean.clear();
  }
}

/// One list being walked by `_$Encode._serializeJoined`.
final class _Joining {
  _Joining(this.source, this.start, {required this.known})
      : items = source is List ? source : source.toList(growable: false);

  final Iterable<dynamic> source;
  final List<dynamic> items;
  List<dynamic>? copy;
  int index = 0;

  /// The walk's work before this list.
  final int start;

  /// Whether this list, or one around it, was found clean before.
  final bool known;

  /// See [_CommaCache._clean].
  int depth = 0;

  void includeChild(final int child) {
    if (child >= depth) depth = child + 1;
  }

  /// Puts the prepared form of the element at [at] into [copy]. It is called
  /// for the first element that needs a change and for every element after it.
  ///
  /// The first call copies the list as it is then, and later calls replace what
  /// was copied. So, as in Node `qs`, what `serializeDate` changes further on is
  /// read from the list, also if the list became longer or shorter. The walk
  /// cuts [copy] to the number of elements it read.
  void keep(final int at, final dynamic prepared) {
    final List<dynamic> kept = copy ??= List<dynamic>.of(items);
    if (at < kept.length) {
      kept[at] = prepared;
    } else {
      // Places the list no longer has stay `null`.
      kept
        ..length = at
        ..add(prepared);
    }
  }
}
