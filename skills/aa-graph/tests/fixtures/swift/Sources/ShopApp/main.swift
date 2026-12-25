import ArgumentParser
import ShopCore

/// Builds a cart and prints its total.
func checkout() -> Int {
    let cart = Cart()
    try? cart.add("apple", Money(cents: 150))
    return report(cart)
}

func report(_ cart: Cart) -> Int {
    return cart.price().value()
}

print(checkout())
