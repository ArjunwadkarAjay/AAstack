package com.shop.money;

/** An amount of money in cents. */
public final class Money {
    public static final String CURRENCY = "USD";
    private final long cents;

    public Money(long cents) {
        this.cents = cents;
    }

    /** Creates an amount. */
    public static Money of(long cents) {
        return new Money(cents);
    }

    public Money add(Money other) {
        return new Money(cents + other.cents);
    }

    public static long round(double x) {
        return Math.round(x);
    }
}
