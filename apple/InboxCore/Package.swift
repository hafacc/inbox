// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "InboxCore",
  platforms: [.iOS(.v26), .macOS(.v26)],
  products: [
    .library(name: "InboxCore", targets: ["InboxCore"])
  ],
  dependencies: [
    // HTML parsing for mail cleaning, as Android's :core uses jsoup.
    .package(url: "https://github.com/scinfu/SwiftSoup.git", from: "2.14.0")
  ],
  targets: [
    // OpenPGP crypto: GopenPGP bound with gomobile (`PGP/`), built and released by
    // .github/workflows/pgp-release.yml.
    .binaryTarget(
      name: "InboxPGP",
      url: "https://github.com/hafacc/inbox/releases/download/pgp-cc1cdcb/InboxPGP.xcframework.zip",
      checksum: "dcd630a0c91812d42355c0fc37221a534929961ad0e4e7e45e8c601f033ba253"),
    .target(name: "InboxCore", dependencies: ["SwiftSoup", "InboxPGP"]),
    .testTarget(
      name: "InboxCoreTests",
      dependencies: ["InboxCore"],
      // links into the repo's shared/, whose files the build copies into the test bundle
      resources: [.copy("address"), .copy("testdata"), .copy("themes"), .copy("wordlists")]
    ),
  ]
)
