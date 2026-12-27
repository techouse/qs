const bool isJs = identical(0, 0.0);

String freshString(final String value) => String.fromCharCodes(value.codeUnits);

final class Box {
  Box(this.v, [this.order = 0]);

  final String v;
  final int order;

  @override
  bool operator ==(final Object other) => other is Box && other.v == v;

  @override
  int get hashCode => v.hashCode;

  @override
  String toString() => 'Box($v,$order)';
}

final class SingleItemIterable<T> extends Iterable<T> {
  const SingleItemIterable(this._item);

  final T _item;

  @override
  Iterator<T> get iterator => <T>[_item].iterator;
}
