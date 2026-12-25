using System;

namespace Shop.Models;

/// <summary>An amount of money in cents.</summary>
public readonly struct Money : IEquatable<Money>
{
    public const int Scale = 100;
    public static readonly Money Zero = new Money(0);
    private readonly long _cents;

    public Money(long cents) { _cents = cents; }

    public long Cents => _cents;

    public Money Plus(Money other) => new Money(_cents + other.Cents);

    public bool Equals(Money other) => _cents == other.Cents;
}

public static class MoneyMath
{
    /// <summary>Rounds down to whole units.</summary>
    public static Money Round(Money m) => new Money(Clamp(m.Cents / Money.Scale * Money.Scale));

    internal static long Clamp(long cents) => Math.Max(0, cents);
}
