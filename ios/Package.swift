// swift-tools-version: 6.3
//
// This package exists so the printer logic in vw-ios/PhomemoKit can be unit-tested with
// `swift test` on a Mac. The iOS app itself is built from vw-ios.xcodeproj, which compiles
// the same PhomemoKit sources directly into the app.

import PackageDescription

let package = Package(
    name: "vw-ios",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "PhomemoKit", targets: ["PhomemoKit"]),
    ],
    targets: [
        .target(
            name: "PhomemoKit",
            path: "vw-ios/PhomemoKit"
        ),
        .testTarget(
            name: "PhomemoKitTests",
            dependencies: ["PhomemoKit"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
