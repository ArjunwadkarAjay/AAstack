package cart

import (
	"fmt"

	"example.com/shop/money"
	"github.com/google/uuid"
)

// MaxLines limits the number of lines in a cart.
const MaxLines = 50

// Sizer reports a size.
type Sizer interface {
	fmt.Stringer
	Size() int
}

type Base struct {
	ID string
}

func (b *Base) Name() string { return b.ID }

// Line is one cart line.
type Line struct {
	SKU   string
	Price money.Cents
	Qty   int
}

// Cart is a shopping cart.
type Cart struct {
	Base
	lines []Line
}

// New makes an empty cart.
func New() *Cart {
	return &Cart{Base: Base{ID: uuid.NewString()}}
}

// Add appends a line and returns the new size.
func (c *Cart) Add(sku string, price money.Cents) int {
	c.lines = append(c.lines, Line{SKU: sku, Price: price, Qty: 1})
	return c.Size()
}

func (c *Cart) Size() int { return len(c.lines) }

func (c *Cart) Subtotal() money.Cents {
	var sum float64
	for _, l := range c.lines {
		sum += float64(l.Price) * float64(l.Qty)
	}
	return money.Round(sum)
}

func (c *Cart) String() string { return fmt.Sprintf("cart %s", c.Name()) }
