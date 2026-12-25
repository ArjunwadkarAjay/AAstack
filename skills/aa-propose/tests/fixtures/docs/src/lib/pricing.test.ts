import { describe, expect, it } from 'vitest';
import { Cart } from './cart';
import { quote } from './pricing';

// CART-001: the quote adds tax to the subtotal.
describe('quote', () => {
  it('labels the total', () => {
    const cart = new Cart();
    cart.add({ sku: 'a', qty: 1, price: 1000 });
    expect(quote(cart).label).toBe('$11.80');
  });
});
