import Foundation
import KeystowCore
import KeystowTestSupport

/// The git of the developer tools, run in a throwaway directory with an environment of its own: no configuration of the
/// user or of the system, no hooks and no templates, a throwaway home, names for the author and the committer, and the
/// system's `PATH`.
struct ThrowawayGit {
  /// A run of git that ended with a status other than 0.
  struct Failed: Error {
    let arguments: [String]
    let output: String
  }

  private static let developerDirectoryTool = "/usr/bin/xcode-select"

  /// Where git lies in the developer directory.
  private static let gitInDeveloperDirectory = "/usr/bin/git"

  /// The git of the developer tools, which `xcode-select -p` names; nil when the Mac has none. `/usr/bin/git` is
  /// a shim that opens a dialog offering to install the tools when they are missing, so it is never started.
  private static let executable: String? = {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: developerDirectoryTool)
    process.arguments = ["-p"]
    let output = Pipe()
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return nil }
    let written = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { return nil }
    let directory = String(decoding: written, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    let git = directory + gitInDeveloperDirectory
    return FileManager.default.isExecutableFile(atPath: git) ? git : nil
  }()

  /// Whether the Mac has the developer tools, and so a git that can be started.
  static let toolsAreInstalled = executable != nil

  /// Whether this git has `git worktree add --relative-paths`.
  static let supportsRelativePaths: Bool = {
    guard toolsAreInstalled else { return false }
    // `-h` shows the usage, and git sets up the repository first for a command that works in one.
    let usage = try? withTemporaryDirectory { directory -> String in
      let git = ThrowawayGit(base: directory.path)
      try git.run(["init", "--quiet", directory.path + "/probe"])
      return try git.launch(["-C", directory.path + "/probe", "worktree", "add", "-h"]).output
    }
    return usage?.contains("relative-paths") == true
  }()

  /// The throwaway directory that git runs in and that holds what a test makes. Every link in it is resolved.
  let base: String

  /// The empty directory that git takes its templates from, so that a repository gets no hooks.
  private var templates: String { base + "/templates" }

  private var environment: [String: String] {
    let name = "keystow-test"
    let address = "keystow-test@example.invalid"
    return [
      "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_SYSTEM": "/dev/null", "GIT_AUTHOR_NAME": name,
      "GIT_AUTHOR_EMAIL": address, "GIT_COMMITTER_NAME": name, "GIT_COMMITTER_EMAIL": address,
      "GIT_TEMPLATE_DIR": templates, "GIT_CONFIG_COUNT": "1", "GIT_CONFIG_KEY_0": "core.hooksPath",
      "GIT_CONFIG_VALUE_0": "/dev/null", "GIT_TERMINAL_PROMPT": "0", "HOME": base + "/home",
      "PATH": "/usr/bin:/bin",
    ]
  }

  /// Runs git with `arguments` and returns its status and what it wrote to standard output and standard error.
  func launch(_ arguments: [String]) throws -> (status: Int32, output: String) {
    guard let executable = Self.executable else { throw Failed(arguments: arguments, output: "no developer tools") }
    try FileManager.default.createDirectory(atPath: templates, withIntermediateDirectories: true)
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    process.environment = environment
    process.currentDirectoryURL = URL(fileURLWithPath: base)
    let output = Pipe()
    process.standardOutput = output
    process.standardError = output
    process.standardInput = FileHandle.nullDevice
    try process.run()
    let written = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: written, as: UTF8.self))
  }

  /// Runs git with `arguments`, and throws ``Failed`` unless it ends with 0.
  @discardableResult
  func run(_ arguments: [String]) throws -> String {
    let result = try launch(arguments)
    guard result.status == 0 else { throw Failed(arguments: arguments, output: result.output) }
    return result.output
  }

  /// Makes a repository `repo` under ``base`` with one commit, and returns its path. Its git directory lies at
  /// `gitDirectory` when that is given, and in `repo` otherwise.
  func makeRepository(gitDirectory: String? = nil) throws -> String {
    let repository = base + "/repo"
    try run(["init", "--quiet"] + (gitDirectory.map { ["--separate-git-dir", $0] } ?? []) + [repository])
    try run(["-C", repository, "commit", "--quiet", "--allow-empty", "-m", "first"])
    return repository
  }
}

/// Runs `body` with git and a new throwaway directory, which is removed when `body` returns or throws.
func withThrowawayGit<Result>(_ body: (ThrowawayGit) throws -> Result) throws -> Result {
  try withTemporaryDirectory { directory throws in
    guard let base = Paths.resolved(directory.path) else { throw HandMadeWorktree.NotMade() }
    return try body(ThrowawayGit(base: base))
  }
}
