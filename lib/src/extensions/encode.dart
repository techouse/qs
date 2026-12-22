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

  /// Work (lists entered plus elements read) below which a clean subgraph is
  /// walked again rather than cached, or remembered to find a repeat.
  static const int _minCacheSubtreeWork = 16;

  static final Type _dynGrowableListType = <dynamic>[].runtimeType;

  /// Exact runtime types of built-in Dart `List` implementations across VM,
  /// AOT, `dart2js`, and Dart 3.0.0. Custom `List` subclasses, views such as
  /// `UnmodifiableListView`, `Set`s, and lazy `Iterable`s are excluded.
  ///
  /// This is a finite allowlist: built-in lists with any other element type
  /// are walked on every visit as before (correct, but not memoised).
  ///
  /// SDK limitation: Dart has no non-overridable way to read an object's
  /// class. A user class that implements `List` and overrides `runtimeType`
  /// to return one of these exact types is indistinguishable from a built-in
  /// list (on the VM built-in lists are themselves `ListBase`s), so such a
  /// class can be memoised as if it were built-in.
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
    <List<dynamic>?>[].runtimeType,
    <List<Object?>?>[].runtimeType,
    <Iterable<dynamic>?>[].runtimeType,
    <Iterable<Object?>?>[].runtimeType,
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
        prepState?.invalidate();
        if (config.serializeDate != null) {
          return config.serializeDate!(value);
        }
        return value.toIso8601String();
      }
      return value;
    }

    if (prepState != null) {
      return _prepareJoined(value, config, level, prepState);
    }
    final _CommaDatePrepState state = _CommaDatePrepState();
    try {
      return _prepareJoined(value, config, level, state);
    } finally {
      state.invalidate();
    }
  }

  /// The walk behind [_serializeJoined] for an `Iterable` [value]. Kept out
  /// of any `try` block so its locals stay in registers.
  ///
  /// This is the ordinary walk: it caches nothing and only looks for a list
  /// it has already finished once. When it finds one, [_prepareMemoised] takes
  /// over from the open lists.
  static dynamic _prepareJoined(
    final Iterable<dynamic> value,
    final EncodeConfig config,
    final int level,
    final _CommaDatePrepState state,
  ) {
    final Set<Object> ancestors = HashSet<Object>.identity();
    final List<_Joining> stack = <_Joining>[];
    if (state.cachingActive) {
      return _prepareMemoised(value, config, level, state, ancestors, stack);
    }

    // Without a custom encoder the state is shared by all elements of [outer].
    // Only then can the root itself repeat, and only then is the result
    // rendered by [_joinedText], which needs to know whether it is inert.
    final bool isShared = state.outer != null;
    final bool hasDepthLimit = config.depth != double.infinity;
    bool detecting = !state.cacheDisabled;
    bool inert = isShared;
    int deepest = 0;
    // Lists entered plus elements read so far, and its value when the last
    // list above the detection threshold was finished.
    int visited = 0;
    int heavyAt = -1;

    Iterable<dynamic> source = value;
    ancestors.add(source);
    while (true) {
      _Joining frame = _Joining(source, visited++);
      stack.add(frame);
      if (frame.items.isNotEmpty) {
        if (stack.length > deepest) deepest = stack.length;
        if (hasDepthLimit && level + stack.length > config.depth) {
          throw _joinDepthError(config);
        }
      }

      List<dynamic> items = frame.items;
      int index = 0;
      while (true) {
        if (index < items.length) {
          final dynamic element = items[index];
          dynamic prepared = element;
          if (element is Iterable) {
            if (ancestors.add(element)) {
              frame.index = index;
              source = element;
              break;
            }
            prepared = '';
          } else if (element is DateTime) {
            inert = false;
            if (detecting) {
              detecting = false;
              state.invalidate();
            }
            prepared = config.serializeDate?.call(element) ??
                element.toIso8601String();
          } else if (inert && !_isInertCommaScalar(element)) {
            inert = false;
          }
          if (!identical(prepared, items[index])) {
            frame.replace(index, prepared);
          }
          index++;
          continue;
        }

        stack.removeLast();
        ancestors.remove(frame.source);
        visited += index;
        if (detecting && visited - frame.start >= _minCacheSubtreeWork) {
          // Only the lowest lists above the threshold are recorded: any
          // repeated subgraph above it repeats one of them, and unshared
          // chains then cost one insertion, not one per list.
          if (heavyAt <= frame.start &&
              frame.copy == null &&
              (isShared || stack.isNotEmpty) &&
              !state.recordFinished(frame.source, stack)) {
            detecting = false;
          }
          heavyAt = visited;
        }
        final dynamic done = frame.copy ?? frame.source;
        if (stack.isEmpty) {
          state.renderDepthBound =
              inert && frame.copy == null ? deepest + 1 : null;
          return done;
        }
        frame = stack.last..accept(done);
        items = frame.items;
        index = frame.index;
        if (state.cachingActive) {
          return _prepareMemoised(
            value,
            config,
            level,
            state,
            ancestors,
            stack,
            inert: inert,
            deepest: deepest,
          );
        }
      }
    }
  }

  /// Continues [_prepareJoined] with caching: finished clean lists are stored
  /// in `state.cleanMeta` and not walked again. [open] holds the lists the
  /// ordinary walk has entered but not finished, outermost first. What they
  /// contain so far was not measured per list, so they are never cached
  /// themselves; [inert] and [deepest] sum it up.
  static dynamic _prepareMemoised(
    final Iterable<dynamic> value,
    final EncodeConfig config,
    final int level,
    final _CommaDatePrepState state,
    final Set<Object> ancestors,
    final List<_Joining> open, {
    final bool inert = true,
    final int deepest = 0,
  }) {
    final bool hasDepthLimit = config.depth != double.infinity;
    final List<_MemoJoining> stack = <_MemoJoining>[
      for (final _Joining frame in open)
        _MemoJoining.resume(frame)..inertForJoin = inert,
    ];

    void enter(final Iterable<dynamic> source) {
      final bool trusted = state.cachingActive && _isTrustedCleanList(source);
      if (!trusted) {
        if (state.cachingActive) state.invalidate();
        if (stack.isNotEmpty) stack.last.cacheable = false;
      }
      ancestors.add(source);
      final _MemoJoining frame = _MemoJoining(source, cacheable: trusted);
      stack.add(frame);
      if (frame.items.isNotEmpty) {
        frame.maxSubtreeDepth = 1;
        if (hasDepthLimit && level + stack.length > config.depth) {
          throw _joinDepthError(config);
        }
      }
    }

    if (stack.isEmpty) {
      final int? cachedRoot = state.cleanMeta?[value];
      if (cachedRoot != null) {
        // Shared `prepState` is only reused across top-level siblings at the
        // same `level`, so a cached root has already passed depth validation.
        state.renderDepthBound =
            (cachedRoot & 1) != 0 ? (cachedRoot >> 1) + 1 : null;
        return value;
      }
      enter(value);
    } else {
      stack.first.maxSubtreeDepth = deepest;
    }

    while (true) {
      final _MemoJoining frame = stack.last;
      if (frame.index < frame.items.length) {
        final dynamic element = frame.items[frame.index];
        if (element is! Iterable) {
          if (element is DateTime) {
            if (state.cachingActive) state.invalidate();
            frame
              ..cacheable = false
              ..inertForJoin = false;
            frame.accept(
              config.serializeDate?.call(element) ?? element.toIso8601String(),
            );
          } else {
            if (frame.inertForJoin && !_isInertCommaScalar(element)) {
              frame.inertForJoin = false;
            }
            frame.accept(element);
          }
        } else if (ancestors.contains(element)) {
          frame.cacheable = false;
          frame.accept('');
        } else {
          final int? cachedChild = state.cleanMeta?[element];
          if (cachedChild == null) {
            enter(element);
            continue;
          }
          final int cachedDepth = cachedChild >> 1;
          if (cachedDepth > 0 &&
              hasDepthLimit &&
              level + stack.length + cachedDepth > config.depth) {
            throw _joinDepthError(config);
          }
          frame
            ..includeChild(cachedDepth, inert: (cachedChild & 1) != 0)
            ..work += _minCacheSubtreeWork
            ..accept(element);
        }
        continue;
      }

      stack.removeLast();
      ancestors.remove(frame.source);
      // Every element read counts one unit on top of child subtree work.
      frame.work += frame.index;
      final bool clean = frame.cacheable && frame.copy == null;
      if (clean && state.cachingActive && frame.work >= _minCacheSubtreeWork) {
        (state.cleanMeta ??= HashMap<Object, int>.identity())[frame.source] =
            (frame.maxSubtreeDepth << 1) | (frame.inertForJoin ? 1 : 0);
      }
      final dynamic done = frame.copy ?? frame.source;
      if (stack.isEmpty) {
        state.renderDepthBound = frame.inertForJoin && frame.copy == null
            ? frame.maxSubtreeDepth + 1
            : null;
        return done;
      }
      final _MemoJoining parent = stack.last;
      if (!clean) parent.cacheable = false;
      parent
        ..includeChild(frame.maxSubtreeDepth, inert: frame.inertForJoin)
        ..work += frame.work
        ..accept(done);
    }
  }

  static RangeError _joinDepthError(final EncodeConfig config) =>
      RangeError('Input depth exceeded depth option of ${config.depth}');

  /// The text of a prepared comma-list element: a nested list is its elements
  /// joined by `,` the way JavaScript joins a nested array, a `Map` is its Dart
  /// text, and `null` inside a list is empty.
  ///
  /// With [lazyDepthBound] (the prepared item's depth plus one), no cycle set
  /// is kept while the walk stays within that depth, which an item unchanged
  /// since preparation never exceeds. Past it, the active path becomes the
  /// cycle set; if the path already repeats a list, the walk resumes as if
  /// that repeat had been skipped, which is what eager tracking does.
  static String _joinedText(
    final dynamic value,
    final EncodeConfig config, {
    final int? lazyDepthBound,
  }) {
    String scalar(final dynamic v) => v is ByteBuffer
        ? _byteBufferToString(v, config.charset)
        : Utils.toJsString(v);

    if (value is! Iterable) return scalar(value);

    final StringBuffer out = StringBuffer();
    Set<Object>? active = lazyDepthBound == null
        ? (HashSet<Object>.identity()..add(value))
        : null;
    _Rendering? top = _Rendering(null, value, 0);
    int depth = 1;
    bool first = true;
    while (top != null) {
      final Iterator<dynamic> items = top.items;
      if (!items.moveNext()) {
        active?.remove(top.source);
        top = top.parent;
        depth--;
        // An empty list still occupied its place in the parent.
        first = false;
        continue;
      }
      if (!first) out.write(',');
      first = false;
      final dynamic item = items.current;
      if (item is Iterable) {
        if (active == null || active.add(item)) {
          top = _Rendering(top, item, out.length);
          depth++;
          first = true;
          if (active == null && depth > lazyDepthBound!) {
            active = HashSet<Object>.identity();
            final _Rendering? repeat = _trackPath(top, active);
            if (repeat != null) {
              final String kept = out.toString().substring(0, repeat.mark);
              out
                ..clear()
                ..write(kept);
              top = repeat.parent;
              depth = active.length;
              first = false;
            }
          }
        }
      } else if (item != null) {
        out.write(scalar(item));
      }
    }
    return out.toString();
  }

  /// Adds the lists from the root down to [top] to [active] and returns the
  /// first one that repeats an ancestor, if any; it and those below it are
  /// not added.
  static _Rendering? _trackPath(
    final _Rendering top,
    final Set<Object> active,
  ) {
    final List<_Rendering> path = <_Rendering>[];
    for (_Rendering? level = top; level != null; level = level.parent) {
      path.add(level);
    }
    for (final _Rendering level in path.reversed) {
      if (!active.add(level.source)) return level;
    }
    return null;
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
              // without a custom encoder (which can run arbitrary mutations
              // between elements). The outer list's trust is checked only if
              // caching activates; invalidate deterministically in `finally`.
              final _CommaDatePrepState? prepState = !config.customEncoder
                  ? _CommaDatePrepState(filteredItems)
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
                  // Rendering a non-inert item runs its `toString`, which can
                  // change lists that are already cached.
                  if (prepState != null &&
                      prepState.cachingActive &&
                      (item is Iterable
                          ? prepState.renderDepthBound == null
                          : !_isInertCommaScalar(item))) {
                    prepState.invalidate();
                  }
                  final int? lazyDepthBound = prepState?.renderDepthBound;
                  if (config.encoder == null) {
                    joined.write(
                      _joinedText(
                        item,
                        config,
                        lazyDepthBound: lazyDepthBound,
                      ),
                    );
                    continue;
                  }
                  // A custom encoder gets containers as they are, like Node's;
                  // the default one has no scalar form for them.
                  joined.write(
                    config.encoder!(
                      !config.customEncoder && (item is Iterable || item is Map)
                          ? _joinedText(
                              item,
                              config,
                              lazyDepthBound: lazyDepthBound,
                            )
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
  _CommaDatePrepState([this.outer]);

  /// The comma list whose elements share this state, if any. Its element
  /// access runs between preparation walks, so it must be trusted too.
  final List<dynamic>? outer;
  Set<Object>? seen;
  Map<Object, int>? cleanMeta;
  bool cachingActive = false;
  bool cacheDisabled = false;

  /// How deep rendering the last prepared list can go while that list stays
  /// as prepared (its depth plus one). `null` if user code may have run since
  /// its preparation, or runs while it is rendered: preparation removed every
  /// cycle, but such code can add one.
  int? renderDepthBound;

  /// Remembers a finished, unchanged list and starts caching if it was
  /// finished before. Returns `false` when caching is ruled out for this pass.
  /// Kept out of line so the walk loop stays small.
  @pragma('vm:never-inline')
  @pragma('dart2js:never-inline')
  bool recordFinished(final Object source, final List<_Joining> openFrames) {
    if (!(seen ??= HashSet<Object>.identity()).add(source)) {
      // Frames still open were entered before caching, without a trust
      // check. Their element access may run user code later in this walk,
      // so caching starts only if every one is trusted.
      activate(openFrames);
    }
    return !cacheDisabled;
  }

  /// Starts caching after the first repeated subgraph, but only when no
  /// open frame (nor [outer]) can run user code on element access;
  /// otherwise caching stays off for the rest of this walk.
  void activate(final List<_Joining> openFrames) {
    final List<dynamic>? outer = this.outer;
    if (outer != null && !_$Encode._isTrustedCleanList(outer)) {
      invalidate();
      return;
    }
    for (int i = 0; i < openFrames.length; i++) {
      if (!_$Encode._isTrustedCleanList(openFrames[i].source)) {
        invalidate();
        return;
      }
    }
    cachingActive = true;
  }

  void invalidate() {
    cacheDisabled = true;
    cachingActive = false;
    seen?.clear();
    cleanMeta?.clear();
  }
}

/// One list being walked by `_$Encode._prepareJoined`.
base class _Joining {
  _Joining(this.source, this.start)
      : items = source is List ? source : source.toList(growable: false);

  _Joining.resume(final _Joining other)
      : source = other.source,
        items = other.items,
        copy = other.copy,
        index = other.index,
        start = other.start;

  final Iterable<dynamic> source;
  final List<dynamic> items;
  List<dynamic>? copy;
  int index = 0;

  /// The walk's work count when this list was entered.
  final int start;

  /// Records the prepared form of the current element.
  void accept(final dynamic prepared) {
    if (!identical(prepared, items[index])) replace(index, prepared);
    index++;
  }

  void replace(final int at, final dynamic prepared) =>
      (copy ??= List<dynamic>.of(items))[at] = prepared;
}

/// One list being walked by `_$Encode._prepareMemoised`, with what its cache
/// entry needs.
final class _MemoJoining extends _Joining {
  _MemoJoining(final Iterable<dynamic> source, {required this.cacheable})
      : super(source, 0);

  _MemoJoining.resume(super.other)
      : cacheable = false,
        super.resume();

  bool cacheable;
  bool inertForJoin = true;
  int work = 1;

  /// Set to 1 on entry when [items] is non-empty.
  int maxSubtreeDepth = 0;

  void includeChild(final int depth, {required final bool inert}) {
    if (depth >= maxSubtreeDepth) maxSubtreeDepth = depth + 1;
    if (!inert) inertForJoin = false;
  }
}

/// One list being rendered by `_$Encode._joinedText`, linked to the list that
/// contains it.
final class _Rendering {
  _Rendering(this.parent, this.source, this.mark) : items = source.iterator;

  final _Rendering? parent;
  final Iterable<dynamic> source;
  final Iterator<dynamic> items;

  /// Output length when this list was entered.
  final int mark;
}
