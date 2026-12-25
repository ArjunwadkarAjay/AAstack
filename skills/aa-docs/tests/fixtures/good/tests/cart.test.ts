import { describe, it, expect } from 'vitest';
import { Cart } from '../src/cart/cart';

describe('cart', () => {
  it('CART-001 adds a line', () => { expect(new Cart().add({ sku: 'a', qty: 1, price: 100 })).toBe(1); });
  it('keeps the subtotal', () => { const c = new Cart(); c.add({ sku: 'a', qty: 2, price: 100 }); expect(c.subtotal()).toBe(200); });
  it('rejects a quantity below one', () => { expect(() => new Cart().add({ sku: 'a', qty: 0, price: 1 })).toThrow(); });
});
