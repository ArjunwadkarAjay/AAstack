import { quote } from '../lib/pricing';
import { Cart } from '../lib/cart';
function Row({ label }: { label: string }) { return <li>{label}</li>; }
export default function Summary({ cart }: { cart: Cart }) {
  const q = quote(cart);
  return <ul><Row label={q.label} /></ul>;
}
