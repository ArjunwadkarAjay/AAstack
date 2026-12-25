import { Cart } from '../cart/cart';
/** Prices a cart: subtotal plus tax at the given rate. */
export function quote(cart: Cart, taxRate: number) { const sub = cart.subtotal(); return { sub, tax: sub * taxRate, total: sub * (1 + taxRate) }; }
export function placeOrder(cart: Cart, express = false) { if (cart.subtotal() <= 0) throw new Error('empty cart'); return { id: 'o-1', express }; }
