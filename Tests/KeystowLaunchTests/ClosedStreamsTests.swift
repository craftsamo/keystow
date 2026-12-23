import Darwin
import Foundation
import KeystowCore
import KeystowTestSupport
import Testing

/// Launches and commands of the built `keystow` whose standard streams are closed, or lead nowhere. Each is started
/// through a script of the sandbox that makes the redirections before it, since a process started by
/// ``LaunchSandbox`` is given all three streams. Every store and every sandbox here is a throwaway one.
@Suite struct ClosedStreamsTests {
  /// A command that says how far it gets once it has sent itself SIGPIPE.
  private static let signalsItself = "printf started; kill -PIPE $$; printf survived"

  /// Shell lines that leave descriptor 4 as the writing end of a pipe that nobody reads.
  private static func unreadPipe(in sandbox: LaunchSandbox) -> String {
    let pipe = sandbox.directory + "/pipe"
    return "/usr/bin/mkfifo '\(pipe)'\nexec 3<>'\(pipe)' 4>'\(pipe)'\nexec 3>&-\n"
  }

  /// Runs `body` with a sandbox whose configuration names a throwaway store, which holds the item `acme/token`, and
  /// where the built `keystow` is installed under its own name.
  private func commandLine(_ body: (LaunchSandbox, TestStore) throws -> Void) throws {
    try withTestStore { store throws in
      try withLaunchSandbox { sandbox throws in
        try store.addItem("acme/token")
        try sandbox.configure("", store: store)
        try sandbox.linkBuilt("keystow")
        try body(sandbox, store)
      }
    }
  }

  /// Runs `body` with a sandbox that wraps `gh` over the script `script`, in a repository whose declaration is not
  /// allowed, so that its launch has something to say.
  private func launch(_ script: String, _ body: (LaunchSandbox) throws -> Void) throws {
    try withTestStore { store throws in
      try withLaunchSandbox { sandbox throws in
        try sandbox.declare("[settings]\nFROM_REPO = \"yes\"\n", allowed: false)
        try sandbox.configure("[commands.gh]\n", store: store)
        try sandbox.installBuilt("gh", script: script)
        try body(sandbox)
      }
    }
  }

  /// Starts the file at `path` with `arguments` from a script that runs the shell lines `setup`, then replaces itself
  /// with the file under the redirections `redirections`. No word holds a `'`, which the script could not quote.
  private func start(
    _ sandbox: LaunchSandbox, _ path: String, _ arguments: [String] = [], redirecting redirections: String,
    after setup: String = ""
  ) throws -> ProcessOutcome {
    let words: [String] = [path] + arguments
    precondition(words.allSatisfy { !$0.utf8.contains(UInt8(ascii: "'")) }, "a word holds a quote")
    let quoted: String = words.map { "'\($0)'" }.joined(separator: " ")
    let script = "#!/bin/sh\n\(setup)exec \(quoted) \(redirections)\n"
    try sandbox.writeExecutable(script, to: sandbox.bin + "/redirects")
    return try sandbox.start(sandbox.bin + "/redirects")
  }

  @Test func aLaunchStartsTheCommandWhenStandardErrorIsClosed() throws {
    try launch("printf ran; exit 7") { sandbox in
      let said = try sandbox.start(sandbox.shims + "/gh")
      #expect(said.error.contains("is not allowed"))
      let outcome = try start(sandbox, sandbox.shims + "/gh", redirecting: "2>&-")
      #expect(outcome.output == "ran")
      #expect(outcome.status == 7)
    }
  }

  @Test func aLaunchGivesBackTheStatusOfARefusalWhenStandardErrorIsClosed() throws {
    try commandLine { sandbox, _ in
      try sandbox.linkBuilt("nothing")
      let outcome = try start(sandbox, sandbox.shims + "/nothing", redirecting: "2>&-")
      #expect(outcome.status == 127)
    }
  }

  @Test func aLaunchStartsTheCommandWhenNobodyReadsStandardErrorAndLeavesSIGPIPEAsItWas() throws {
    try launch(Self.signalsItself) { sandbox in
      let outcome = try start(
        sandbox, sandbox.shims + "/gh", redirecting: "2>&4 4>&-", after: Self.unreadPipe(in: sandbox))
      #expect(outcome.output == "started")
      #expect(outcome.status == SIGPIPE)
    }
  }

  @Test func theCommandFindsSIGPIPEIgnoredWhenTheLaunchWasStartedSo() throws {
    try launch(Self.signalsItself) { sandbox in
      let outcome = try start(
        sandbox, sandbox.shims + "/gh", redirecting: "2>&4 4>&-",
        after: "trap '' PIPE\n" + Self.unreadPipe(in: sandbox))
      #expect(outcome.output == "startedsurvived")
      #expect(outcome.status == 0)
    }
  }
}
