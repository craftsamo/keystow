import Darwin
import Foundation
import KeystowCore
import KeystowTestSupport
import Synchronization
import Testing

@testable import KeystowCLI

extension SignalSuites {
  /// Each test runs the interface on a pseudo-terminal, on a thread of its own, over a throwaway store of two made-up
  /// items, and types on the primary side. A test that fails to end the interface has it ended by a hangup, so that the
  /// next test finds the signals free. No signal is sent to the process: they arrive through `TerminalEvents.deliver`.
  @Suite struct InterfaceTests {
    private static let url = "https://example.com/tokens"

    /// The signals that the injected `end` was called with.
    private final class EndedBy: Sendable {
      private let signals = Mutex<[Int32]>([])
      var value: [Int32] { signals.withLock { $0 } }
      func record(_ signal: Int32) { signals.withLock { $0.append(signal) } }
    }

    /// The interface that runs, and what a test types to it and reads from it.
    private struct Driver {
      let primary: Int32
      let secondary: Int32
      let running: BackgroundRun<Void>
      let endedBy: EndedBy
      /// The terminal's settings before the interface took it.
      let before: termios

      func type(_ text: String) {
        #expect(write(primary, text, text.utf8.count) == text.utf8.count)
      }

      /// What the terminal shows until `marker` is in it, and as much more as follows at once.
      func shown(until marker: String) -> String {
        shownText(primary, until: marker) + shownText(primary, until: nil)
      }

      /// Checks that the interface returned, ended by `signals`, with the terminal given back.
      func expectLeft(by signals: [Int32] = []) {
        #expect(running.finished())
        if case .failure(let error)? = running.result { Issue.record(error) }
        #expect(settings(secondary).c_lflag == before.c_lflag)
        #expect(shownText(primary, until: nil).hasSuffix(TerminalSession.putBackSequence))
        #expect(endedBy.value == signals)
      }
    }

    /// Stores `name` with the made-up value and `arguments`.
    private func stored(_ name: String, _ arguments: [String] = [], in store: TestStore) {
      let input = FakeInput(standardInput: Array("not-a-real-token".utf8))
      #expect(run(["set", name] + arguments, store: store, input: input).code == 0)
    }

    /// Runs the interface in `context` on a new pseudo-terminal of `columns` and 20 lines, and calls `body` once its
    /// first frame shows.
    private func withInterface(
      _ context: Context, columns: UInt16 = 240, _ body: (Driver, _ firstFrame: String) throws -> Void
    ) throws {
      try withPseudoTerminal { primary, secondary in
        var window = winsize(ws_row: 20, ws_col: columns, ws_xpixel: 0, ws_ypixel: 0)
        #expect(ioctl(primary, TIOCSWINSZ, &window) == 0)
        let endedBy = EndedBy()
        let driver = Driver(
          primary: primary, secondary: secondary,
          running: BackgroundRun {
            try Interface.run(in: context, input: secondary, output: secondary, end: { endedBy.record($0) })
          }, endedBy: endedBy, before: settings(secondary))
        defer {
          if !driver.running.finished(within: 0) {
            TerminalEvents.deliver(SIGHUP)
            #expect(driver.running.finished())
          }
        }
        try body(driver, driver.shown(until: "unlocked"))
      }
    }

    /// Two items in the folder `acme/`, the first with a url and the second expired.
    private func withSeededInterface(
      opened: OpenedURLs = OpenedURLs(), environment: [String: String] = [:], columns: UInt16 = 240,
      _ body: (Driver, TestStore, _ firstFrame: String) throws -> Void
    ) throws {
      try withTestStore { store in
        stored("acme/LINKED", ["url=\(Self.url)"], in: store)
        stored("acme/PLAIN", ["expires=2000-01-01"], in: store)
        let context = testContext(store: store, environment: environment, opened: opened)
        try withInterface(context, columns: columns) { try body($0, store, $1) }
      }
    }

    @Test func showsTheStoreAndItsItemsAndAKeyLeavesIt() throws {
      try withSeededInterface { driver, store, firstFrame in
        #expect(firstFrame.contains(store.path))
        #expect(firstFrame.contains("unlocked"))
        #expect(!firstFrame.contains("LINKED"))
        driver.type("\r")
        #expect(driver.shown(until: "LINKED").contains("PLAIN"))
        driver.type("q")
        driver.expectLeft()
      }
    }

