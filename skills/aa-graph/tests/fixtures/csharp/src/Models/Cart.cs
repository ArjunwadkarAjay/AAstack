using System.Collections.Generic;

namespace Shop.Models;

public interface IPriced
{
    Money Total();
}

public abstract class Entity
{
    public string Id { get; set; } = "";
}

/// <summary>A shopping cart.</summary>
public class Cart : Entity, IPriced
{
    public class Line
    {
        public string Sku = "";
        public int Qty;
        public Money Price;
    }

    public enum State { Open, Closed }

    private readonly List<Line> _lines = new List<Line>();

    public void Add(string sku, int qty, Money price)
    {
        _lines.Add(new Line { Sku = sku, Qty = qty, Price = price });
        this.Touch();
    }

    public int Count() => _lines.Count;

    public Money Total()
    {
        var sum = Money.Zero;
        foreach (var line in _lines) sum = sum.Plus(line.Price);
        return MoneyMath.Round(sum);
    }

    private void Touch() { Id = Count().ToString(); }
}
