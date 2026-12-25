package com.shop.cart

import com.shop.money.Cents

/** Something with a size. */
interface Sizer {
    fun size(): Int
}

abstract class Base(val id: String) : Sizer {
    fun name(): String = id
}

data class Line(val sku: String, val price: Cents, private val qty: Int = 1)
