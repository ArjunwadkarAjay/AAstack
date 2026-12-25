-- | Prices and taxes.
module Shop.Pricing (Cents, taxRate, withTax, roundCents) where

-- | Money in cents.
type Cents = Int

taxRate = 20

-- | Round a fractional amount to cents.
roundCents :: Double -> Cents
roundCents = round

withTax :: Cents -> Cents
withTax c = c + roundCents (fromIntegral (c * taxRate) / 100)
