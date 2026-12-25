mod cart;
mod money;

use crate::cart::Cart;
use crate::money::Priced;
use serde_json as json;

fn main() {
    let mut basket = Cart::new();
    let _ = basket.add("apple", 2, money::Money::new(150));
    let free = basket.is_free();
    let text = money::format_cents(checkout(&basket));
    let _ = json::to_string(&text);
    println!("{} {}", text, free);
}

/// Totals a cart.
fn checkout(basket: &Cart) -> i64 {
    report(basket.price().cents())
}

fn report(cents: i64) -> i64 {
    cents
}
