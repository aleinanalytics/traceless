// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Traceless",
    platforms: [.macOS(.v14)],
    targets: [
        // Motor: buscar, decidir y borrar. Sin interfaz, para poder probarlo solo.
        .target(name: "Motor"),
        .executableTarget(name: "Traceless", dependencies: ["Motor"]),
        // Las Command Line Tools no traen XCTest, por eso las pruebas son un ejecutable comun.
        .executableTarget(name: "Pruebas", dependencies: ["Motor"]),
    ]
)
