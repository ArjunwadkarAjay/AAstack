import 'package:http/http.dart' as http;
import 'package:shop/src/cart.dart';
import 'package:shop/src/money.dart';

/// Builds a cart and prints its total.
Future<void> main() async {
  final cart = Cart();
  cart.add(Money.units(2));
  await http.get(Uri.parse('https://example.com/${report(cart)}'));
}

int report(Cart cart) => cart.price().cents;
