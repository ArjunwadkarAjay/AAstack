# frozen_string_literal: true

require 'json'
require 'active_support/core_ext/object/blank'
require_relative 'money'
require_relative 'discountable'

module Shop
  class Base
    def touch
      @updated = true
    end
  end

  # A shopping cart.
  class Cart < Base
    include Discountable

    MAX_LINES = 50

    def initialize
      @lines = []
    end

    def add(sku, price)
      @lines << [sku, price]
      touch()
      self.count
    end

    def count
      @lines.size
    end

    def total
      @lines.reduce(Money.new(0)) { |sum, (_, price)| sum.plus(price) }
    end

    def to_json(*args)
      { lines: @lines.size, total: total.cents }.to_json(*args)
    end
  end
end
