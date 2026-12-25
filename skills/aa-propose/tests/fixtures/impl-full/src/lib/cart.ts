import { Cents, roundCents } from './money';
import { z } from 'zod';
import { findCoupon, InvalidCoupon } from './coupons';
export interface Line { sku: string; price: Cents; qty: number }
export abstract class Base { abstract size(): number; }
/** A shopping cart. */
export class Cart extends Base implements Iterable<Line> {
  private lines: Line[] = [];
  add(sku: string, price: Cents, qty = 1) { this.lines.push({ sku, price, qty }); return this.size(); }
  size() { return this.lines.length; }
  subtotal(): Cents { return roundCents(this.lines.reduce((s, l) => s + l.price * l.qty, 0)); }
  /** Discount for a coupon code; raises InvalidCoupon for unknown or expired codes. */
  applyCoupon(code: string, today = new Date().toISOString().slice(0, 10)): Cents {
    const coupon = findCoupon(code);
    if (!coupon || coupon.expires < today) throw new InvalidCoupon(code);
    const subtotal = this.subtotal();
    return Math.min(subtotal, roundCents(subtotal * coupon.rate));
  }
}
export const LineSchema = z.object({ sku: z.string() });
