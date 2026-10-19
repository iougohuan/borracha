// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Borracha",
    defaultLocalization: "pt",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Borracha", targets: ["Borracha"]),
        .executable(name: "borracha-mcp", targets: ["borracha-mcp"]),
        .library(name: "BorrachaCore", targets: ["BorrachaCore"]),
    ],
    targets: [
        // Tudo que toca no disco mora aqui, sem SwiftUI, para ser testável.
        .target(name: "BorrachaCore"),
        .executableTarget(
            name: "Borracha",
            dependencies: ["BorrachaCore", "BorderBeamKit"]
        ),
        // Borda animada (border-beam, de libraries.dev, MIT), trazida para o projeto
        // para ganhar a paleta "borracha". O SwiftPM compila o shader em default.metallib.
        .target(
            name: "BorderBeamKit",
            exclude: ["LICENSE"],
            resources: [.copy("Resources/beam-spec.json"), .process("BeamShaders.metal")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Servidor MCP que expõe as varreduras para a IA (somente leitura).
        .executableTarget(
            name: "borracha-mcp",
            dependencies: ["BorrachaCore"]
        ),
        .testTarget(
            name: "BorrachaCoreTests",
            dependencies: ["BorrachaCore"]
        ),
    ]
)
