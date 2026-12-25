/** One product in the cart: what, how many, at what unit price (cents). */
export interface Line { sku: string; qty: number; price: number }

/** Holds the lines a shopper wants to buy. */
export class Cart {
  private lines: Line[] = [];
  /** Adds a line and returns the number of lines; rejects quantities below one. */
  add(line: Line): number { if (line.qty < 1) throw new Error('quantity'); this.lines.push(line); return this.lines.length; }
  subtotal(): number { return this.lines.reduce((s, l) => s + l.qty * l.price, 0); }
}
