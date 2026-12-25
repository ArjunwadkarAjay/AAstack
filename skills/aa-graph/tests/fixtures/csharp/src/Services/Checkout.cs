using System;
using Newtonsoft.Json;
using Serilog;
using Shop.Models;
using Mm = Shop.Models.MoneyMath;
using Json = Newtonsoft.Json.JsonConvert;

namespace Shop.Services;

public sealed class Checkout
{
    private readonly Cart _cart = new Cart();

    public string Run()
    {
        _cart.Add("apple", 2, new Money(150));
        var total = Mm.Round(_cart.Total());
        var rate = TaxRates.For("EU");
        Log.Information("total {Total} at {Rate}", total.Cents, rate);
        return Json.SerializeObject(total);
    }
}
