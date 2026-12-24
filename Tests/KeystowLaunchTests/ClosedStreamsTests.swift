import Darwin
import Foundation
import KeystowCore
import KeystowTestSupport
import Testing

/// Launches and commands of the built `keystow` whose standard streams are closed, or lead nowhere. Each is started
/// through a script of the sandbox that makes the redirections before it, since a process started by
/// ``LaunchSandbox`` is given all three streams. Every store and every sandbox here is a throwaway one.
@Suite struct ClosedStreamsTests {
  /// What a command says when its result cannot be written.
  private static let unwritable = "keystow: the result cannot be written to standard output\n"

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

  @Test(arguments: [
    ("2>&-", "0:open 1:open 2:closed "),
    ("<&-", "0:closed 1:open 2:open "),
    (">&-", "0:open 1:closed 2:open "),
    ("<&- >&- 2>&-", "0:closed 1:closed 2:closed "),
  ])
  func theCommandFindsTheStreamsThatWereClosedStillClosed(redirections: String, expected: String) throws {
    // A duplication of a closed descriptor fails. What the command finds goes to a file, since its standard output
    // may be closed.
    let script = """
      found=
      for n in 0 1 2; do
        if (exec 3<&$n); then found="$found$n:open "; else found="$found$n:closed "; fi
      done
      printf '%s' "$found" >"$HOME/found"
      exit 7
      """
    try launch(script) { sandbox in
      let outcome = try start(sandbox, sandbox.shims + "/gh", redirecting: redirections)
      let found = try String(contentsOfFile: sandbox.home + "/found", encoding: .utf8)
      #expect(found == expected)
      #expect(outcome.status == 7)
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

  @Test func aFileThatIsOpenedNeverTakesTheNumberOfAClosedStream() throws {
    try commandLine { sandbox, _ in
      // `set` waits for its standard input, a FIFO that the script holds open, and `lsof` lists what its descriptors
      // 1 and 2 are meanwhile.
      let input = sandbox.directory + "/input"
      let script = """
        #!/bin/sh
        /usr/bin/mkfifo '\(input)'
        exec 3<>'\(input)'
        '\(sandbox.shims)/keystow' set acme/new <'\(input)' 3>&- >&- 2>&- &
        tries=0
        while [ $tries -lt 100 ]; do
          held=$(/usr/sbin/lsof -a -p $! -d 1,2 -Fn)
          case $held in *f1*n/dev/null*f2*n/dev/null*) break ;; esac
          tries=$((tries + 1))
          /bin/sleep 0.1
        done
        printf '%s' "$held"
        kill $!
        wait
        """
      try sandbox.writeExecutable(script, to: sandbox.bin + "/lists")
      let outcome = try sandbox.start(sandbox.bin + "/lists")
      #expect(outcome.output.hasSuffix("f1\nn/dev/null\nf2\nn/dev/null"))
    }
  }

  @Test(arguments: ["--version", "--help"])
  func aResultThatCannotBeWrittenExitsWithOne(argument: String) throws {
    try commandLine { sandbox, _ in
      let keystow = sandbox.shims + "/keystow"
      let outcome = try start(sandbox, keystow, [argument], redirecting: ">&-")
      #expect(outcome.status == 1)
      #expect(outcome.error == Self.unwritable)
      let silent = try start(sandbox, keystow, [argument], redirecting: ">&- 2>&-")
      #expect(silent.status == 1)
    }
  }

  @Test func aCommandWhoseReaderHasGoneEndsBySIGPIPEWithNothingSaid() throws {
    try commandLine { sandbox, _ in
      let outcome = try start(
        sandbox, sandbox.shims + "/keystow", ["ls"], redirecting: ">&4 4>&-", after: Self.unreadPipe(in: sandbox))
      #expect(outcome.status == SIGPIPE)
      #expect(outcome.error.isEmpty)
    }
  }

  @Test func getDoesNotWriteTheValueElsewhereWhenStandardOutputIsClosed() throws {
    try commandLine { sandbox, _ in
      let outcome = try start(sandbox, sandbox.shims + "/keystow", ["get", "acme/token"], redirecting: ">&-")
      #expect(outcome.status == 1)
      #expect(outcome.error == Self.unwritable)
      #expect(!outcome.error.contains(fakeValue))
    }
  }

  @Test func setStoresNothingWhenStandardInputIsClosed() throws {
    try commandLine { sandbox, store in
      let outcome = try start(sandbox, sandbox.shims + "/keystow", ["set", "acme/new"], redirecting: "<&-")
      // The status alone could be that of SIGABRT, which is 6 too.
      #expect(outcome.status == 6)
      #expect(outcome.error == "keystow: the value cannot be read from standard input\n")
      #expect(try store.open().items().map(\.name.rawValue) == ["acme/token"])
    }
  }
}
