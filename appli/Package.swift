// swift-tools-version: 6.0
// IM-1 Convert : l'appli Mac qui prépare les fichiers pour l'IM-1. Construire l'appli : appli/construire.sh
import PackageDescription

let package = Package(
    name: "IM1Convert",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "ConvertCoeur"),                                       // moteur, état, vues
        .executableTarget(name: "IM1Convert", dependencies: ["ConvertCoeur"]), // seulement le démarrage
        .testTarget(name: "ConvertCoeurTests", dependencies: ["ConvertCoeur"]),
    ]
)
