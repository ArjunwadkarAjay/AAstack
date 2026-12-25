import { Cart } from '../src/cart/cart';

describe('Cart', () => {
  it('CART-001 adds one line per product', () => {
    const c = new Cart();
    c.add('apple', 120, 2);
    expect(c.subtotalCents()).toBe(240);
  });

  it('CART-002 rejects an unknown coupon without changing the total', () => {
    const c = new Cart();
    c.add('apple', 120);
    expect(c.applyDiscount('NOPE')).toBe(false);
    expect(c.subtotalCents()).toBe(120);
  });

  it('CART-003 keeps the subtotal in whole cents', () => {
    const c = new Cart();
    c.add('pear', 99, 3);
    c.applyDiscount('SAVE10');
    expect(Number.isInteger(c.subtotalCents())).toBe(true);
  });
});
