use std::fmt;

/// Cents in one unit.
pub const CENTS_PER_UNIT: i64 = 100;
static mut ROUNDINGS: u32 = 0;

/// Something with a price.
pub trait Priced: fmt::Display {
    /// The price.
    fn price(&self) -> Money;

    fn is_free(&self) -> bool {
        self.price().cents() == 0
    }
}

/// An amount of money.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Money {
    amount: i64,
}

impl Money {
    pub fn new(amount: i64) -> Self {
        Money { amount }
    }

    pub fn cents(&self) -> i64 {
        self.amount
    }

    pub fn plus(self, other: Money) -> Money {
        Money::new(self.amount + other.amount)
    }

    fn rounded(self) -> Money {
        Self::new(round_cents(self.amount))
    }
}

impl fmt::Display for Money {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "{}", self.amount)
    }
}

pub fn format_cents(cents: i64) -> String {
    let units = round_cents(cents) / CENTS_PER_UNIT;
    format!("{}.{:02}", units, cents % CENTS_PER_UNIT)
}

fn round_cents(cents: i64) -> i64 {
    cents - cents % CENTS_PER_UNIT
}
