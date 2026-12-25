/** Smallest currency unit. */
export type Cents = number;
export const CURRENCY = 'USD';
let counter = 0;
/** Round to whole cents. */
export function roundCents(x: number): Cents { return Math.round(x); }
export const formatCents = (c: Cents) => CURRENCY + ' ' + (roundCents(c) / 100).toFixed(2);
