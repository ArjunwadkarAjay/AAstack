package com.shop.app;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.shop.cart.*;

public class Main {
    public static void main(String[] args) throws Exception {
        Cart cart = new Cart();
        cart.add("a", 100);
        PriceFormatter fmt = new PriceFormatter();
        System.out.println(fmt.format(cart.subtotal()));
        System.out.println(new ObjectMapper().writeValueAsString(cart));
    }
}
