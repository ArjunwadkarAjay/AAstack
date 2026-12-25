import * as money from './money';
import { Cart } from './cart';
import fs from 'node:fs';
export const TAX_RATE = 0.2;
export function computeTax(c: money.Cents) { return money.roundCents(c * TAX_RATE); }
export function quote(cart: Cart, couponCode?: string) {
  const sub = cart.subtotal();
  const discount = couponCode ? cart.applyCoupon(couponCode) : 0;
  const tax = computeTax(sub - discount);
  const total = sub - discount + tax;
  return { sub, discount, tax, total, label: money.formatCents(total) };
}
export function demo() { const c = new Cart(); c.add('a', 100); return quote(c); }
