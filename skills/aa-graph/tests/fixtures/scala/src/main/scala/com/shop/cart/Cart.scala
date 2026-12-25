package com.shop.cart

import cats.effect.IO
import com.shop.money.{Money => M}

/** A shopping cart. */
class Cart extends Base("cart") {
  val MaxLines = 50
  private var lines: List[Line] = Nil
  var status: Status = Open

  /** Adds a line and returns the new size. */
  def add(sku: String, cents: Long): Int = {
    lines = Line(sku, M.of(cents.toDouble)) :: lines
    size
  }

  def size: Int = lines.length

  def subtotal(): M = lines.foldLeft(M(0))((acc, l) => acc.plus(l.price))

  def load(): IO[Int] = IO.pure(count())

  private def count(): Int = lines.length
}