    @Test func controlCLeavesIt() throws {
      try withSeededInterface { driver, _, _ in
        driver.type("\u{03}")
        driver.expectLeft()
      }
    }

    @Test func opensTheURLOfTheSelectedItemAndSaysWhenThereIsNone() throws {
      let opened = OpenedURLs()
      try withSeededInterface(opened: opened) { driver, _, _ in
        driver.type("lj")
        driver.type("o")
        #expect(eventually { opened.value == [Self.url] })
        driver.type("jo")
        // A redraw shows all of the bottom line, whatever the last frame left there.
        TerminalEvents.deliver(SIGWINCH)
        #expect(driver.shown(until: "acme/PLAIN:").contains("field"))
        #expect(!driver.running.finished(within: 0.2))
        #expect(opened.value == [Self.url])
        driver.type("q")
        driver.expectLeft()
      }
    }

    @Test func readsTheStoreAgainOnR() throws {
      try withSeededInterface { driver, store, _ in
        driver.type("l")
        #expect(driver.shown(until: "PLAIN").contains("LINKED"))
        stored("acme/ZEBRA", in: store)
        driver.type("r")
        #expect(driver.shown(until: "ZEBRA").contains("ZEBRA"))
        driver.type("q")
        driver.expectLeft()
      }
    }

    @Test func putsTheTerminalBackAndEndsByAnEndingSignal() throws {
      try withSeededInterface { driver, _, _ in
        TerminalEvents.deliver(SIGTERM)
        driver.expectLeft(by: [SIGTERM])
      }
    }

    @Test func takesTheTerminalAgainAfterAContinue() throws {
      try withSeededInterface { driver, _, _ in
        // What a shell may do while the process is stopped.
        var cooked = settings(driver.secondary)
        cooked.c_lflag |= tcflag_t(ECHO | ICANON)
        #expect(tcsetattr(driver.secondary, TCSANOW, &cooked) == 0)
        TerminalEvents.deliver(SIGCONT)
        #expect(driver.shown(until: TerminalSession.takeSequence).contains(TerminalSession.takeSequence))
        #expect(settings(driver.secondary).c_lflag & tcflag_t(ECHO | ICANON) == 0)
        driver.type("q")
        driver.expectLeft()
      }
    }

    @Test func drawsOnePaneAtATimeAfterTheTerminalShrinks() throws {
      try withSeededInterface { driver, _, firstFrame in
        // Each pane's frame starts with a corner.
        #expect(firstFrame.components(separatedBy: "╭").count == 3)
        var window = winsize(ws_row: 20, ws_col: 60, ws_xpixel: 0, ws_ypixel: 0)
        #expect(ioctl(driver.primary, TIOCSWINSZ, &window) == 0)
        TerminalEvents.deliver(SIGWINCH)
        let narrow = driver.shown(until: "acme/")
        #expect(narrow.contains("items"))
        #expect(narrow.components(separatedBy: "╭").count == 2)
        driver.type("q")
        driver.expectLeft()
      }
    }

    @Test(arguments: [("1", false), ("", true)])
    func drawsNoColorWhileNoColorIsSetAndNotEmpty(_ noColor: String, _ hasColor: Bool) throws {
      try withSeededInterface(environment: ["NO_COLOR": noColor]) { driver, _, firstFrame in
        // The problem that `check` finds is drawn in red.
        #expect(firstFrame.contains("\u{1B}[31m") == hasColor)
        driver.type("q")
        driver.expectLeft()
      }
    }

    @Test func throwsWhereTheInputIsNoTerminal() throws {
      var ends: [Int32] = [-1, -1]
      #expect(pipe(&ends) == 0)
      defer { for descriptor in ends { close(descriptor) } }
      let error = #expect(throws: KeystowError.self) {
        try Interface.run(in: testContext(), input: ends[0], output: ends[1])
      }
      #expect(error?.exitCode == 1)
    }
  }
}

/// Tells whether `condition` holds within five seconds.
private func eventually(_ condition: () -> Bool) -> Bool {
  let deadline = ContinuousClock.now + .seconds(5)
  while !condition() {
    guard ContinuousClock.now < deadline else { return false }
    usleep(10_000)
  }
  return true
}
