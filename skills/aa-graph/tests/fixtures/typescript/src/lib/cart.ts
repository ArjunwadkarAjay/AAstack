import { Cents, roundCents } from './money';
import { z } from 'zod';
export interface Line { sku: string; price: Cents; qty: number }
export abstract class Base { abstract size(): number; }
/** A shopping cart. */
export class Cart extends Base implements Iterable<Line> {
  private lines: Line[] = [];
  add(sku: string, price: Cents, qty = 1) { this.lines.push({ sku, price, qty }); return this.size(); }
  size() { return this.lines.length; }
  subtotal(): Cents { return roundCents(this.lines.reduce((s, l) => s + l.price * l.qty, 0)); }
}
export const LineSchema = z.object({ sku: z.string() });
