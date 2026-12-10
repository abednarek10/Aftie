// swift-tools-version:5.10
// AftieKit: code shared by the app, the widget and (later) the share extension.
// See docs/architecture/ARCHITECTURE.md §1.2.
//
//   AftieCore    Foundation only. No SwiftData, no UIKit, no Supabase SDK.
//   AftieIngest  Ingestion pipeline: candidates, dedupe, resolver, confidence, photo clustering,
//                calendar classifier and the bundled venue gazetteer (M5, M8).
//   AftieDesign  SwiftUI design system: tokens, type scale, components, motion, haptics.
//
// macOS is listed only so `swift test` runs on the CI host without booting a simulator.
import PackageDescription

let package = Package(
    name: "AftieKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "AftieCore", targets: ["AftieCore"]),
        .library(name: "AftieIngest", targets: ["AftieIngest"]),
        .library(name: "AftieDesign", targets: ["AftieDesign"]),
    ],
    targets: [
        .target(name: "AftieCore"),
        .target(name: "AftieIngest", dependencies: ["AftieCore"], resources: [.copy("Gazetteer/venues.tsv")]),
        .target(name: "AftieDesign", dependencies: ["AftieCore"]),
        .testTarget(name: "AftieCoreTests", dependencies: ["AftieCore"]),
        .testTarget(name: "AftieIngestTests", dependencies: ["AftieIngest", "AftieCore"]),
        .testTarget(name: "AftieDesignTests", dependencies: ["AftieDesign"]),
    ]
)
