import Foundation
import Alamofire

public enum CartError: Error {
    case full
}

open class Entity {
    public var id = ""
}

/// A shopping cart.
public final class Cart: Entity, Priced {
    public struct Line {
        public let sku: String
        public let price: Money
    }

    public static let maxLines = 50
    private var lines: [Line] = []
    public var label: String { "cart" }

    public func add(_ sku: String, _ price: Money) throws {
        if count() >= Cart.maxLines { throw CartError.full }
        lines.append(Line(sku: sku, price: price))
        self.touch()
    }

    public func count() -> Int {
        return lines.count
    }

    public func price() -> Money {
        return lines.reduce(Money.zero) { $0.plus($1.price) }
    }

    private func touch() {
        id = String(count())
    }
}

extension Cart: CustomStringConvertible {
    public var description: String { label }

    public func upload() {
        AF.request("https://example.com/cart")
        self.touch()
    }
}
