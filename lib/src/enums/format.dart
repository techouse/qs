/// Signature for a *post–percent-encoding* formatter that normalizes a single
/// URI component string.
///
/// The `value` must already be percent-encoded (i.e. spaces are `%20`, reserved
/// characters are escaped as needed). A formatter may then apply output
/// normalization such as converting `%20` to `+` for the classic
/// `application/x-www-form-urlencoded` style.
///
/// Return the formatted string to be emitted in the final query.
typedef Formatter = String Function(String value);

/// Output formatting strategies applied during percent-encoding and post-formatting.
///
/// The encoder encodes components according to the selected [Format] and then
/// applies [Format.formatter] to each token when building the final string.
/// Use:
///  * [Format.rfc3986] for strict, standards-compliant output (default).
///  * [Format.rfc1738] to emulate legacy `x-www-form-urlencoded` where
///    spaces are rendered as `+` and `(` / `)` remain unencoded.
///  * [Format.whatwg] for WHATWG `application/x-www-form-urlencoded` output
///    matching `URLSearchParams` (spaces as `+`, `*` unencoded, `~` / `(` / `)`
///    percent-encoded).
enum Format {
  /// https://datatracker.ietf.org/doc/html/rfc1738
  ///
  /// Legacy `application/x-www-form-urlencoded` style: converts `%20` to `+`
  /// for spaces and leaves all other percent-escapes intact. Useful when
  /// interoperating with systems that still expect `+` for spaces.
  rfc1738(_rfc1738Formatter),

  /// https://datatracker.ietf.org/doc/html/rfc3986
  /// (default)
  ///
  /// Strict RFC 3986 output: leaves the percent-encoded string unchanged,
  /// including spaces as `%20`. Prefer this unless you must match legacy forms.
  rfc3986(_rfc3986Formatter),

  /// https://url.spec.whatwg.org/#application/x-www-form-urlencoded
  ///
  /// WHATWG `application/x-www-form-urlencoded` output matching
  /// `URLSearchParams`: encodes spaces as `+`, leaves `A-Za-z0-9-._*`
  /// unencoded in UTF-8, and percent-encodes `~`, `(`, and `)`.
  ///
  /// Note: adding this enum value requires Dart callers using an exhaustive
  /// `switch (format)` expression or statement (without a `default` branch)
  /// to handle [Format.whatwg] when upgrading.
  whatwg(_whatwgFormatter);

  /// Constructs a `Format` with the function that will be applied to each
  /// already-encoded component during emission.
  const Format(this.formatter);

  /// The normalization function applied to each percent-encoded token.
  final Formatter formatter;

  /// Returns the case name (`"rfc1738"` / `"rfc3986"` / `"whatwg"`), handy for logging.
  @override
  String toString() => name;

  /// Rewrites `%20` to `+` (space) and returns the result unchanged otherwise.
  /// No decoding is performed.
  static String _rfc1738Formatter(final String value) =>
      value.replaceAll('%20', '+');

  /// Identity formatter: returns the input unchanged.
  static String _rfc3986Formatter(final String value) => value;

  /// Rewrites `%20` to `+` (space) for WHATWG form-urlencoded output.
  static String _whatwgFormatter(final String value) =>
      value.replaceAll('%20', '+');
}
