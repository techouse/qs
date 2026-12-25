# qs_dart

<p align="center">
    <img src="https://github.com/techouse/qs/raw/main/logo.png?raw=true?raw=true" width="256" alt="qs_dart" />
</p>

A query string encoding and decoding library for Dart.

Ported from [qs](https://www.npmjs.com/package/qs) for JavaScript (targeting `qs` **v6.17.2** parity).

[![Pub Version](https://img.shields.io/pub/v/qs_dart)](https://pub.dev/packages/qs_dart)
[![Pub Publisher](https://img.shields.io/pub/publisher/qs_dart)](https://pub.dev/publishers/tusar.dev/packages)
[![Pub Likes](https://img.shields.io/pub/likes/qs_dart)](https://pub.dev/packages/qs_dart/score)
[![Pub Points](https://img.shields.io/pub/points/qs_dart)](https://pub.dev/packages/qs_dart/score)
[![Pub Monthly Downloads](https://img.shields.io/pub/dm/qs_dart)](https://pub.dev/packages/qs_dart/score)
[![PubStats Popularity](https://pubstats.dev/badges/packages/qs_dart/popularity.svg)](https://pubstats.dev/packages/qs_dart)
[![PubStats Rank](https://pubstats.dev/badges/packages/qs_dart/rank.svg)](https://pubstats.dev/packages/qs_dart)
[![PubStats Dependents](https://pubstats.dev/badges/packages/qs_dart/dependents.svg)](https://pubstats.dev/packages/qs_dart)
[![Test](https://github.com/techouse/qs/actions/workflows/test.yml/badge.svg)](https://github.com/techouse/qs/actions/workflows/test.yml)
[![codecov](https://codecov.io/gh/techouse/qs/graph/badge.svg?token=e8KkRgZzPf)](https://codecov.io/gh/techouse/qs)
[![Codacy Badge](https://app.codacy.com/project/badge/Grade/3630ce1150f840e08c94f40754d24688)](https://app.codacy.com/gh/techouse/qs/dashboard?utm_source=gh&utm_medium=referral&utm_content=&utm_campaign=Badge_grade)
[![GitHub](https://img.shields.io/github/license/techouse/qs)](LICENSE)
[![GitHub Sponsors](https://img.shields.io/github/sponsors/techouse)](https://github.com/sponsors/techouse)
[![GitHub Repo stars](https://img.shields.io/github/stars/techouse/qs)](https://github.com/techouse/qs/stargazers)

## Highlights

- **Nested maps & lists**: `a[b][c]=d` ⇄ `{ 'a': { 'b': { 'c': 'd' } } }`; arrays via `a[]=b&a[]=c` or `a[0]=b&a[1]=c`.
- **Multiple list formats**: `indices` (`a[0]=x`), `brackets` (`a[]=x`), `repeat` (`a=x&a=y`), `comma` (`a=x,y`) with optional comma round‑trip.
- **Dot notation**: parse/encode `a.b=c` as nested; options to encode or decode literal dots in keys (`encodeDotInKeys` / `decodeDotInKeys`).
- **Charset & sentinel**: UTF‑8 (default) and Latin‑1; `charsetSentinel` (`utf8=✓`) to auto‑detect encoding.
- **Hooks & controls**: custom `encoder`/`decoder`, encode keys‑only or values‑only, alternate delimiters (string or `RegExp`), ignore leading `?`.
- **Duplicates & empties**: strategies for duplicates (`combine`/`first`/`last`); allow empty list items (`foo[]`) with `allowEmptyLists`.
- **Null handling**: `strictNullHandling`, `skipNulls`, and clear empty‑string behavior.
- **Safety limits**: configurable `depth`, `strictDepth`, `parameterLimit`, `listLimit`, and `parseLists` toggle.
- **Dates & ordering**: pluggable `serializeDate`, stable key ordering with `sort`, selective output via `filter`.
- **Output formats**: spaces as `%20` (RFC 3986, default), `+` with `()` unencoded (RFC 1738), or WHATWG `URLSearchParams`-compatible encoding (`Format.whatwg`).
- **Dart‑friendly**: `Uri.queryParametersQs()` and `Uri.toStringQs()` extensions for idiomatic usage in Dart/Flutter.

## Installation

Add the package to your project:

### For Dart projects:
```sh
dart pub add qs_dart
```

### For Flutter projects:
```sh
flutter pub add qs_dart
```

## Agent skill

This repo includes an optional agent skill at
[`skills/qs-dart/`](https://github.com/techouse/qs/tree/main/skills/qs-dart) for users who want Codex or another
compatible agent to help prepare `qs_dart` encoding and decoding snippets. The skill is user-facing: it focuses on Dart
and Flutter usage, option selection, query-string interoperability, and edge-case caveats.

## Usage

A simple usage example:

```dart
import 'package:qs_dart/qs_dart.dart';
import 'package:test/test.dart';

void main() {
  test('Simple example', () {
    expect(
      QS.decode('a=c'),
      equals({'a': 'c'}),
    );

    expect(
      QS.encode({'a': 'c'}),
      equals('a=c'),
    );
  });
  
  test('Uri Extension usage', () {
    expect(
      Uri.parse('https://test.local/example?a[b][c]=d').queryParametersQs(),
      equals({
        'a': {
          'b': {'c': 'd'}
        }
      }),
    );
    
    expect(
      Uri.https('test.local', '/example', {'a': '1', 'b': '2'}).toStringQs(), 
      equals('https://test.local/example?a=1&b=2'),
    );
  });
}
```

### Decoding Maps

```dart
Map<String, dynamic> decode(
  dynamic str, [
  DecodeOptions options = const DecodeOptions(),
]);
```

[decode] allows you to create nested [Map]s within your query strings, by surrounding the name of sub-keys with 
square brackets `[]`. For example, the string `'foo[bar]=baz'` converts to:

```dart
expect(
  QS.decode('foo[bar]=baz'),
  equals({'foo': {'bar': 'baz'}}),
);
```

URI encoded strings work too:

```dart
expect(
  QS.decode('a%5Bb%5D=c'),
  equals({'a': {'b': 'c'}}),
);
```

You can also nest your [Map]s, like `'foo[bar][baz]=foobarbaz'`:

```dart
expect(
  QS.decode('foo[bar][baz]=foobarbaz'),
  equals({'foo': {'bar': {'baz': 'foobarbaz'}}}),
);
```

By default, nested [Map]s are decoded up to 5 levels deep. For example, decoding
a string like `'a[b][c][d][e][f][g][h][i]=j'` yields the following [Map]:

```dart
expect(
  QS.decode('a[b][c][d][e][f][g][h][i]=j'),
  equals({
    'a': {
      'b': {
        'c': {
          'd': {
            'e': {
              'f': {
                '[g][h][i]': 'j'
              }
            }
          }
        }
      }
    }
  }),
);
```

You can override this limit with [DecodeOptions.depth]:

```dart
expect(
  QS.decode(
    'a[b][c][d][e][f][g][h][i]=j',
    const DecodeOptions(depth: 1),
  ),
  equals({
    'a': {
      'b': {'[c][d][e][f][g][h][i]': 'j'},
    },
  }),
);
```

You can configure [decode] to throw an error when parsing nested input beyond this depth using
[DecodeOptions.strictDepth] (defaults to false):

```dart
expect(
  () => QS.decode(
    'a[b][c][d][e][f][g][h][i]=j',
    const DecodeOptions(
      depth: 1,
      strictDepth: true,
    ),
  ),
  throwsA(isA<RangeError>()),
);
```

The depth limit helps mitigate abuse when [decode] is used to parse user input, and it is recommended to keep it a
reasonably small number. [DecodeOptions.strictDepth] adds a layer of protection by throwing a [RangeError] when the
limit is exceeded, allowing you to catch and handle such cases.

Setting `depth: 0` disables bracket splitting and keeps keys flat (including percent-encoded brackets such as
`a%5Bb%5D=c` → `{'a[b]': 'c'}`), except that a single outermost wrapping bracket pair around the whole key is stripped
(`'[a]=b'` → `{'a': 'b'}`, while `'[[toString]]=foo'` → `{'[toString]': 'foo'}` and `'[abc=v'` → `{'[abc': 'v'}`).

For similar reasons, by default [decode] parses up to **1000** parameters. Override with
[DecodeOptions.parameterLimit]:

```dart
expect(
  QS.decode(
    'a=b&c=d',
    const DecodeOptions(parameterLimit: 1),
  ),
  equals({'a': 'b'}),
);
```

`parameterLimit` bounds the number of parameters. Empty parts, such as the one in `a=b&&c=d`, are not
counted (Node `qs` counts them). A single parameter can produce multiple values
when `comma: true` is enabled. With [DecodeOptions.throwOnLimitExceeded] enabled,
[DecodeOptions.listLimit] applies to each list or comma group built by the parser. Their total
can reach `parameterLimit * listLimit`. For untrusted input, bound the raw input size as well.

**Bracket & parser-differential security note:** `qs` ends a key at the first `]=` instead of the first `=` when a bracket (literal or percent-encoded) opens before the first `=`, or when the pair contains a literal `]=` (for example, `a[>=]=23` decodes as `{'a': {'>=': '23'}}` and `a=b[c]=d` decodes as `{'a=b': {'c': 'd'}}`, while `role=guest%5D=admin` decodes as `{'role': 'guest]=admin'}`). When `qs_dart` sits behind a proxy, WAF, or gateway that parses query strings with standard flat `URLSearchParams` rules, validate authorization decisions against the exact structure produced by the downstream parser rather than assuming two parsers split brackets identically.

To bypass the leading question mark, use [DecodeOptions.ignoreQueryPrefix]:

```dart
expect(
  QS.decode(
    '?a=b&c=d',
    const DecodeOptions(ignoreQueryPrefix: true),
  ),
  equals(
    {'a': 'b', 'c': 'd'},
  ),
);
```

You can provide a custom [DecodeOptions.delimiter]:

```dart
expect(
  QS.decode(
    'a=b;c=d',
    const DecodeOptions(delimiter: ';'),
  ),
  equals({'a': 'b', 'c': 'd'}),
);
```

[DecodeOptions.delimiter] can be a [RegExp] too:

```dart
expect(
  QS.decode(
    'a=b;c=d',
    DecodeOptions(delimiter: RegExp(r'[;,]')),
  ),
  equals({'a': 'b', 'c': 'd'}),
);
```

Enable dot notation with [DecodeOptions.allowDots]:

```dart
expect(
  QS.decode(
    'a.b=c',
    const DecodeOptions(allowDots: true),
  ),
  equals({'a': {'b': 'c'}}),
);
```

Decode percent-encoded dots in keys with [DecodeOptions.decodeDotInKeys].

**Note:** it implies [DecodeOptions.allowDots], so [decode] will error if you set [DecodeOptions.decodeDotInKeys] 
to `true`, and `DecodeOptions.allowDots` to `false`.

```dart
expect(
  QS.decode(
    'name%252Eobj.first=John&name%252Eobj.last=Doe',
    const DecodeOptions(decodeDotInKeys: true),
  ),
  equals({
    'name.obj': {'first': 'John', 'last': 'Doe'}
  }),
);
```

Allow empty [List] values within a [Map] with [DecodeOptions.allowEmptyLists].

```dart
expect(
  QS.decode(
    'foo[]&bar=baz',
    const DecodeOptions(allowEmptyLists: true),
  ),
  equals({
    'foo': [],
    'bar': 'baz',
  }),
);
```

Option [DecodeOptions.duplicates] can be used to change the behavior when duplicate keys are encountered.

```dart
expect(
  QS.decode('foo=bar&foo=baz'),
  equals({
    'foo': ['bar', 'baz']
  }),
);

expect(
  QS.decode(
    'foo=bar&foo=baz',
    const DecodeOptions(duplicates: Duplicates.combine),
  ),
  equals({
    'foo': ['bar', 'baz']
  }),
);

expect(
  QS.decode(
    'foo=bar&foo=baz',
    const DecodeOptions(duplicates: Duplicates.first),
  ),
  equals({'foo': 'bar'}),
);

expect(
  QS.decode(
    'foo=bar&foo=baz',
    const DecodeOptions(duplicates: Duplicates.last),
  ),
  equals({'foo': 'baz'}),
);
```

Bracket notation combines regardless of [DecodeOptions.duplicates]:

```dart
expect(
  QS.decode(
    'a=1&a=2&b[]=1&b[]=2',
    const DecodeOptions(duplicates: Duplicates.last),
  ),
  equals({
    'a': '2',
    'b': ['1', '2'],
  }),
);
```

If you have to deal with legacy browsers or services, there's also support for decoding percent-encoded octets as
[latin1]:

```dart
expect(
  QS.decode(
    'a=%A7',
    const DecodeOptions(charset: latin1),
  ),
  equals({'a': '§'}),
);
```

Some services add an initial `utf8=✓` value to forms so that old Internet Explorer versions are more likely to submit the
form as utf-8. Additionally, the server can check the value against wrong encodings of the checkmark character and detect 
that a query string or `application/x-www-form-urlencoded` body was *not* sent as utf-8, eg. if the form had an 
`accept-charset` parameter or the containing page had a different character set.

**QS** supports this mechanism via the [DecodeOptions.charsetSentinel] option.
If specified, the `utf8` parameter will be omitted from the returned [Map].
It will be used to switch to [latin1] or [utf8] mode depending on how the checkmark is encoded.

**Important**: When you specify both the [DecodeOptions.charset] option and the [DecodeOptions.charsetSentinel] option, 
the [DecodeOptions.charset] will be overridden when the request contains a `utf8` parameter from which the actual charset 
can be deduced. In that sense the [DecodeOptions.charset] will behave as the default charset rather than the authoritative 
charset.

```dart
expect(
  QS.decode(
    'utf8=%E2%9C%93&a=%C3%B8',
    const DecodeOptions(
      charset: latin1,
      charsetSentinel: true,
    ),
  ),
  equals({'a': 'ø'}),
);

expect(
  QS.decode(
    'utf8=%26%2310003%3B&a=%F8',
    const DecodeOptions(
      charset: utf8,
      charsetSentinel: true,
    ),
  ),
  equals({'a': 'ø'}),
);
```

If you want to decode the [`&#...;`](https://www.w3schools.com/html/html_entities.asp) syntax to the actual character,
you can specify the [DecodeOptions.interpretNumericEntities] option as well:

```dart
expect(
  QS.decode(
    'a=%26%239786%3B',
    const DecodeOptions(
      charset: latin1,
      interpretNumericEntities: true,
    ),
  ),
  equals({'a': '☺'}),
);
```

It also works when the charset has been detected in [DecodeOptions.charsetSentinel] mode.

### Decoding Lists

[decode] can also decode [List]s using a similar `[]` notation:

```dart
expect(
  QS.decode('a[]=b&a[]=c'),
  equals({
    'a': ['b', 'c']
  }),
);
```

You may specify an index as well:

```dart
expect(
  QS.decode('a[1]=c&a[0]=b'),
  equals({
    'a': ['b', 'c']
  }),
);
```

Note that the only difference between an index in a [List] and a key in a [Map] is that the value between the brackets
must be a number to create a [List]. When creating [List]s with specific indices, [decode] will compact a sparse 
[List] to only the existing values preserving their order:

```dart
expect(
  QS.decode('a[1]=b&a[15]=c'),
  equals({
    'a': ['b', 'c']
  }),
);
```

Note that an empty string is also a value, and will be preserved:

```dart
expect(
  QS.decode('a[]=&a[]=b'),
  equals({
    'a': ['', 'b']
  }),
);
expect(
  QS.decode('a[0]=b&a[1]=&a[2]=c'),
  equals({
    'a': ['b', '', 'c']
  }),
);
```

[decode] treats numeric [List] indices below **20** as list positions by default.
Larger indices become [Map] keys instead, avoiding huge sparse [List]s for inputs such as `a[999999999]`.

```dart
expect(
  QS.decode('a[100]=b'),
  equals({
    'a': {'100': 'b'}
  }),
);
```

This limit can be overridden by passing an [DecodeOptions.listLimit] option:

```dart
expect(
  QS.decode(
    'a[0]=b',
    const DecodeOptions(listLimit: 0),
  ),
  equals({
    'a': {'0': 'b'}
  }),
);
```

[DecodeOptions.listLimit] sets the representation threshold for each list. With the default limit of
20, `a[19]=b` can still become a [List], while `a[20]=b` falls back to a [Map] without discarding values.
Merges count the elements that exist, not the span of a sparse list, so `a=x&a[19]=y` produces
`{'a': ['x', 'y']}`.
With `comma: true`, a single value can expand into more elements than the threshold. Set
[DecodeOptions.throwOnLimitExceeded] to `true` to reject an oversized list or comma group (including one under `[]=`).
In strict mode, `listLimit` applies to each list built by the parser, and their total can reach
`parameterLimit * listLimit` elements. With `comma: false`, a list returned directly by a custom
value decoder for a plain parameter can exceed `listLimit`. Enforce any bound on that list in
the custom decoder. Scalar fields and explicitly allowed empty lists (`a[]=` with
`allowEmptyLists: true`) still succeed when `listLimit <= 0`.

A [Map] that holds a list past `listLimit` is still treated as a list after `decode` returns it, so a custom `decoder`
that hands it back gives `decode` a list again. With `throwOnLimitExceeded: true`, such a value is kept when it is the
only value of its key. A plain or `[]` value that follows it under the same key (`a=B&a=x`, where the decoder returns it
for `B`) throws a `RangeError`. When it comes after a plain or `[]` value (`a=x&a=B`), it throws if an item would be
added at, or moved to, index `listLimit` or higher; Node `qs` `6.17.2` accepts this.

To disable List parsing entirely, set [DecodeOptions.parseLists] to `false`.

```dart
expect(
  QS.decode(
    'a[]=b',
    const DecodeOptions(parseLists: false),
  ),
  equals({
    'a': {'0': 'b'}
  }),
);
```

If you mix notations, [decode] will merge the two items into a [Map]:

```dart
expect(
  QS.decode('a[0]=b&a[b]=c'),
  equals({
    'a': {'0': 'b', 'b': 'c'}
  }),
);
```

When a key appears as both an object and a scalar, [DecodeOptions.strictMerge]
wraps the conflict in a [List] by default:

```dart
expect(
  QS.decode('a[b]=c&a=d'),
  equals({
    'a': [
      {'b': 'c'},
      'd',
    ]
  }),
);
```

Set `strictMerge: false` to restore legacy scalar-key merge behavior:

```dart
expect(
  QS.decode(
    'a[b]=c&a=d',
    const DecodeOptions(strictMerge: false),
  ),
  equals({
    'a': {'b': 'c', 'd': true}
  }),
);
```

You can also create [List]s of [Map]s:

```dart
expect(
  QS.decode('a[][b]=c'),
  equals({
    'a': [
      {'b': 'c'}
    ]
  }),
);
```

Some systems join list items with commas; [decode] can parse this when [DecodeOptions.comma] is set to `true`:

```dart
expect(
  QS.decode(
    'a=b,c',
    const DecodeOptions(comma: true),
  ),
  equals({
    'a': ['b', 'c']
  }),
);
```

Note the difference between repeated keys and empty-bracket keys when `comma: true`:
- `a=b,c&a=d` flattens into `{'a': ['b', 'c', 'd']}`
- `a[]=b,c&a[]=d` nests the comma group inside the bracket list: `{'a': [['b', 'c'], 'd']}`

(_[decode] cannot convert nested [Map]s, such as `'a={b:1},{c:d}'`_)

Numeric entities are only interpreted when the effective charset is ISO-8859-1 (`charset: latin1`, or a `utf8=%26%2310003%3B` sentinel detected with [DecodeOptions.charsetSentinel]); with UTF-8 they stay literal. When [DecodeOptions.interpretNumericEntities] is enabled, a numeric entity above `U+10FFFF` or a lone surrogate-half entity decodes to `U+FFFD`; a high half directly followed by a low half still combines into one code point.

### Decoding primitive/scalar values (`num`, `bool`, `null`, etc.)

By default, all values are parsed as [String]s.

```dart
expect(
  QS.decode('a=15&b=true&c=null'),
  equals({
    'a': '15',
    'b': 'true',
    'c': 'null',
  }),
);
```

### Encoding

```dart
String encode(
  Object? object, [
  EncodeOptions options = const EncodeOptions(),
]);
```

[encode] will by default URI encode the output. [Map]s are stringified as you would expect:

```dart
expect(
  QS.encode({'a': 'b'}),
  equals('a=b'),
);
expect(
  QS.encode({'a': {'b': 'c'}}),
  equals('a%5Bb%5D=c'),
);
```

Any [Map] can be the value to encode, such as a `Map<String?, Object?>` or a `Map<int, String>`. Keys are written as
text, as in nested maps (a `null` key is written as `null`). A `filter` list matches keys by value, so `1` selects an
`int` key and `'1'` does not. A `filter` function is given a copy of a `Map<String, dynamic>`, and any other [Map] itself.

This encoding can be disabled by setting the [EncodeOptions.encode] option to `false`:

```dart
expect(
  QS.encode(
    {
      'a': {'b': 'c'}
    },
    const EncodeOptions(encode: false),
  ),
  equals('a[b]=c'),
);
```

Note: when a value is a `ByteBuffer`, it is still decoded using the selected
charset even when `encode` is `false`, so the emitted value reflects the buffer
contents.

Encoding can be disabled for keys by setting the [EncodeOptions.encodeValuesOnly] option to `true`:

```dart
expect(
  QS.encode(
    {
      'a': 'b',
      'c': ['d', 'e=f'],
      'f': [
        ['g'],
        ['h']
      ]
    },
    const EncodeOptions(encodeValuesOnly: true),
  ),
  equals('a=b&c[0]=d&c[1]=e%3Df&f[0][0]=g&f[1][0]=h'),
);
```

You can supply a custom [Encoder] via [EncodeOptions.encoder]:

```dart
expect(
  QS.encode(
    {
      'a': {'b': 'č'}
    },
    EncodeOptions(
      encoder: (
        str, {
        Encoding? charset,
        Format? format,
      }) =>
          switch (str) {
        'č' => 'c',
        _ => str,
      },
    ),
  ),
  equals('a[b]=c'),
);
```

_(Note: [EncodeOptions.encoder] is ignored when [EncodeOptions.encode] is `false`.)_

Similar to [EncodeOptions.encoder] there is a [DecodeOptions.decoder] option for [decode] to override decoding of 
properties and values:

```dart
expect(
  QS.decode(
    'foo=123', 
    DecodeOptions(
      decoder: (String? str, {Encoding? charset}) =>
        num.tryParse(str ?? '') ?? str,
    ),
  ),
  equals({'foo': 123}),
);
```

Examples beyond this point will be shown as though the output is not URI encoded for clarity.
Please note that the return values in these cases *will* be URI encoded during real usage.

When [List]s are encoded, they follow the [EncodeOptions.listFormat] option, which defaults to [ListFormat.indices]:

```dart
expect(
  QS.encode(
    {
      'a': ['b', 'c', 'd']
    },
    const EncodeOptions(encode: false),
  ),
  equals('a[0]=b&a[1]=c&a[2]=d'),
);
```

You can override this by setting [EncodeOptions.indices] to `false`, or, more explicitly, the
[EncodeOptions.listFormat] option to [ListFormat.repeat]:

```dart
expect(
  QS.encode(
    {
      'a': ['b', 'c', 'd']
    },
    const EncodeOptions(
      encode: false,
      indices: false,
    ),
  ),
  equals('a=b&a=c&a=d'),
);
```

You can choose the list encoding style with [EncodeOptions.listFormat]:

```dart
expect(
  QS.encode(
    {
      'a': ['b', 'c']
    },
    const EncodeOptions(
      encode: false,
      listFormat: ListFormat.indices,
    ),
  ),
  equals('a[0]=b&a[1]=c'),
);

expect(
  QS.encode(
    {
      'a': ['b', 'c']
    },
    const EncodeOptions(
      encode: false,
      listFormat: ListFormat.brackets,
    ),
  ),
  equals('a[]=b&a[]=c'),
);

expect(
  QS.encode(
    {
      'a': ['b', 'c']
    },
    const EncodeOptions(
      encode: false,
      listFormat: ListFormat.repeat,
    ),
  ),
  equals('a=b&a=c'),
);

expect(
  QS.encode(
    {
      'a': ['b', 'c']
    },
    const EncodeOptions(
      encode: false,
      listFormat: ListFormat.comma,
    ),
  ),
  equals('a=b,c'),
);
```

**Note:** When using [EncodeOptions.listFormat] set to [ListFormat.comma], you can also pass the [EncodeOptions.commaRoundTrip]
option set to `true` or `false`, to append `[]` on single-item [List]s, so that they can round trip through a parse.
Each item is encoded on its own and the separator is a literal `,`, so `{'a': ['c,d', 'e']}` is `a=c%2Cd,e` (as of Node `qs` `6.17.2`; earlier releases wrote `%2C` for the separator).
Set [EncodeOptions.commaCompactNulls] to `true` with the same format when you'd like to drop `null` entries instead of keeping empty slots (for example, `[true, false, null, true]` becomes `true,false,true`).

When [Map]s are encoded, by default they use bracket notation:

```dart
expect(
  QS.encode(
    {
      'a': {
        'b': {'c': 'd', 'e': 'f'}
      }
    },
    const EncodeOptions(encode: false),
  ),
  equals('a[b][c]=d&a[b][e]=f'),
);
```

Encoding is unbounded by default. To reject maps or lists that nest deeper than a specified level, set
[EncodeOptions.depth]. Top-level values have depth 0; exceeding the limit throws a [RangeError]:

```dart
expect(
  QS.encode(
    {
      'a': {
        'b': {'c': 'd'}
      }
    },
    const EncodeOptions(depth: 2),
  ),
  equals('a%5Bb%5D%5Bc%5D=d'),
);
```

You may override this to use dot notation by setting the [EncodeOptions.allowDots] option to `true`:

```dart
expect(
  QS.encode(
    {
      'a': {
        'b': {'c': 'd', 'e': 'f'}
      }
    },
    const EncodeOptions(
      encode: false,
      allowDots: true,
    ),
  ),
  equals('a.b.c=d&a.b.e=f'),
);
```

Encode literal dots in keys with [EncodeOptions.encodeDotInKeys] (use with [EncodeOptions.allowDots]):

```dart
expect(
  QS.encode(
    {
      'name.obj': {'first': 'John', 'last': 'Doe'}
    },
    const EncodeOptions(
      allowDots: true,
      encodeDotInKeys: true,
    ),
  ),
  equals('name%252Eobj.first=John&name%252Eobj.last=Doe'),
);
```

This also encodes dotted top-level keys with primitive values: `QS.encode({'a.b': 'c'}, const EncodeOptions(encodeDotInKeys: true))` returns `a%252Eb=c`.

**Caveat:** when both [EncodeOptions.encodeValuesOnly] and [EncodeOptions.encodeDotInKeys] are `true`, only the dots are encoded in keys. Values are encoded as usual.

You may allow empty [List] values by setting the [EncodeOptions.allowEmptyLists] option to `true`:

```dart
expect(
  QS.encode(
    {
      'foo': [],
      'bar': 'baz',
    },
    const EncodeOptions(
      encode: false,
      allowEmptyLists: true,
    ),
  ),
  equals('foo[]&bar=baz'),
);
```

Empty strings and null values will omit the value, but the equals sign (`=`) remains in place:

```dart
expect(
  QS.encode(
    {
      'a': '',
    },
  ),
  equals('a='),
);
```

Keys with no values (e.g., empty [Map]s or [List]s) produce no output:

```dart
expect(
  QS.encode(
    {
      'a': [],
    },
  ),
  equals(''),
);

expect(
  QS.encode(
    {
      'a': {},
    },
  ),
  equals(''),
);

expect(
  QS.encode(
    {
      'a': [{}],
    },
  ),
  equals('')
);

expect(
  QS.encode(
    {
      'a': {'b': []},
    },
  ),
  equals('')
);

expect(
  QS.encode(
    {
      'a': {'b': {}},
    },
  ),
  equals('')
);
```

The query string may optionally be prepended with a question mark:

```dart
expect(
  QS.encode(
    {
      'a': 'b',
      'c': 'd',
    },
    const EncodeOptions(addQueryPrefix: true),
  ),
  equals('?a=b&c=d'),
);
```

The delimiter may be overridden as well:

```dart
expect(
  QS.encode(
    {
      'a': 'b',
      'c': 'd',
    },
    const EncodeOptions(delimiter: ';'),
  ),
  equals('a=b;c=d'),
);
```

[double] values are written like JavaScript `String(x)` on every platform: the shortest digits that round-trip,
plain notation when `1e-6 <= |x| < 1e21`, otherwise a lower-case exponent with a sign, and no trailing `.0` (the Dart
VM's `toString` adds one). `-0.0` becomes `0`; `NaN` and `Infinity` are unchanged.

```dart
expect(
  QS.encode(
    {'a': 1e20, 'b': 1e21, 'c': 1e-7, 'd': 2.0},
    const EncodeOptions(encode: false),
  ),
  equals('a=100000000000000000000&b=1e+21&c=1e-7&d=2'),
);
```

If you only want to override the serialization of [DateTime] objects, you can provide a custom [DateSerializer] in the
[EncodeOptions.serializeDate] option:

```dart
expect(
  QS.encode(
    {
      'a': DateTime.fromMillisecondsSinceEpoch(7).toUtc(),
    },
    const EncodeOptions(encode: false),
  ),
  equals('a=1970-01-01T00:00:00.007Z'),
);
expect(
  QS.encode(
    {
      'a': DateTime.fromMillisecondsSinceEpoch(7).toUtc(),
    },
    EncodeOptions(
      encode: false,
      serializeDate: (DateTime date) =>
          date.millisecondsSinceEpoch.toString(),
    ),
  ),
  equals('a=7'),
);
```

You may use the [EncodeOptions.sort] option to affect the order of parameter keys:

```dart
expect(
  QS.encode(
    {
      'a': 'c',
      'z': 'y',
      'b': 'f',
    },
    EncodeOptions(
      encode: false,
      sort: (a, b) => a.compareTo(b),
    ),
  ),
  equals('a=c&b=f&z=y'),
);
```

Finally, you can use the [EncodeOptions.filter] option to restrict which keys will be included in the encoded output.
If you pass a [Function], it will be called for each key to obtain the replacement value.
Otherwise, if you pass a [List], it will be used to select properties and [List] indices to be encoded:
```dart
expect(
  QS.encode(
    {
      'a': 'b',
      'c': 'd',
      'e': {
        'f': DateTime.fromMillisecondsSinceEpoch(123),
        'g': [2],
      },
    },
    EncodeOptions(
      encode: false,
      filter: (prefix, value) => switch (prefix) {
        'e[f]' => (value as DateTime).millisecondsSinceEpoch,
        'e[g][0]' => (value as num) * 2,
        _ => value,
      },
    ),
  ),
  equals('a=b&c=d&e[f]=123&e[g][0]=4'),
);

expect(
  QS.encode(
    {
      'a': 'b',
      'c': 'd',
      'e': 'f',
    },
    const EncodeOptions(
      encode: false,
      filter: ['a', 'e'],
    ),
  ),
  equals('a=b&e=f'),
);

expect(
  QS.encode(
    {
      'a': ['b', 'c', 'd'],
      'e': 'f',
    },
    const EncodeOptions(
      encode: false,
      filter: ['a', 0, 2],
    ),
  ),
  equals('a[0]=b&a[2]=d'),
);
```

A function filter runs before date serialization: dates returned unchanged or produced by the filter still use
[EncodeOptions.serializeDate] (or the default ISO 8601 representation), including dates inside comma-format lists.

With [ListFormat.comma], dates are replaced by their serialized text before a list is joined. A nested [Set] (or other
[Iterable]) that holds a date, at any depth, is therefore prepared as a [List] copy: a set would merge two dates with the
same text, for example two days of one year under a `serializeDate` that writes only the year, and lose an item. A nested
[Set] without dates stays a [Set]. A custom `encoder`, which is given nested containers, sees this difference. The input
is not modified.

Neither `serializeDate` nor a custom `encoder` should change the value being encoded, including a list or map that an
`encoder` is given. Dart writes the items of a comma list one after another, so what such a change does can differ from
Node:

- A change that `serializeDate` makes inside an item that is already written does not show (in Node it does).
- A change that a custom `encoder` makes to the list whose items it is being given, or to a later nested list that holds
  a date, shows (in Node it does not).
- With `commaCompactNulls`, which copies the list first, a change to the list itself does not show.

### Handling of `null` values

By default, `null` values are treated like empty strings:

```dart
expect(
  QS.encode(
    {
      'a': null,
      'b': '',
    },
  ),
  equals('a=&b='),
);
```

Decoding does not distinguish between parameters with and without equal signs.
Both are converted to empty strings.

```dart
expect(
  QS.decode('a&b='),
  equals({
    'a': '',
    'b': '',
  }),
);
```

To distinguish between `null` values and empty [String]s use the [EncodeOptions.strictNullHandling] flag. 
In the result string the `null` values have no `=` sign:

```dart
expect(
  QS.encode(
    {
      'a': null,
      'b': '',
    },
    const EncodeOptions(strictNullHandling: true),
  ),
  equals('a&b='),
);
```

To decode values without `=` back to `null` use the [DecodeOptions.strictNullHandling] flag:

```dart
expect(
  QS.decode(
    'a&b=',
    const DecodeOptions(strictNullHandling: true),
  ),
  equals({
    'a': null,
    'b': '',
  }),
);
```

To completely skip rendering keys with `null` values, use the [EncodeOptions.skipNulls] flag:

```dart
expect(
  QS.encode(
    {
      'a': 'b',
      'c': null,
    },
    const EncodeOptions(skipNulls: true),
  ),
  equals('a=b'),
);
```

If you're communicating with legacy systems, you can switch to [latin1] using the [EncodeOptions.charset] option:

```dart
expect(
  QS.encode(
    {
      'æ': 'æ',
    },
    const EncodeOptions(charset: latin1),
  ),
  equals('%E6=%E6'),
);
```

Characters that don't exist in [latin1] will be converted to numeric entities, similar to what browsers do (one entity per code point, so `😀` is `&#128512;`):

```dart
expect(
  QS.encode(
    {
      'a': '☺',
    },
    const EncodeOptions(charset: latin1),
  ),
  equals('a=%26%239786%3B'),
);
```

You can use the [EncodeOptions.charsetSentinel] option to announce the character by including an `utf8=✓` parameter with
the proper encoding of the checkmark, similar to what Ruby on Rails and others do when submitting forms.

```dart
expect(
  QS.encode(
    {
      'a': '☺',
    },
    const EncodeOptions(charsetSentinel: true),
  ),
  equals('utf8=%E2%9C%93&a=%E2%98%BA'),
);
expect(
  QS.encode(
    {
      'a': 'æ',
    },
    const EncodeOptions(
      charset: latin1,
      charsetSentinel: true,
    ),
  ),
  equals('utf8=%26%2310003%3B&a=%E6'),
);
```

### Dealing with special character sets

By default, the encoding and decoding of characters is done in [utf8], and [latin1] support is also built in via 
the [EncodeOptions.charset] and [DecodeOptions.charset] parameter, respectively.

If you wish to encode query strings to a different character set (i.e.
[Shift JIS](https://en.wikipedia.org/wiki/Shift_JIS)) you can use the [euc](https://pub.dev/packages/euc) package

```dart
expect(
  QS.encode(
    {
      'a': 'こんにちは！',
    },
    EncodeOptions(
      encoder: (str, {Encoding? charset, Format? format}) {
        if ((str as String?)?.isNotEmpty ?? false) {
          final Uint8List buf = Uint8List.fromList(
            ShiftJIS().encode(str!),
          );
          final List<String> result = [
            for (int i = 0; i < buf.length; ++i) buf[i].toRadixString(16)
          ];
          return '%${result.join('%')}';
        }
        return '';
      },
    ),
  ),
  equals('%61=%82%b1%82%f1%82%c9%82%bf%82%cd%81%49'),
);
```

This also works for decoding of query strings:

```dart
expect(
  QS.decode(
    '%61=%82%b1%82%f1%82%c9%82%bf%82%cd%81%49',
    DecodeOptions(
      decoder: (str, {Encoding? charset}) {
        if (str == null) {
          return null;
        }

        final RegExp reg = RegExp(r'%([0-9A-F]{2})', caseSensitive: false);
        final List<int> result = [];
        Match? parts;
        while ((parts = reg.firstMatch(str!)) != null && parts != null) {
          result.add(int.parse(parts.group(1)!, radix: 16));
          str = str.substring(parts.end);
        }
        return ShiftJIS().decode(
          Uint8List.fromList(result),
        );
      },
    ),
  ),
  equals({
    'a': 'こんにちは！',
  }),
);
```

### RFC 3986, RFC 1738, and WHATWG encoding formats

The default [EncodeOptions.format] is [Format.rfc3986] which encodes `' '` to `%20` which is backward compatible.
You can also set [EncodeOptions.format] to [Format.rfc1738] (which encodes `' '` to `+`, and in UTF-8 leaves `(` / `)` unencoded; in `latin1` mode `(` and `)` are always percent-encoded as `%28`/`%29` like Node `qs`)
or [Format.whatwg] (which matches WHATWG `URLSearchParams` in UTF-8: `' '` to `+`, `*` unencoded, and `~`, `(`, `)` percent-encoded).
Note that adding [Format.whatwg] to the [Format] enum requires Dart callers with an exhaustive `switch (format)` (without a `default` branch) to handle the new value.

```dart
expect(
  QS.encode(
    {
      'a': 'b c',
    },
  ),
  equals('a=b%20c'),
);

expect(
  QS.encode(
    {
      'a': 'b c',
    },
    const EncodeOptions(format: Format.rfc3986),
  ),
  equals('a=b%20c'),
);

expect(
  QS.encode(
    {
      'a': 'b c',
    },
    const EncodeOptions(format: Format.rfc1738),
  ),
  equals('a=b+c'),
);

expect(
  QS.encode(
    {
      'a': '*~() b',
    },
    const EncodeOptions(format: Format.whatwg),
  ),
  equals('a=*%7E%28%29+b'),
);
```

### Node `qs` v6.17.2 parity & intentional divergences

`qs_dart` targets Node [`qs`](https://github.com/ljharb/qs) **v6.17.2** parity across Dart VM and `dart2js`, with the following explicit intentional divergences:

- **Safe array-index cap (`2^53 - 1`)**: Canonical numeric bracket/overflow/conflict indices are capped at `9007199254740991` (`2^53 - 1`, with exact `BigInt` overflow arithmetic across Dart VM and `dart2js`). Keys `>= 2^53` stay ordinary string map keys instead of reproducing JS IEEE-754 precision-loss overwrites at `2^53`.
- **Structured-input cyclic merge safety**: Decoding pre-parsed `Map` inputs iteratively copies caller-owned `Map`/`List` containers without mutation and includes an active-pair cycle guard (derived from upstream `6b64e77`) so meeting cyclic containers terminate cleanly instead of looping infinitely.
- **Merge limit for repeated references**: `QS.decode` throws `RangeError` when merging or copying repeated references to one `Map` or `Iterable` visits too many entries: more than 100,000 and more than ten times the size of the input (its key lengths, one for each value of a query string, the entries of each container, counted once as given and, with `comma`, one for each item after the first of a comma value in a query string or of a top-level string of a `Map` input). A container that a custom `decoder` returns later in a query string, and a lazy iterable that has not been read yet, are not part of that size yet. Until a key of a query string is
decoded, it counts with the length it has in the query. Every entry that a merge or a `[]` key reads, copies or scans counts, as does every copy made while a query string is read: of a repeated key, of `a` sent with `a[]`, and of a comma group past `listLimit`. A map that joins a list is one entry, and what was counted as a list was built is not counted again when a `[]` key copies it. This concerns a `Map` input and values returned by a custom `decoder`, and does not depend on `throwOnLimitExceeded`.
- **Custom decoder container ownership**: `QS.decode` never mutates caller-owned `Map`/`List` containers returned by custom decoders during merging or compaction (including read-only, `const`, and fixed-length containers): borrowed containers that need merging or compaction are copied on write while preserving aliases, cycles, and parser-managed overflow/conflict metadata, whereas clean borrowed containers that need no compaction or merging retain their caller identity (this is copy-on-write non-mutation, not a deep snapshot). Standalone unmerged caller `Set`s remain outside plain `Map`/`List` compaction.
- **Option & syntax boundaries**: `decodeDotInKeys: true` requires `allowDots: true` (Node accepts an explicit `allowDots: false` and keeps the encoded dot).
- **JavaScript-only behaviours**: Node drops keys that collide with `Object.prototype` members (`toString`, `hasOwnProperty`, `__proto__`, `constructor[prototype]`) and writes a `Map`/object inside a comma list as `[object Object]`; Dart maps have no prototype, so those keys are kept as ordinary keys and a `Map` inside a comma list is written as its Dart text (for example `{b: 1}`). With `listLimit: -1` the `RangeError` carries no `limit` value.
- **`skipNulls` and empty comma lists**: with `ListFormat.comma` and `skipNulls: true`, a list whose joined text is empty, such as `['']`, `[[]]` or `[[null]]`, writes nothing, where Node writes `a=`.
- **`Set`s and other iterables**: a `Set` or other `Iterable` is written item by item, like a `List`, also when it is an item of a comma list (with the default encoder). Node `qs` writes nothing for a `Set`, and `[object Set]` for one inside a comma list.
- **Custom map key equality**. Copies retain value equality for standard maps and key identity for
  verified `Map.identity()` and `HashMap.identity()` types. For other map types, distinct keys
  that compare equal under `==` remain separate entries through identity equality. For example,
  the copy of a `SplayTreeMap` with colliding object keys keeps both entries and uses object
  identity for lookup. Pass the original key objects to retrieve those entries. Unrecognized maps
  without visible collisions are copied to insertion-ordered `LinkedHashMap` instances with value
  equality. To retain key identity before any collision is visible, use a recognized type such as
  `Map<String, dynamic>.identity()` or `Map<Object?, dynamic>.identity()`.
- **`dart2js` JS-string identity in `Map.identity()`**: On the Dart VM, `Map.identity()` keeps distinct `String` object instances with equal text separate (for example, an explicit string key colliding with a generated overflow key across consecutive shifts); under `dart2js`, JavaScript strings are primitives compared by value, so equal-text `String` keys merge by value.
- **Numeric-root `[]` list-length checks (Decision D10)**: When decoding structured `Map` inputs whose key ends in `[]` with a canonical numeric root (such as `{'0[]': [['a', 'b']]}`), with `throwOnLimitExceeded: true` the existing `List` length or UTF-16 `String` length at that index counts toward `listLimit` (independent of `parseLists`); map-owned `'length'` keys and JavaScript `Array.prototype` properties are intentionally not duck-typed as list lengths.

---

## Other ports

| Port                       | Repository                                                  | Package                                                                                                                                                                                       |
|----------------------------|-------------------------------------------------------------|-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| Python                     | [techouse/qs_codec](https://github.com/techouse/qs_codec)   | [![PyPI](https://img.shields.io/pypi/v/qs-codec?logo=python&label=PyPI)](https://pypi.org/project/qs-codec/)                                                                                  |
| Kotlin / JVM + Android AAR | [techouse/qs-kotlin](https://github.com/techouse/qs-kotlin) | [![Maven Central](https://img.shields.io/maven-central/v/io.github.techouse/qs-kotlin?logo=kotlin&label=Maven%20Central)](https://central.sonatype.com/artifact/io.github.techouse/qs-kotlin) |
| Swift / Objective-C        | [techouse/qs-swift](https://github.com/techouse/qs-swift)   | [![SPM](https://img.shields.io/github/v/release/techouse/qs-swift?logo=swift&label=SwiftPM)](https://swiftpackageindex.com/techouse/qs-swift)                                                 |
| .NET / C#                  | [techouse/qs-net](https://github.com/techouse/qs-net)       | [![NuGet](https://img.shields.io/nuget/v/QsNet?logo=dotnet&label=NuGet)](https://www.nuget.org/packages/QsNet)                                                                                |
| Rust                       | [techouse/qs_rust](https://github.com/techouse/qs_rust)     | [![crates.io](https://img.shields.io/crates/v/qs_rust?logo=rust&label=crates.io)](https://crates.io/crates/qs_rust)                                                                           |
| Node.js (original)         | [ljharb/qs](https://github.com/ljharb/qs)                   | [![npm](https://img.shields.io/npm/v/qs?logo=javascript&label=npm)](https://www.npmjs.com/package/qs)                                                                                         |

---

Special thanks to the authors of [qs](https://www.npmjs.com/package/qs) for JavaScript:
- [Jordan Harband](https://github.com/ljharb)
- [TJ Holowaychuk](https://github.com/visionmedia/node-querystring)
