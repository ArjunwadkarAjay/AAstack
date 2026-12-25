package com.shop.app

import com.shop.cart._
import io.circe.Json

object Main {
  def main(args: Array[String]): Unit = {
    val cart = new Cart()
    cart.add("a", 100)
    println(report(cart))
    println(Json.fromString(cart.name()))
  }

  def report(c: Cart): String = c.subtotal().toString
}
