# frozen_string_literal: true

module Shop
  # An amount of money in cents.
  class Money
    SCALE = 100

    attr_reader :cents

    def initialize(cents)
      @cents = cents
    end

    # Money from whole units.
    def self.of(units)
      new(units * SCALE)
    end

    def plus(other)
      Money.new(cents + other.cents)
    end

    private def clamp(value)
      value.negative? ? 0 : value
    end

    private

    def round_half(value)
      (value * 2).round / 2
    end
  end
end
