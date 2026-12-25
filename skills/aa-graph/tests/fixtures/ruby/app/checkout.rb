# frozen_string_literal: true

require_relative '../lib/shop/cart'
require 'money'

TAX_RATE = 0.2

# Builds and prices a cart.
def checkout
  cart = Shop::Cart.new
  cart.add('apple', Shop::Money.of(2))
  report(cart)
end

def report(cart)
  Money.default_currency = 'EUR'
  cart.total.cents * (1 + TAX_RATE)
end
