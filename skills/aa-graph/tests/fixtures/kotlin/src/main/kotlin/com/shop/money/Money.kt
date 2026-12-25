package com.shop.money

import kotlin.math.roundToLong

typealias Cents = Long

const val CURRENCY = "USD"

/** Rounds to whole cents. */
fun roundCents(x: Double): Cents = x.roundToLong()

/** An amount of money. */
data class Money(val cents: Cents) {
    operator fun plus(other: Money): Money = Money(cents + other.cents)
}

object Formatter {
    fun format(m: Money): String = "${m.cents} $CURRENCY"
}
