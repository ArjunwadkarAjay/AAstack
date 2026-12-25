/** One product and quantity in a cart. */
export interface Line { sku: string; priceCents: number; qty: number }

/** A shopping cart that keeps its subtotal in whole cents. */
export class Cart {
  private lines: Line[] = [];
  private discountPercent = 0;

  /** Adds one line for the product (CART-001). */
  add(sku: string, priceCents: number, qty = 1): void {
    this.lines.push({ sku, priceCents, qty });
  }

  /** Applies a coupon code; an unknown code changes nothing (CART-002). */
  applyDiscount(code: string): boolean {
    if (code !== 'SAVE10') return false;
    this.discountPercent = 10;
    return true;
  }

  /** The subtotal in whole cents, after the discount (CART-003). */
  subtotalCents(): number {
    const gross = this.lines.reduce((sum, l) => sum + l.priceCents * l.qty, 0);
    return Math.round(gross * (100 - this.discountPercent) / 100);
  }
}
