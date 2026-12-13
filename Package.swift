// swift-tools-version:5.10
// Vigie — enregistreur multipiste à déclenchement rapide, app macOS native (SwiftUI).
import PackageDescription

let package = Package(
    name: "Vigie",
    platforms: [.macOS(.v13)],
    targets: [
        // Fil temps réel en C : rendu AUHAL, crêtes, tampon circulaire sans verrou.
        .target(name: "VInputC", path: "Sources/VInputC",
                linkerSettings: [.linkedFramework("AudioToolbox")]),
        .executableTarget(name: "Vigie", dependencies: ["VInputC"], path: "Sources/Vigie"),
    ]
)
