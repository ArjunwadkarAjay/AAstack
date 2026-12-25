using System;

namespace Shop.Services
{
    /// <summary>Changes a price.</summary>
    public delegate decimal PriceFilter(decimal price);

    public record TaxRule(string Code, decimal Rate);

    internal static class TaxRates
    {
        public static decimal For(string code) => code == "EU" ? 0.2m : 0.0m;

        public static TaxRule Default() => new TaxRule("EU", For("EU"));
    }
}
