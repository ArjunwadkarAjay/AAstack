# frozen_string_literal: true

# Adds percentage discounts.
module Discountable
  def discount(percent)
    total_cents * percent / 100
  end
end
