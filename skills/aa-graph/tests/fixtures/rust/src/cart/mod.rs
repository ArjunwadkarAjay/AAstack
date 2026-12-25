pub mod line;

use self::line::Line;
use crate::money::{Money, Priced};
use std::collections::HashMap;
use std::fmt;

/// Maximum lines in a cart.
pub const MAX_LINES: usize = 50;

pub type Sku = String;

/// A shopping cart.
pub struct Cart {
    lines: Vec<Line>,
    pub index: HashMap<Sku, usize>,
}

pub enum CartError {
    Full,
}

impl Cart {
    pub fn new() -> Cart {
        Cart { lines: Vec::new(), index: HashMap::new() }
    }

    pub fn add(&mut self, sku: &str, qty: u32, price: Money) -> Result<(), CartError> {
        if self.lines.len() >= MAX_LINES {
            return Err(CartError::Full);
        }
        self.lines.push(Line::new(sku, qty, price));
        Ok(())
    }

    pub fn subtotal(&self) -> Money {
        self.lines.iter().fold(Money::new(0), |acc, l| acc.plus(l.total()))
    }
}

impl Priced for Cart {
    fn price(&self) -> Money {
        self.subtotal()
    }
}

impl fmt::Display for Cart {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "cart")
    }
}
