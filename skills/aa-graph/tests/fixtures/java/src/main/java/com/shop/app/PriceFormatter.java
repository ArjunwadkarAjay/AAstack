package com.shop.app;

import com.shop.money.Money;

class PriceFormatter {
    String format(Money m) {
        return m.toString() + " " + Money.CURRENCY;
    }
}
