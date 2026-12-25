-- | A shopping cart.
module Shop.Cart where

import qualified Data.Map as M
import Data.Aeson (ToJSON)
import Shop.Pricing (Cents, withTax)

-- | One line of the cart.
data Line = Line { sku :: String, price :: Cents }

newtype Cart = Cart (M.Map String Line)

-- | Things that have a total.
class Priced a where
  total :: a -> Cents

instance Priced Cart where
  total (Cart m) = sum (map price (M.elems m))

empty :: Cart
empty = Cart M.empty

add :: Line -> Cart -> Cart
add l (Cart m) = Cart (M.insert (sku l) l m)

checkout :: Cart -> Cents
checkout c = withTax (total c)
