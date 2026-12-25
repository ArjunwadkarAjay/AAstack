package main

import (
	"fmt"

	c "example.com/shop/cart"
	"example.com/shop/money"
)

func main() {
	cart := c.New()
	cart.Add("a", money.Cents(100))
	fmt.Println(c.Discount(cart, 0.1), money.Money{Amount: 1})
}
