## 3.0.0

Aligns `qs_dart` decode and encode behavior with Node `qs` `6.17.2` across Dart VM and `dart2js`, plus supplementary post-`6.17.2` non-mutation hardening and one later Node `qs` change (input order is kept when plain and `[]` values share a key). This is a major release because `ListFormat.comma` wire output and custom `encoder` callback arguments, numeric-entity replacement (Decision A), `a.[b]` dot-before-bracket parsing, `allowDots` splitting before other characters, ISO-8859-1 `Format.rfc1738` parenthesis escaping, and falsy/overflow/root-ordering decode shapes change observably to match Node `qs` `6.17.2`.

* [BREAKING] encode: with `ListFormat.comma` each item is encoded on its own and the separator is a literal `,`, so `{'a': ['b', 'c']}` is `a=b,c` instead of `a=b%2Cc`, and a comma inside an item stays `%2C` (`{'a': ['c,d', 'e']}` is `a=c%2Cd,e`). This is an intentional wire change that follows Node `qs` `6.17.2` (maintainer Decision B), for every format and charset, with `encodeValuesOnly` and `encode: false` unchanged in spirit. A custom `encoder` now receives each item individually with its runtime type before the key. See the Migration Guide below
* [BREAKING] decode: with `interpretNumericEntities` (which applies only when the effective charset is ISO-8859-1), a decimal numeric entity above `U+10FFFF` (`&#1114112;`, or any run of digits that large) now decodes to `U+FFFD` instead of staying literal, and a lone surrogate-half entity (`&#55357;` alone) decodes to `U+FFFD` instead of a lone UTF-16 unit; a high half immediately followed by a low half still combines into one code point (Node `qs` `6.17.2`, maintainer Decision A). Digit parsing stays bounded, so very long digit runs are cheap
* [BREAKING] decode: with `allowDots: true`, a dot immediately before `[` stays literal in the parent key (`a.[b]=x` → `{'a.': {'b': 'x'}}`, matching Node `qs` `6.17.2`; previously skipped the dot and produced `{'a': {'b': 'x'}}`)
* [BREAKING] decode: with `allowDots: true`, a dot outside brackets now splits before any character except `.` and `[`, not only before an ASCII letter or digit, `_` or `-` (Node `qs` `6.17.2`): `a.@foo=1` used to stay flat as `{'a.@foo': '1'}` and is now `{'a': {'@foo': '1'}}`, and `a.b.é=1` used to lose `é` (`{'a': {'b': '1'}}`) and is now `{'a': {'b': {'é': '1'}}}`
* [BREAKING] encode: with `charset: latin1`, a character beyond Latin-1 is one numeric entity per code point (`😀` is `%26%23128512%3B`, not two surrogate entities), a lone surrogate is `U+FFFD` (`%26%2365533%3B`), and `(` / `)` are now percent-encoded (`%28`/`%29`) under every format including `Format.rfc1738` (matching Node `qs` `6.17.2`; UTF-8 `Format.rfc1738` still leaves `(` / `)` unencoded)
* [BREAKING] decode: align the merge of repeated and mixed keys with Node `qs` `6.17.2`: a plain value that comes before an index past `listLimit` stays at `0` and the index keeps its number (`a=y&a[21]=x` is `{'a': {'0': 'y', '21': 'x'}}`); an array that overflowed `listLimit` merges like an array, so later `[]` values append to it, a collided comma group is flattened, and a source index shifts only when the source holds `0`; `listLimit` counts the elements that exist rather than the sparse span; with `strictMerge` a conflict that starts with a primitive appends the later ones too; a falsy value (`''`, `0`, `false`, `null`) that shares a key with an object is kept instead of dropped (`m[a]=1&m=` is `{'m': [{'a': '1'}, '']}`); a structured (`Map`) comma value past `listLimit` becomes an index map; and a `Date`/opaque value that shares a key with a bracket key is kept as a value
* [FIX] decode: split a `key=value` pair on the first `=` when percent-encoded brackets come after it, so `q=%5B1%5D=2` is `{'q': '[1]=2'}`; the key still ends at the first `]=` when a bracket (literal or percent-encoded) opens before the first `=` (`a[>=]=23`) or the pair contains a literal `]=` (`a=b[c]=d` is `{'a=b': {'c': 'd'}}`) (Node `qs` `6.17.2`)
* [FIX] decode: a `[]` key with no `=` (`b[]=1&b[]`) always combines with earlier values, whatever `duplicates` says
* [FIX] decode: `duplicates` treats keys that differ only in the hex case of an escape decoded by `decodeDotInKeys` (`%2e` and `%2E`) as the same key
* [FIX] decode: `charsetSentinel` recognizes the `utf8=` sentinel in lowercase hex too
* [FIX] decode: a key or value with a literal non-ASCII character is percent-decoded too, as in Node `qs`, instead of being returned as written (`a=é%20x` is `{'a': 'é x'}`, not `{'a': 'é%20x'}`)
* [FIX] decode: a percent-encoded U+FEFF at the start of a key or value is kept, as in Node `qs`, instead of being dropped as a byte order mark (`a=%EF%BB%BFx` is `{'a': '\uFEFFx'}`, not `{'a': 'x'}`)
* [FIX] decode: keep input order when plain and `[]` values share a key under `Duplicates.combine` and `parseLists: true` (upstream Node `qs` `0ca5fa89`, supplementing `6.17.2`): for example `a[]=x&a=y&a[]=z` and `a=x&a[]=y&a=z` now decode to `{'a': ['x', 'y', 'z']}` (and past `listLimit: 1`, `{'a': {'0': 'x', '1': 'y', '2': 'z'}}`), without mutating caller-owned lists or overflow maps returned by a custom decoder
* [FIX] decode: preserve all values and match Node `qs` merge ordering when top-level `[]` or `[index]` keys collide with plain numeric keys (for example `[]=a&[]=b&1=c` now decodes to `{'0': 'a', '1': ['c', 'b']}` instead of dropping `'b'`, and `[]=x&0=y` / `[0]=x&0=y` decode to `{'0': ['y', 'x']}`)
* [FIX] encode: with `ListFormat.comma`, a list of only `''` is a value, not `null` (`{'a': ['']}` is `a=` even with `strictNullHandling`, and `a%5B%5D=` with `commaRoundTrip`)
* [FIX] encode: with `ListFormat.comma`, a nested list is joined into its parent item (`[[1, 2], 3]` is `a=1%2C2,3`, no longer Dart's `[1, 2]` text), and a `DateTime` inside it is written with `serializeDate`
* [FIX] encode: with `ListFormat.comma`, a record, `Symbol` or `Future` in a list is an empty item (`{'a': ['x', #b]}` is `a=x,`), as `encodeValuesOnly` already wrote it, instead of its `toString()` text; `encode: false` still writes that text
* [FIX] encode: a `null` `filter` whitelist entry is skipped below the top level too
* [FIX] encode: a root map that is not a `Map<String, dynamic>` (for example `Map<String?, String>` or `Map<int, String>`), also one returned by a `filter` function, is encoded like a nested map instead of writing nothing or throwing a `TypeError`
* [FIX] encode: `charsetSentinel` and `addQueryPrefix` write nothing when no pair is written, so the result is `''` rather than `'utf8=%E2%9C%93&'` or `'?'`
* [FIX] encode: a `ByteBuffer` that starts with the bytes EF BB BF keeps them under UTF-8, as a Node `Buffer` does, instead of losing them as a byte order mark (the bytes EF BB BF 78 under `a` are `a=%EF%BB%BFx`, not `a=x`)
* [FIX] decode: when two values past `listLimit` merge as arrays, the highest index now grows one element at a time, so a later collision no longer jumps over free slots and reorders values (`a[1]=x&a[]=r&a[]=s&a[]=t` with `listLimit: 2` is `{0: r, 1: x, 2: s, 3: t}`)
* [FIX] encode: with `ListFormat.comma`, a string a `filter` returns in place of the joined value is percent-encoded again, so it can no longer add parameters (`d&e=f` is written as `d%26e%3Df`). Under `encodeValuesOnly` it is written as given, as before and as in Node
* [FIX] encode: with `ListFormat.comma`, a custom `encoder` is given a nested list or map as it is, not its joined text (a list that holds a date or contains itself is given as a copy, with the dates serialized and `''` where it would repeat); lists nested in a comma value are walked without recursion, so very deep input no longer ends in a `StackOverflowError`, and count toward `depth` (a `RangeError` past it); and a list that contains itself is written as in Node (`a=x,x%2C` for `['x', self]`)
* [FIX] decode: a value returned by a custom `decoder` is never mutated during merging or compaction (including supplementary post-`6.17.2` copy-on-write compaction of borrowed mutable, unmodifiable, `const`, and fixed-length `Map`/`List` graphs with aliases, cycles, and parser-managed overflow/conflict metadata intact; clean borrowed containers keep identity, and standalone unmerged caller `Set`s stay outside plain `Map`/`List` compaction); unpromoted object-input comma `List<String>` values stay outside owned `List<dynamic>` sets; an overflow map saved from an earlier result is copied before values are appended to it; strict `throwOnLimitExceeded` also applies when spreading a right-hand overflow map; `Undefined` holes and internal sparse buffers never escape inside a merged `Set`; and `allowDots` splits segments starting with an encoded dot (`a.%252ex=1`)
* [PERF] decode: eliminates quadratic blow-ups on standard decode workloads including long runs of repeated keys (`a=1&a=2&…`), `a[]=` pushes, sequential, reversed or sparse indices (`a[0]=…&a[1]=…`), nested indices, repeated writes to sparse nested lists (including structured `Map` inputs and merged `Set`s), and mixed scalar/object keys. Wide-gap lists stay sparse while decoding (preserving alias and cycle identity for input lists) and materialize to plain growable lists without `Undefined` holes (16,000 repeated keys: 209 ms → 3 ms; 16,000 sequential indices: 1.5 s → 35 ms)
* [CHORE] pin the Node `qs` comparison suite to `6.17.2`
* [DOCS] document `qs` `6.17.2` parity, the comma wire format, numeric-entity replacement, `a.[b]` and Latin-1 `Format.rfc1738` parentheses alignment, copy-on-write custom-decoder ownership, and the remaining intentional divergences (prototype keys, `[object Object]`, `skipNulls` with `['']`, `decodeDotInKeys`)

### Migration Guide (`2.x` → `3.0.0`)

- **Comma lists:** `ListFormat.comma` output changes from `a=b%2Cc` to `a=b,c`. Anything that compares the encoded string, signs it, or feeds it to a server that expects `%2C` needs the new spelling. There is no switch for the old output. A parser that percent-decodes the whole value before splitting reads both the same, but `QS.decode(..., DecodeOptions(comma: true))`, like Node `qs`, does not: it splits on literal commas first, so `a=b%2Cc` is the string `'b,c'` and `a=b,c` is the list `['b', 'c']`. Stored output from an earlier version therefore cannot be read back as a list without knowing that it was one.
- **Custom `encoder` with `ListFormat.comma`:** when `encodeValuesOnly: false` (the default), a custom `encoder` previously received the key and the single pre-joined comma string (for example `String: 'a'`, then `String: '1,b'`). It now receives each list item individually with its own runtime type (for example `int: 1`, `String: 'b'`), and then the key (`String: 'a'`), matching Node `qs` `6.17.2`.
- **Nested comma lists:** a nested list used to render as Dart's `List.toString()` (`[1, 2]`); it now renders as its joined elements, like Node. Its nesting counts toward `depth`, and a custom `encoder` receives the nested `List` or `Map` itself.
- **ISO-8859-1 + `Format.rfc1738` parentheses:** `QS.encode({'a': '(x) y'}, EncodeOptions(charset: latin1, format: Format.rfc1738))` now writes `a=%28x%29+y` instead of `a=(x)+y`, matching Node `qs`. UTF-8 `Format.rfc1738` still leaves `(` and `)` unencoded.
- **Dot before bracket (`a.[b]` with `allowDots: true`):** `QS.decode('a.[b]=x', DecodeOptions(allowDots: true))` now preserves the literal dot on the parent key (`{'a.': {'b': 'x'}}`) instead of dropping it (`{'a': {'b': 'x'}}`), matching Node `qs`.
- **Other characters after a dot (`allowDots: true`):** keys such as `user.@id`, `a. b`, `a.é` or `a.*` used to stay flat and are now nested (`user.@id=1` → `{'user': {'@id': '1'}}`), and a dot with such text after a segment or a bracket (`a[b].@c`), which used to be dropped, is now kept. Check code that reads the flat key. A dot that belongs to a key can be sent as `%252E` and read with `decodeDotInKeys: true` (`user%252E%40id=1` → `{'user.@id': '1'}`).
- **Plain and `[]` values of one key:** they are now kept in input order, so `a=1&a[]=2&a=3` decodes to `{'a': ['1', '2', '3']}` (previously `['1', '3', '2']`, which Node `qs` `6.17.2` still returns). This follows a later Node `qs` change (`0ca5fa89`).
- **Numeric entities (`interpretNumericEntities` with an effective ISO-8859-1 charset, set as `charset: latin1` or detected through `charsetSentinel`):** if you relied on `&#1114112;` staying literal, or on a lone `&#55357;` producing an unpaired surrogate, handle those values before decoding. Both now give `U+FFFD`.
- **Merging, falsy collisions, and root numeric ordering:** falsy values (`''`, `0`, `false`, `null`) now participate in merges (`m[a]=1&m=` → `{'m': [{'a': '1'}, '']}`), overflowed arrays keep indices instead of shifting (`a=y&a[21]=x` → `{'a': {'0': 'y', '21': 'x'}}`), and colliding top-level `[]`/`[index]` and numeric keys follow Node `qs` ordering (`[]=x&0=y` → `{'0': ['y', 'x']}`).
- **Custom decoder container ownership:** `QS.decode` never mutates caller-owned `Map`/`List` containers returned by custom decoders during compaction or merging (copying dirty, sparse, cyclic, read-only, or merged containers on write). Clean borrowed containers that require neither compaction nor merging retain caller identity; callers requiring independently mutable results even on clean flat decodes should return fresh containers.

## 2.0.2

* [FIX] decode: throw `RangeError` when merging or copying repeated references to one container visits too many entries (more than 100,000 and more than ten times the size of the input), whatever `throwOnLimitExceeded` says, so large inputs of this kind now throw; this concerns a `Map` input and values returned by a custom `decoder`

## 2.0.1

* [FIX] write `double` values like JavaScript `String(x)`, as Node `qs` does and as web builds already did: whole numbers without `.0` (`2.0` as `2`, `1e20` as `100000000000000000000`) and `-0.0` as `0`; this applies to values, comma lists and keys

### Upgrade Notes (`2.0.0` → `2.0.1`)

- **Double output on the Dart VM:** whole-number doubles lose their `.0` (`2.0` encodes as `2`), so VM and web output now match. Encode a `String` yourself if you need the `.0`.

## 2.0.0

* [BREAKING] add `Format.whatwg` enum value for WHATWG `application/x-www-form-urlencoded` (`URLSearchParams`) encoding; Dart 3 exhaustive `switch` expressions and statements over `Format` without a wildcard/default arm must handle `Format.whatwg`
* [BREAKING] preserve explicit `null` targets at index `'0'` when merging into maps and overflow maps (matching Node `qs` `6.17.1`, e.g., `QS.decode('a&a[b]=x', const DecodeOptions(strictNullHandling: true))` now produces `{'a': [null, {'b': 'x'}]}` instead of `{'a': [{'b': 'x'}]}`, and throws `RangeError` when `listLimit: 1` and `throwOnLimitExceeded: true`); internal `Undefined` remains a neutral non-shifting target
* [FEAT] add `Format.whatwg` across Dart VM and `dart2js` (spaces as `+`, `A-Za-z0-9-._*` unencoded, and `~`, `(`, `)` percent-encoded)
* [FIX] align decode behavior with Node `qs` `6.17.1`, including `strictMerge` conflict tracking across repeated object/scalar collisions, 2-element colliding-pair `listLimit` enforcement, sparse `Undefined` hole preservation in scalar-first list merges, falsy primitive merge-source skipping, `depth: 0` single-wrapping-bracket stripping, `allowDots` depth-0 normalization and stray `]` clamping, case-insensitive `%2e`/`%2E` handling, and astral/bounded HTML numeric entity decoding (Decision D4)
* [FIX] align encode behavior with Node `qs` `6.17.1`: replace lone UTF-16 surrogates with `%EF%BF%BD`, encode Latin-1 `+` as `%2B`, preserve separator dots when `encodeDotInKeys: true`, and format `allowEmptyLists: true` keys accurately across formats
* [FIX] cap canonical numeric bracket, overflow, and conflict indices at `9007199254740991` (`2^53 - 1`) using exact `BigInt` arithmetic across Dart VM and `dart2js`, with lazy generated-index & VM identity-reference provenance, occupied-key skipping, and neutral `Undefined`-target preservation (Decision D9)
* [FIX] harden structured `Map` input decoding with copy-on-entry isolation, active-pair cyclic merge termination (Decision D6, derived from upstream `6b64e77`), identity and custom-equality map widening with incremental live numeric-key indexing, and aligned numeric-root `[]` list-length checks measuring `List` lengths and UTF-16 `String` lengths independent of `parseLists` without false positives on bracketed keys like `a[0][]` (Decision D10)
* [CHORE] pin Node `qs` comparison suite to `6.17.1`, expand VM/Chrome/`dart2js` parity and D9/D10 regression suites, and switch benchmark scripts in `tool/` to `stdout.writeln` (`dart analyze lib test tool --fatal-infos` clean)
* [DOCS] document `qs` `6.17.1` parity, `Format.whatwg`, canonical D9 index rules, D10 numeric-root list-length checks, and intentional divergences

### Migration Guide (`1.x` → `2.0.0`)

- **Exhaustive `switch` over `Format`:** Add a `Format.whatwg` arm (or a `_` / `default` fallback) to exhaustive Dart 3 `switch` expressions/statements over `Format`.
- **`strictNullHandling: true` bare-key merges into maps or overflow maps:** Previously, `QS.decode('a&a[b]=x', const DecodeOptions(strictNullHandling: true))` dropped the explicit `null` from `a` and returned `{'a': [{'b': 'x'}]}`. In `2.0.0`, `null` is retained at index `0` (`{'a': [null, {'b': 'x'}]}`, or `{'a': {'0': null, '1': {'b': 'x'}}}` when `listLimit: 1`, or `RangeError` when `listLimit: 1` and `throwOnLimitExceeded: true`), matching Node `qs` `6.17.1`.
- **Structured `Map` input numeric-root `[]` list-length checks:** Structured inputs such as `{'a[0][]': [['a', 'b']]}` no longer falsely trigger strict `listLimit` checks, while canonical numeric-root keys (`{'0[]': [['a', 'b']]}`, `{'0[]': ['ab']}`, `{'0[]': ['😀']}`) now enforce `List` and UTF-16 `String` lengths independent of `parseLists`, matching Node `qs` `6.17.1`.

## 1.9.0

* [FEAT] add an opt-in `EncodeOptions.depth` limit for Node `qs` 6.16.0 stringify parity
* [FIX] encode dotted top-level keys with primitive values when `encodeDotInKeys` is enabled
* [FIX] serialize filtered `DateTime` values, including dates in comma-format lists
* [FIX] enforce strict list limits on comma groups under `[]=` before splitting

## 1.8.3

* [CHORE] upgrade GitHub Actions `setup-node` from v6 to v7
* [CHORE] widen `Equatable` dependency compatibility to include v3 while retaining v2 support

## 1.8.2

* [CHORE] update `Equatable` from 2.0.7 to 2.1.0
* [CHORE] replace `EquatableMixin` with `Equatable` across option and internal model classes

## 1.8.1

* [FIX] match Node `qs` 6.15.3 cumulative list-limit enforcement across duplicate-key combinations and mixed list merges
* [FIX] reject oversized flat comma values before allocating their split lists when `throwOnLimitExceeded` is enabled
* [CHORE] add Node `qs` 6.15.3 regression coverage for unbalanced bracket keys, chunk-boundary surrogate pairs, and cyclic compaction

## 1.8.0

* [BREAKING] stop exporting the internal `Undefined` sentinel from the public API

## 1.7.6

* [CHORE] improve decode internals readability with clearer helper extraction, comments, formatting, and local type annotations
* [CHORE] improve `QS` entry-point internals readability with clearer naming, comments, and local type annotations
* [CHORE] extract shared `ByteBuffer` decoding logic in the encoder internals and tighten nearby comments
* [CHORE] improve utility internals readability with clearer local naming, comments, and index-map construction

## 1.7.5

* [FEAT] add `DecodeOptions.strictMerge` for Node `qs` `strictMerge` parity, defaulting to object/scalar array wrapping while supporting legacy scalar-key merge mode
* [FIX] match Node `qs` 6.14.2 list-limit semantics for indexed notation, comma-list overflow, and mixed overflow maps
* [FIX] match Node `qs` 6.15.0 duplicate handling so bracket notation combines regardless of the selected duplicate strategy
* [FIX] preserve unlimited parsing with `parameterLimit: double.infinity` and `throwOnLimitExceeded: true`
* [FIX] match Node `qs` 6.15.2 bracket parsing behavior for nested/literal bracket groups, encoded bracket text, and `allowDots` with `depth: 0`
* [FIX] match Node `qs` 6.15.2 stringify edge cases for charset sentinel delimiters, strict-null RFC1738 formatting, comma-list null slots, and null filter entries

## 1.7.4

* [FIX] restore Dart 3.0.0 test compatibility by materializing `ByteBuffer` fixtures via `_byteBufferFrom` instead of relying on `List<int>.buffer`
* [CHORE] widen the `lints` dev dependency range to support versions from 3.0.0 up to 7.0.0

## 1.7.3

* [PERF] speed up decode for flat and mixed query workloads via structured-key pre-scan, flat-query early return, and parse/merge bypass when safe
* [PERF] optimize decode tokenization/list hot paths with capped splitting for String/RegExp/Pattern delimiters, capped comma splitting, and lower-overhead substring/index usage
* [FIX] tighten strict list-limit behavior and list-growth detection (including root `[]` map input, scalar→list transitions, and ignoring `[]=` substrings inside values)
* [CHORE] add targeted decode regression coverage for new fast paths and delimiter/list-limit edge cases
* [CHORE] add `tool/decode_perf_snapshot.dart` for repeatable decode perf snapshots and remove obsolete JS-style `slice` list/string extensions

## 1.7.2

* [PERF] optimize deep `encode=false` workloads with a guarded single-key linear map fast path, segment-string reuse, and lower-allocation top-level fragment assembly
* [PERF] refactor iterative encoder traversal to phase-driven frames, removing per-child callback allocation and preserving existing cycle/null/comma semantics
* [PERF] make `KeyPathNode.materialize()` linear-time by replacing per-step `toString()` materialization with one final string build
* [CHORE] add `tool/perf_snapshot.dart` for repeatable deep encode snapshots (`2000/5000/12000`, median-of-7 with warmup)
* [CHORE] expand encode/key-path regression coverage for deep chains and fast-path fallback scenarios

## 1.7.1

* [FIX] restore robust cyclic detection when `filter` callbacks wrap values in fresh containers by tracking object identity before filter/date transformations
* [FIX] improve deep path handling in encoder key materialization/dot-encoding via iterative `KeyPathNode` caching (avoids recursive overflow risk and reuses ancestor caches)
* [CHORE] refactor encoder internals to share immutable frame config through new `EncodeConfig` and reduce per-frame option duplication
* [CHORE] replace `weak_map` usage in encode cycle tracking with identity-based `Set<Object>` side-channel and remove `weak_map` dependency
* [CHORE] expand encoder regression coverage with new tests for filter-wrapped cycles, `KeyPathNode` caching/encoding edge cases, and `EncodeConfig.copyWith` sentinel behavior
* [CHORE] refine decode internals with clearer duplicate-handling branching and a small dot-decoding fast-path guard (`cleanRoot.contains('%2')`)

## 1.7.0

* [FEAT] add `DecodeOptions.throwOnLimitExceeded` for strict limit enforcement on parameter, list, and depth overflows
* [FIX] tolerate malformed UTF-8 when encoding `ByteBuffer` values to match Node `Buffer.toString('utf8')`
* [FIX] encode `ByteBuffer` values via charset even when `encode=false` (avoid `Instance of 'ByteBuffer'` output)
* [FIX] ensure invalid charset in `Utils.encode` consistently throws `ArgumentError`
* [FIX] improve merge semantics for lists/maps (hole replacement, undefined normalization under `parseLists=false`, and non-mutating list/set merges)
* [FIX] add runtime validation and DecodeOptions constructor asserts for invalid charsets and inconsistent dot options
* [CHORE] refactor encode/merge internals to stack-based frames (`EncodeFrame`, `MergeFrame`, `MergePhase`) for deep-nesting safety
* [CHORE] expand coverage for encode/decode/merge edge cases and add a shared `FakeEncoding` test helper

## 1.6.1

* [FIX] prevent `DecodeOptions.listLimit` bypass in bracket notation to mitigate potential DoS via memory exhaustion

## 1.6.0

* [FEAT] add `EncodeOptions.commaCompactNulls`, allowing omission of `null` entries in lists when using the `ListFormat.comma`. This results in cleaner output (e.g., `[true, false, null, true]` becomes `"true,false,true"`).

## 1.5.6

* [CHORE] add highlights section outlining key features to README

## 1.5.5

* [CHORE] add screenshots section with package logo to pubspec.yaml

## 1.5.4

* [CHORE] add issue tracker and funding links to pubspec.yaml

## 1.5.3

* [FIX] fix handling of degenerate dot cases in key splitting logic
* [FIX] fix bracketed key detection in dot decoding logic
* [FIX] fix normalization of synthetic bracket segments for unterminated groups in key decoding
* [FIX] fix list limit error messaging and improve bracket counting logic in key decoding
* [FIX] fix list parsing logic by removing unnecessary bracketed check for index assignment
* [CHORE] add comprehensive tests for encoded dot behavior in key decoding
* [CHORE] add tests for key splitting behavior with depth remainder and strictDepth options
* [CHORE] add tests for leading and encoded dot handling in key decoding

## 1.5.2

- [FIX] enforce `decodeDotInKeys` and `allowDots` option consistency; clarify dot decoding in documentation
- [FIX] fix dot notation encoding in key splitter; handle top-level dots and bracket depth correctly
- [FIX] fix list limit check to account for current list length when splitting comma-separated values
- [FIX] fix parameter splitting to correctly enforce limit and wrap excess bracket groups as single segment
- [FIX] fix list limit enforcement and unify key/value decoding in parser
- [FIX] preserve leading dot in key decoding except for degenerate ".[" case
- [CHORE] add tests for `allowDots` and `decodeDotInKeys` consistency in `DecodeOptions`
- [CHORE] add comprehensive tests for encoded dot behavior in keys to ensure C# port (QsNet) parity and option consistency
- [CHORE]️ refactor `DecodeOptions` to support legacy decoders and unify decode logic; add `decodeKey`/`decodeValue` helpers
- [CHORE] add tests for encoded dot handling in keys and custom decoder behavior in `DecodeOptions`
- [CHORE] remove unused import of `DecodeKind` from qs.dart
- [CHORE] update decode.dart comments to clarify key decoding and dot/bracket handling logic
- [CHORE] clarify `DecodeOptions` docs for `allowDots` and `decodeDotInKeys` interaction; improve `charsetSentinel` and decoder behavior descriptions
- [CHORE]️ simplify custom decoder handling in `DecodeOptions`; remove dynamic invocation and legacy overloads
- [CHORE] update tests to use new decoder signature with `DecodeKind`; remove legacy dynamic invocation cases
- [CHORE] add tests for leading and double dot handling with `allowDots=true`
- [CHORE] remove legacy dynamic decoder fallback tests and helper class
- [CHORE] fix custom percent-decoding logic to handle non-encoded characters and improve byte extraction
- [CHORE] clarify negative `listLimit` behavior and list growth checks in decode logic comments
- [CHORE] clarify `listLimit` negative value behavior and `throwOnLimitExceeded` interaction in decode options comments
- [CHORE] improve decode tests for nested list handling, list limit error matching, and long input parsing; fix percent-decoding to handle '+' as space
- [CHORE] clarify handling of percent-encoded dots in keys and list growth with negative `listLimit` in decode logic comments

## 1.5.1

- [FIX] fix `decoder` type and include `throwOnLimitExceeded` in equality check

## 1.5.0

- [FEAT] add key-aware decoding capability to the query string decoder via `DecodeKind`

## 1.4.3

- [FIX] optimize map merging and percent-encoding logic in `Utils`
- [FIX] improve percent-decoding performance and refactor merge logic in `Utils`
- [FIX] optimize slice logic for lists and strings to improve bounds handling and performance
- [FIX] optimize iterable handling in encoder for improved performance and consistency
- [FIX] optimize parameter splitting and iterable joining in decoder for improved performance and clarity
- [FIX] refine charset detection and array parsing logic in decoder for improved accuracy and consistency
- [FIX] add utility to create index-keyed map from iterable for improved mapping flexibility
- [FIX] optimize encoder map normalization and key handling for improved type safety and clarity
- [FIX] prevent splitting UTF-16 surrogate pairs across segment boundaries in encoder for improved correctness
- [FIX] refine UTF-16 surrogate handling in encoder for improved correctness and Unicode compliance
- [FIX] optimize list limit enforcement, key handling, and iterable indexing for improved correctness and clarity

## 1.4.2

- [CHORE] improve documentation

## 1.4.1

- [CHORE] enhance type safety and improve readability in `Utils.compact` method

## 1.4.0

- [CHORE] improve `decode` performance

## 1.3.9

- [FIX] make `encode.objKeys` late final to ensure immutability

## 1.3.8

- [FIX] enforce non-nullable `serializeDate` in `EncodeOptions`
- [CHORE] update `serializeDate` related tests

## 1.3.7+1

- [CHORE] re-release 1.3.7 due to a Github Actions issue

## 1.3.7

- [CHORE] update dev_dependencies

## 1.3.6

- [FIX] fix Lists with indices always getting parsed into a Map

## 1.3.5+1

- [FIX] respect `Uri.toStringQs` encode options

## 1.3.5

- [FIX] fix `UriExtension.toStringQs` method to use `queryParametersAll`

## 1.3.4

- [FEAT] make `QS.encode` parameter for `EncodeOptions` optional
- [FEAT] make `QS.decode` parameter for `DecodeOptions` optional

## 1.3.3+1

- [CHORE] fix URL-formatting in readme

## 1.3.3

- [CHORE] refactor `QS.encode` logic for improved readability and efficiency

## 1.3.2

- [FIX] fix `Utils.unescape` for `%` characters ([#28](https://github.com/techouse/qs/pull/28))

## 1.3.1

- [FEAT] use `Utils.combine` more in `QS.decode`
- [CHORE] add more tests
- [CHORE] fix linter warnings

## 1.3.0

- [FEAT] add `DecodeOptions.throwOnLimitExceeded` option ([#26](https://github.com/techouse/qs/pull/26))
- [CHORE] remove dead code in `Utils`
- [CHORE] add more tests
- [CHORE] update dependencies

## 1.2.4

- [CHORE] update [lints](https://pub.dev/packages/lints) to 5.0.0 (was 4.0.0)

## 1.2.3

- [FIX] `QS.decode`: avoid a crash with `interpretNumericEntities: true`, `comma: true`, and `charset: latin1`
- [CHORE] add more tests

## 1.2.2

- [FEAT] add `DecodeOptions.strictDepth` option to throw when input is beyond depth ([#22](https://github.com/techouse/qs/pull/22))

## 1.2.1

- [FIX] fix `QS.decode` output when both `strictNullHandling` and `allowEmptyLists` are set to `true` ([#21](https://github.com/techouse/qs/pull/21))

## 1.2.0

- [FEAT] `QS.decode` returns `Map<String, dynamic>` instead of `Map<dynamic, dynamic>` ([#17](https://github.com/techouse/qs/pull/17))
- [FEAT] add `Uri` extension ([#18](https://github.com/techouse/qs/pull/18)) 
- [FIX] fix decoding encoded square brackets in key names

## 1.1.0

- [FEAT] `DateSerializer` now returns `String` or `null`
- [CHORE] add more tests

## 1.0.10

- [CHORE] add [documentation](https://techouse.github.io/qs/)

## 1.0.9

- [FIX] incorrect parsing of nested params with closing square bracket `]` in the property name ([#12](https://github.com/techouse/qs/pull/12))

## 1.0.8+1

- [CHORE] update readme / documentation

## 1.0.8

- [FEAT] port `String.prototype.slice()` from JavaScript and use that instead of Dart's `String.substring()`
- [CHORE] add comparison test between output of qs_dart and [qs](https://www.npmjs.com/package/qs)
- [CHORE] update test to 1.25.3 (was 1.25.2)
- [CHORE] update path to 1.9.0 (was 1.8.0)

## 1.0.7+1

- [FIX] fix optimization regressions introduced in v1.0.7

## 1.0.7

- [FIX] disable `DecodeOptions.decodeDotInKeys` by default to restore previous behavior
- [FIX] optimize encoding performance under large data volumes, reduce memory usage

## 1.0.6

- [FEAT] add support for `Set`s
- [CHORE] rename `_encode.allowEmptyArrays` to `_encode.allowEmptyLists`
- [CHORE] optimize `Utils.removeUndefinedFromList` method
- [CHORE] delete dead code in `Utils.merge` method
- [CHORE] fix typos in documentation
- [CHORE] add more tests

## 1.0.5

- [CHORE] get rid of unused `filter` variable in `QS.encode` method

## 1.0.4

- [FIX] prevent `Utils.encode` method from encoding `Iterable`, `Map`, `Symbol`, `Record`, `Future` and `Undefined`

## 1.0.3

- [FIX] fix `Utils.isNonNullishPrimitive` method to enable encoding Enums

## 1.0.2

- [FEAT] add equatability to Undefined
- [CHORE] add more tests to raise coverage

## 1.0.1+2

- [CHORE] update documentation

## 1.0.1+1

- [CHORE] lower meta dependency from ^1.11.0 to ^1.9.1
- [CHORE] update documentation
- [CHORE] update example
- [CHORE] update readme

## 1.0.1

- [CHORE] add documentation

## 1.0.0+1

- [FIX] fix repository url in pubspec.yaml

## 1.0.0

- Initial release.
