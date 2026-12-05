// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "Still", platforms: [.macOS(.v14), .iOS(.v17)], products: [.executable(name: "Still", targets: ["Still"])], targets: [
 .target(name: "NoiseDSP", publicHeadersPath: "include", cxxSettings: [.unsafeFlags(["-std=c++17"])]),
 .executableTarget(name: "Still", dependencies: ["NoiseDSP"], linkerSettings: [.linkedFramework("AVFoundation"), .linkedFramework("MediaPlayer"), .linkedFramework("AppIntents")])
], cLanguageStandard: .c11, cxxLanguageStandard: .cxx17)
