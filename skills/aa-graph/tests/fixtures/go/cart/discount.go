package cart

import "example.com/shop/money"

// Discount applies a rate to the cart subtotal.
func Discount(c *Cart, rate float64) money.Cents {
	if !eligible(c) {
		return 0
	}
	return money.Round(float64(c.Subtotal()) * rate)
}

func eligible(c *Cart) bool { return c.Size() > 0 && c.Size() <= MaxLines }
