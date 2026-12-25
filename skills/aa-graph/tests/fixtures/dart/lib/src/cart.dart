import 'package:meta/meta.dart';
import 'money.dart';

/// Something with a price.
abstract class Priced {
  /// The price.
  Money price();
}

class Entity {
  String id = '';
}

/// Logs messages.
mixin Logging on Entity {
  void log(String message) => print('$id: $message');
}

enum CartState { open, closed }

/// A shopping cart.
class Cart extends Entity with Logging implements Priced {
  static const maxLines = 50;
  final List<Money> _lines = [];

  Cart();

  factory Cart.of(List<Money> items) {
    final cart = Cart();
    items.forEach(cart.add);
    return cart;
  }

  @mustCallSuper
  void add(Money price) {
    _lines.add(price);
    this._touch();
  }

  int count() => _lines.length;

  @override
  Money price() => _lines.fold(Money.zero, (sum, m) => sum.plus(m));

  void _touch() {
    id = count().toString();
    log('touched');
  }
}

/// Totals for carts.
extension CartTotals on Cart {
  Money doubled() => price().plus(price());
}
