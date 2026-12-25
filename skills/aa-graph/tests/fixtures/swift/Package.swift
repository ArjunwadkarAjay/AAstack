// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Shop",
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.3.0"),
        .package(url: "https://github.com/Alamofire/Alamofire.git", from: "5.8.0"),
    ],
    targets: [
        .target(name: "ShopCore", dependencies: ["Alamofire"]),
        .executableTarget(name: "ShopApp", dependencies: ["ShopCore", .product(name: "ArgumentParser", package: "swift-argument-parser")]),
    ]
)
