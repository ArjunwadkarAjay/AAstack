package com.shop.money

/** An amount of money in cents. */
case class Money(cents: Long) {
  def plus(other: Money): Money = Money(cents + other.cents)
}

object Money {
  val Currency = "USD"

  /** Builds an amount from a double, rounding to cents. */
  def of(x: Double): Money = new Money(round(x))

  private def round(x: Double): Long = math.round(x)
}
