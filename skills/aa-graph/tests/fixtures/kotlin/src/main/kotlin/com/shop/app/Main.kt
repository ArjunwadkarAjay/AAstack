package com.shop.app

import com.shop.cart.*
import com.shop.money.Formatter as Fmt
import okhttp3.OkHttpClient

val VERSION = "1.0"
var runs = 0

fun main() {
    val cart = Cart.empty()
    cart.add("a", 100)
    println(Fmt.format(cart.subtotal()))
    val client = OkHttpClient()
    report(cart)
}

private fun report(c: Cart): Int = c.size()
