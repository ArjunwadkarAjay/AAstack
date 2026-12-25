use crate::money::Money;

/// One line of a cart.
#[derive(Debug, Clone)]
pub struct Line {
    pub sku: String,
    pub qty: u32,
    price: Money,
}

impl Line {
    pub fn new(sku: &str, qty: u32, price: Money) -> Line {
        Line { sku: sku.to_string(), qty, price }
    }

    pub fn total(&self) -> Money {
        Money::new(self.price.cents() * self.qty as i64)
    }
}
