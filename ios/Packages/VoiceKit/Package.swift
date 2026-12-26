// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "VoiceKit",
  platforms: [.iOS(.v15)],
  products: [.library(name: "VoiceKit", targets: ["VoiceKit"])],
  targets: [
    .binaryTarget(name: "SherpaOnnxC", path: "Artifacts/sherpa-onnx.xcframework"),
    .binaryTarget(name: "onnxruntime", path: "Artifacts/onnxruntime.xcframework"),
    .target(
      name: "VoiceKit",
      dependencies: ["SherpaOnnxC", "onnxruntime"],
      path: "Sources",
      resources: [.copy("Model")],
      linkerSettings: [
        .linkedLibrary("c++"),
        .linkedFramework("Accelerate"),
        .linkedFramework("CoreML"),
        .linkedFramework("Foundation"),
        .linkedFramework("CoreFoundation"),
        .linkedFramework("Network"),
        .linkedFramework("AVFoundation"),
      ]
    ),
    .testTarget(
      name: "VoiceKitTests",
      dependencies: ["VoiceKit"],
      path: "Tests",
      resources: [.copy("test_wavs")]
    ),
  ],
  swiftLanguageVersions: [.v5]
)
