import * as money from './money';
import { Cart } from './cart';
import fs from 'node:fs';
export const TAX_RATE = 0.2;
export function computeTax(c: money.Cents) { return money.roundCents(c * TAX_RATE); }
export function quote(cart: Cart) {
  const sub = cart.subtotal();
  const tax = computeTax(sub);
  return { sub, tax, total: sub + tax, label: money.formatCents(sub + tax) };
}
export function demo() { const c = new Cart(); c.add('a', 100); return quote(c); }
