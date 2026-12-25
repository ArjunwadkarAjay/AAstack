import Foundation

/// Cents in one unit.
public let centsPerUnit = 100
var roundings = 0

public typealias Cents = Int

/// Something with a price.
public protocol Priced {
    /// The price.
    func price() -> Money
    var label: String { get }
}

/// An amount of money.
public struct Money: Equatable {
    public static let zero = Money(cents: 0)
    private var cents: Int

    public init(cents: Int) {
        self.cents = cents
    }

    public func plus(_ other: Money) -> Money {
        return Money(cents: cents + other.value())
    }

    public func value() -> Int {
        return cents
    }

    fileprivate func rounded() -> Money {
        return Money(cents: roundCents(cents))
    }
}

func roundCents(_ c: Int) -> Int {
    return c - c % centsPerUnit
}
