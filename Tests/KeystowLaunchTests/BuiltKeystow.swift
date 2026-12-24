import Foundation
import KeystowCore
import KeystowTestSupport

/// What a started process ended with.
struct ProcessOutcome {
  /// The exit status.
  let status: Int32
  /// What it wrote to standard output.
  let output: String
  /// What it wrote to standard error.
  let error: String
}

/// The built `keystow`, which tests start only through ``LaunchSandbox/start(_:_:workingDirectory:input:)``, apart from
/// the user's files.
enum BuiltKeystow {
  /// The extension of the test bundle that SwiftPM builds.
  private static let bundleExtension = "xctest"

  /// The executable. SwiftPM builds it into the directory that holds the test bundle, wherever the toolchain puts
  /// that directory, so it is found from where this test binary lies.
  static let path: String = {
    var info = Dl_info()
    guard dladdr(#dsohandle, &info) != 0, let binary = info.dli_fname else {
      preconditionFailure("the test binary cannot find where it lies")
    }
    var url = URL(fileURLWithPath: String(cString: binary))
    while url.pathExtension != bundleExtension, url.path != "/" { url.deleteLastPathComponent() }
    return url.deletingLastPathComponent().appendingPathComponent("keystow").path
  }()
}

extension LaunchSandbox {
  /// The mark of a directory that test support made under the temporary directory.
  private static let throwawayMark = "/keystow-test-"

  /// The whole environment of a process started in the sandbox: these five variables and nothing else, each inside
  /// the sandbox. keystow finds its configuration and data through `HOME` and the XDG variables, and Foundation takes
  /// the home directory, and with it the login keychain's path, from `CFFIXED_USER_HOME`. So such a process finds no
  /// configuration, store or login keychain of the user, even if its store were locked.
  var processEnvironment: [String: String] {
    [
      "PATH": "\(shims):\(bin)", "HOME": home, "CFFIXED_USER_HOME": home, "XDG_CONFIG_HOME": home + "/.config",
      "XDG_DATA_HOME": home + "/.local/share",
    ]
  }

  /// Makes `name` a wrapped command: its link in ``shims`` points at the built `keystow`, and its real command in
  /// ``bin`` is the shell script `script`, or a file of `contents` when that is given instead.
  func installBuilt(_ name: String, script: String? = nil, contents: Data? = nil) throws {
    let body = contents ?? Data(("#!/bin/sh\n" + (script ?? "") + "\n").utf8)
    FileManager.default.createFile(atPath: bin + "/" + name, contents: body, attributes: [.posixPermissions: 0o755])
    try linkBuilt(name)
  }

  /// Makes the link `name` in ``shims`` that points at the built `keystow`, with no real command behind it.
  func linkBuilt(_ name: String) throws {
    try FileManager.default.createSymbolicLink(atPath: shims + "/" + name, withDestinationPath: BuiltKeystow.path)
  }

  /// Starts the file at `path`, which lies in the sandbox, with `arguments` and `input` on its standard input, and
  /// waits for it. The process gets ``processEnvironment``, with `searchPath` as its `PATH` when one is given, and
  /// nothing else. The call traps before it starts anything unless the sandbox is a throwaway directory, the file and
  /// every variable lie inside it, and the store that its configuration names is a throwaway one.
  func start(
    _ path: String, _ arguments: [String] = [], workingDirectory: String? = nil, input: String = "",
    searchPath: String? = nil
  ) throws -> ProcessOutcome {
    let inside = directory + "/"
    precondition(directory.contains(Self.throwawayMark), "a sandbox is a throwaway directory")
    precondition(path.hasPrefix(inside), "only a file of the sandbox is started")
    var environment = processEnvironment
    if let searchPath { environment["PATH"] = searchPath }
    for (name, value) in environment {
      precondition(value.split(separator: ":").allSatisfy { $0.hasPrefix(inside) }, "\(name) leaves the sandbox")
    }
    precondition(namesNoStoreOfTheUser, "the configuration names a store that is no throwaway one")

    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    process.environment = environment
    process.currentDirectoryURL = URL(fileURLWithPath: workingDirectory ?? repo)
    let (standardInput, output, error) = (Pipe(), Pipe(), Pipe())
    process.standardInput = standardInput
    process.standardOutput = output
    process.standardError = error
    try process.run()
    standardInput.fileHandleForWriting.write(Data(input.utf8))
    try standardInput.fileHandleForWriting.close()
    // What these processes write is far smaller than a pipe holds, so reading one pipe after the other cannot stall.
    let written = output.fileHandleForReading.readDataToEndOfFile()
    let complained = error.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return ProcessOutcome(
      status: process.terminationStatus, output: String(decoding: written, as: UTF8.self),
      error: String(decoding: complained, as: UTF8.self))
  }

  /// Whether the store that a process started here would open is a throwaway one: the store a test store made under
  /// the temporary directory, or the default one under the sandbox's home. A configuration that cannot be read opens
  /// no store at all.
  private var namesNoStoreOfTheUser: Bool {
    let directories = Directories(environment: Environment(processEnvironment), accountHome: { self.home })
    guard let store = (try? Configuration.read(directories))?.store else { return true }
    let temporary = FileManager.default.temporaryDirectory.path
    return store.hasPrefix(temporary) && store.contains(Self.throwawayMark)
  }
}
