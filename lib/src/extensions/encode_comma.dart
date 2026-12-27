// Comma-list joining: element preparation, cycle ends, and clean-list reuse.
//
// Responsibilities:
// - Prepares each element of a comma list, serializing dates and ending cycles
//   (`_serializeJoined`), and turns it into text (`_joinedText`).
// - Remembers lists that need no change, so that shared lists are not walked
//   again and again (`_CommaCache`, `_Joining`).
//
// Dependencies: `_$Encode._byteBufferToString` (`encode.dart`).

part of '../qs.dart';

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
dynamic _serializeJoined(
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

String _dateText(final DateTime date, final EncodeConfig config) =>
    config.serializeDate?.call(date) ?? date.toIso8601String();

void _checkDepth(final int depth, final EncodeConfig config) {
  if (depth > config.depth) {
    throw RangeError('Input depth exceeded depth option of ${config.depth}');
  }
}

/// The text of a prepared comma-list element: a nested list is its elements
/// joined by `,` the way JavaScript joins a nested array, a `Map` is its Dart
/// text, and `null` inside a list is empty. So is a list inside itself, which
/// user code can bring about after the element was prepared.
String _joinedText(
  final dynamic value,
  final EncodeConfig config,
  final _CommaCache? shared,
) {
  String scalar(final dynamic v) {
    if (!_CommaCache.isInert(v)) shared?.invalidate();
    return v is ByteBuffer
        ? _$Encode._byteBufferToString(v, config.charset)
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
const int _maxComparedLists = 8;

/// Remembers which lists `_serializeJoined` found clean: no change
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

/// One list being walked by `_serializeJoined`.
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
