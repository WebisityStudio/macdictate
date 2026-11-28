// swift-tools-version: 5.10
import PackageDescription
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let ortInclude = ProcessInfo.processInfo.environment["ORT_INCLUDE_DIR"]
    ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".nuget/packages/microsoft.ml.onnxruntime/1.32.0/build/native/include").path
let package = Package(
    name: "MacDictate",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "MacDictate", targets: ["MacDictate"]), .library(name: "MacDictateCore", targets: ["MacDictateCore"])],
    targets: [
        .target(name: "CORTBridge", cSettings: [.unsafeFlags(["-I", ortInclude])],
                linkerSettings: [.unsafeFlags(["-L", root + "/.runtime", "-lonnxruntime", "-Xlinker", "-rpath", "-Xlinker", root + "/.runtime", "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .target(name: "MacDictateCore", dependencies: ["CORTBridge"]),
        .executableTarget(name: "MacDictate", dependencies: ["MacDictateCore"]),
        .testTarget(name: "MacDictateTests", dependencies: ["MacDictateCore"])
    ])
