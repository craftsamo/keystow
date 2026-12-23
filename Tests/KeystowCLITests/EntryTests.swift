import Darwin
import KeystowCore
import KeystowTestSupport
import Synchronization
import Testing

@testable import KeystowCLI

/// Streams whose standard output cannot be written to, which keep what is said on standard error.
private final class UnwritableOutput: Streams {
  private let said = Mutex("")

  /// Everything written to standard error.
  var error: String { said.withLock { $0 } }

  func output(_ text: String) throws {
    throw KeystowError.outputUnwritable
  }

  func error(_ text: String) {
    said.withLock { $0 += text }
  }
}

@Suite struct EntryTests {
  @Test(arguments: [["--help"], ["-h"], []])
  func helpGoesToStandardOutputAndExitsWithZero(_ arguments: [String]) {
    let result = run(arguments)
    #expect(result.code == 0)
    #expect(result.output.contains("USAGE: keystow"))
    #expect(result.error.isEmpty)
  }

  @Test func versionPrintsTheVersion() {
    let result = run(["--version"])
    #expect(result.code == 0)
    #expect(result.output == Keystow.version + "\n")
    #expect(result.error.isEmpty)
  }

  @Test(arguments: [
    (true, true, nil), (true, true, "dumb"), (true, true, ""), (false, true, "xterm-256color"),
    (true, false, "xterm-256color"),
  ])
  func printsTheUsageWhereTheInterfaceDoesNotOpen(
    inputIsTerminal: Bool, outputIsTerminal: Bool, term: String?
  ) {
    let streams = CapturedStreams()
    var context = testContext(
      streams: streams, input: inputIsTerminal ? FakeInput(prompts: []) : FakeInput(),
      environment: term.map { ["TERM": $0] } ?? [:], outputIsTerminal: outputIsTerminal)
    // No terminal is ever taken here: an interface that opened by mistake would find none.
    context.interfaceTerminal = InterfaceTerminal(input: -1, output: -1)
    #expect(CLI.run([], context: context) == 0)
    #expect(streams.output.contains("USAGE: keystow"))
    #expect(streams.error.isEmpty)
  }

  @Test(arguments: [["ls"], ["check"], ["--version"], ["--help"]])
  func aResultThatCannotBeWrittenExitsWithOneAndSaysSo(_ arguments: [String]) throws {
    try withTestStore { store throws in
      try store.open().add(
        ItemName("acme/token"), value: SecretValue(Array("not-a-real-value-1".utf8)),
        document: ItemDocument(exposure: .inject))
      let streams = UnwritableOutput()
      var context = testContext(store: store)
      context.streams = streams
      #expect(CLI.run(arguments, context: context) == 1)
      #expect(streams.error == "keystow: the result cannot be written to standard output\n")
    }
  }

  @Test(arguments: [["--bogus"], ["bogus"], ["--verbose", "ls"], ["--json"]])
  func usageErrorsExitWithTwoOnStandardError(_ arguments: [String]) {
    let result = run(arguments)
    #expect(result.code == CLI.usageExitCode)
    #expect(result.error.hasPrefix("keystow: the command line is not valid\n"))
    #expect(result.output.isEmpty)
  }

  @Test(arguments: [
    "---BEGIN not-a-real-key---\nAAAA\n---END---", "-not-a-real-token", "not-a-real-token", "it's-not-a-real-token",
  ])
  func neverRepeatsAnArgumentInAUsageError(_ argument: String) {
    let result = run([argument])
    #expect(result.code == CLI.usageExitCode)
    #expect(!result.error.contains("not-a-real"))
  }
}

extension SignalSuites {
  /// `keystow` with no command at a pseudo-terminal, which takes signal handlers.
  @Suite struct InterfaceEntryTests {
    @Test func opensTheInterfaceAtATerminalAndExitsWithZeroWhenAKeyLeavesIt() throws {
      try withPseudoTerminal { primary, secondary in
        var window = winsize(ws_row: 20, ws_col: 100, ws_xpixel: 0, ws_ypixel: 0)
        #expect(ioctl(primary, TIOCSWINSZ, &window) == 0)
        let streams = CapturedStreams()
        var context = testContext(
          streams: streams, input: FakeInput(prompts: []), environment: ["TERM": "xterm-256color"],
          outputIsTerminal: true)
        context.interfaceTerminal = InterfaceTerminal(input: secondary, output: secondary)
        let opened = context
        let running = BackgroundRun { CLI.run([], context: opened) }
        defer {
          if !running.finished(within: 0) {
            #expect(write(primary, "q", 1) == 1)
            #expect(running.finished())
          }
        }
        // The test gives no store, which the top line shows as unavailable.
        #expect(shownText(primary, until: "unavailable").contains("unavailable"))
        _ = shownText(primary, until: nil)
        #expect(write(primary, "q", 1) == 1)
        #expect(running.finished())
        guard case .success(let code)? = running.result else {
          Issue.record("the interface did not return an exit code")
          return
        }
        #expect(code == 0)
        #expect(streams.output.isEmpty)
        #expect(streams.error.isEmpty)
        #expect(shownText(primary, until: nil).hasSuffix(TerminalSession.putBackSequence))
      }
    }
  }
}
