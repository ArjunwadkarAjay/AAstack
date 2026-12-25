package com.shop.cart

import com.shop.money.Money
import com.shop.money.roundCents
import kotlinx.coroutines.runBlocking

/** A shopping cart. */
class Cart : Base("cart") {
    private val lines = mutableListOf<Line>()
    var status = Status.OPEN

    enum class Status { OPEN, PAID }

    /** Adds a line and returns the new size. */
    fun add(sku: String, price: Long): Int {
        lines.add(Line(sku, price))
        return size()
    }

    override fun size(): Int = lines.size

    fun subtotal(): Money = Money(roundCents(lines.sumOf { it.price }.toDouble()))

    internal fun checkout() = runBlocking { subtotal() }

    companion object {
        const val MAX_LINES = 50
        fun empty(): Cart = Cart()
    }
}
