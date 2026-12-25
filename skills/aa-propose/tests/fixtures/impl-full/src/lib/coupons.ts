/** A discount code: a rate between 0 and 1 and the last day it can be used. */
export interface Coupon { code: string; rate: number; expires: string }

/** Raised when a coupon code is unknown or expired. */
export class InvalidCoupon extends Error {}

/** The coupons customers can use. */
export const COUPONS: Coupon[] = [
  { code: 'SAVE10', rate: 0.1, expires: '2099-12-31' },
  { code: 'OLD5', rate: 0.05, expires: '2000-01-01' },
];

/** Find a coupon by code, ignoring case and surrounding spaces; undefined when there is none. */
export function findCoupon(code: string): Coupon | undefined {
  const wanted = code.trim().toUpperCase();
  return COUPONS.find((c) => c.code === wanted);
}
