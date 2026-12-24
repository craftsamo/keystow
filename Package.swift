// swift-tools-version:6.2
import PackageDescription

let package = Package(
  name: "keystow",
  platforms: [.macOS(.v26)],
  products: [
    .executable(name: "keystow", targets: ["keystow"])
  ],
  dependencies: [
    .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.8.0")
  ],
  targets: [
    // The item model and the store, shared with the shims and free of the command-line parser. Its `version.json`
    // holds keystow's version, which a release sets there, and becomes a constant of the module.
    .target(name: "KeystowCore", resources: [.embedInCode("version.json")]),
    // The commands, which take the store and the standard streams from their caller. `run` starts a command as a
    // launch does, with what the launch has for it.
    .target(
      name: "KeystowCLI",
      dependencies: [
        "KeystowCore",
        "KeystowLaunch",
        .product(name: "ArgumentParser", package: "swift-argument-parser"),
      ]
    ),
    // The launch of a wrapped command, apart from the command-line parser, so that it can become an executable of its
    // own (decision 0001).
    .target(name: "KeystowLaunch", dependencies: ["KeystowCore"]),
    // The executable: the command-line interface when started as `keystow`.
    .executableTarget(name: "keystow", dependencies: ["KeystowCLI", "KeystowCore", "KeystowLaunch"]),
    // Throwaway keychains for tests, which never reach a keychain of the user.
    .target(name: "KeystowTestSupport", dependencies: ["KeystowCore"], path: "Tests/KeystowTestSupport"),
    // The tests of the core carry the test vectors of the age format, which they read as files.
    .testTarget(
      name: "KeystowCoreTests", dependencies: ["KeystowCore", "KeystowTestSupport"], resources: [.copy("Vectors")]),
    .testTarget(name: "KeystowCLITests", dependencies: ["KeystowCLI", "KeystowCore", "KeystowTestSupport"]),
    .testTarget(
      name: "KeystowLaunchTests",
      dependencies: ["KeystowLaunch", "KeystowCore", "KeystowTestSupport", "keystow"]),
    .testTarget(name: "KeystowTestSupportTests", dependencies: ["KeystowTestSupport"]),
  ]
)
