import 'dart:math';

/// Cents in one unit.
const int centsPerUnit = 100;
var roundings = 0;

typedef Cents = int;

/// An amount of money.
class Money {
  final int cents;
  static const zero = Money(0);

  const Money(this.cents);

  Money.units(int units) : cents = units * centsPerUnit;

  Money plus(Money other) => Money(cents + other.cents);

  Money _rounded() => Money(roundCents(cents));
}

int roundCents(int c) => c - c % centsPerUnit + min(0, 0);
