// Package money holds currency helpers.
package money

import "math"

// Cents is the smallest currency unit.
type Cents int64

// Currency is the ISO code used everywhere.
const Currency = "USD"

var rounding = 0

// Money is an amount in a currency.
type Money struct {
	Amount Cents
	code   string
}

// Round rounds to whole cents.
func Round(x float64) Cents {
	return Cents(math.Round(x))
}

func (m Money) String() string {
	return format(m.Amount)
}

func format(c Cents) string {
	return Currency
}
