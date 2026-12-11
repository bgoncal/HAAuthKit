// swift-tools-version:5.9
import PackageDescription

// Signing in to Home Assistant and staying signed in, with no dependency on the app or on any
// third-party package, so any project can add it as is.
//
// - `HAAuthKit`: the login URL, the token endpoint (exchange, refresh, revoke), token storage
//   and a token manager that hands out a valid access token. Foundation only, every platform.
// - `HAAuthKitUI`: the login page in a web view, for the platforms that have WebKit.
//
// See README.md for how to use it.
let package = Package(
    name: "HAAuthKit",
    platforms: [
        .iOS(.v16),
        .macOS(.v13),
        .tvOS(.v16),
        .watchOS(.v9),
        .visionOS(.v1),
    ],
    products: [
        .library(name: "HAAuthKit", targets: ["HAAuthKit"]),
        .library(name: "HAAuthKitUI", targets: ["HAAuthKitUI"]),
    ],
    targets: [
        .target(name: "HAAuthKit"),
        .target(name: "HAAuthKitUI", dependencies: ["HAAuthKit"]),
        // Fixtures both test targets use; not a product.
        .target(name: "HAAuthKitTestSupport", path: "Tests/HAAuthKitTestSupport"),
        .testTarget(name: "HAAuthKitTests", dependencies: ["HAAuthKit", "HAAuthKitTestSupport"]),
        .testTarget(name: "HAAuthKitUITests", dependencies: ["HAAuthKitUI", "HAAuthKitTestSupport"]),
    ]
)
