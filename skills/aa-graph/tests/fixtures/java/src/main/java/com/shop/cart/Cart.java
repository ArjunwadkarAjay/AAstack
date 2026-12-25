package com.shop.cart;

import static com.shop.money.Money.round;

import com.google.common.collect.ImmutableList;
import com.shop.money.Money;
import java.util.ArrayList;
import java.util.List;

/** A shopping cart. */
public class Cart extends Base implements java.io.Serializable {
    public static final int MAX_LINES = 50;

    public enum Status { OPEN, PAID }

    public record Line(String sku, Money price) {}

    private final List<Line> lines = new ArrayList<>();
    private Status status = Status.OPEN;

    public Cart() {
        this.id = "cart";
    }

    /** Adds a line and returns the new size. */
    public int add(String sku, long cents) {
        lines.add(new Line(sku, Money.of(cents)));
        return size();
    }

    @Override
    public int size() {
        return lines.size();
    }

    public Money subtotal() {
        Money sum = Money.of(round(0.0));
        for (Line l : lines) {
            sum = sum.add(l.price());
        }
        return sum;
    }

    public List<Line> snapshot() {
        return ImmutableList.copyOf(lines);
    }

    int checked() {
        return size() <= MAX_LINES ? size() : -1;
    }
}
