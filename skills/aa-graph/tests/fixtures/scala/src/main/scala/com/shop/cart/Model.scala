package com.shop.cart

import com.shop.money.Money

/** Something with a size. */
trait Sizer {
  def size: Int
}

abstract class Base(val id: String) extends Sizer {
  def name(): String = id
}

case class Line(sku: String, price: Money)

sealed trait Status
case object Open extends Status
case object Paid extends Status
