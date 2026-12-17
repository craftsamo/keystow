import Darwin
import Foundation
import KeystowCore
import KeystowTestSupport
import Security
import Synchronization
import Testing

@testable import KeystowCLI

extension SignalSuites {
  /// Each test runs the interface on a pseudo-terminal, on a thread of its own, over a throwaway store of two made-up
  /// items, and types on the primary side. A test that fails to end the interface has it ended by a hangup, so that the
  /// next test finds the signals free. No signal is sent to the process: they arrive through `TerminalEvents.deliver`.
  @Suite struct InterfaceTests {
    static let url = "https://example.com/tokens"

    /// The numbers that what a test injects was called with: the signals of `end`, and for `stop` whether the terminal
    /// had echo back at that moment.
    final class Calls: Sendable {
      private let numbers = Mutex<[Int32]>([])
      var value: [Int32] { numbers.withLock { $0 } }
      func record(_ number: Int32) { numbers.withLock { $0.append(number) } }
    }

    /// The interface that runs, and what a test types to it and reads from it.
    struct Driver {
      let primary: Int32
      let secondary: Int32
      let running: BackgroundRun<Void>
      let endedBy: Calls
      let stops: Calls
      /// How many times the clipboard that the test watches had been asked to clear, at each call of `end` and of `stop`.
      let clearsAtEnd: Calls
      let clearsAtStop: Calls
      /// The terminal's settings before the interface took it.
      let before: termios
      /// Every byte that the interface wrote and the test read, through this driver.
      let transcript = Transcript()

      func type(_ text: String) {
        #expect(write(primary, text, text.utf8.count) == text.utf8.count)
      }

      /// What the terminal shows until `marker` is in it, and as much more as follows at once. A wait inside another
      /// ends by that one's `deadline`.
      func shown(until marker: String, by deadline: ContinuousClock.Instant? = nil) -> String {
        shownText(primary, until: marker, recording: transcript, by: deadline)
          + shownText(primary, until: nil, recording: transcript, by: deadline)
      }

      /// What the terminal shows of a full redraw that holds `marker`, asked for again until one does: the text that a
      /// frame writes in place of another is not whole, and a signal comes before a key that waits, so the redraw that
      /// a signal asks for can be followed by a frame for the key.
      func redrawn(until marker: String, by deadline: ContinuousClock.Instant? = nil) -> String {
        for _ in 0..<50 {
          if let deadline, ContinuousClock.now >= deadline { break }
          TerminalEvents.deliver(SIGWINCH)
          let text = shownText(primary, until: nil, recording: transcript, by: deadline)
          if let redraw = Self.lastRedraw(in: text), redraw.contains(marker) { return redraw }
        }
        return ""
      }

      /// The full redraw that `text` ends with, from its last clear of the screen, or nil when `text` has none or another
      /// frame follows it: every frame ends where it shows or hides the cursor.
      static func lastRedraw(in text: String) -> String? {
        guard let clear = text.range(of: "\u{1B}[2J", options: .backwards) else { return nil }
        let redraw = text[clear.lowerBound...]
        let ends = ["\u{1B}[?25h", "\u{1B}[?25l"].compactMap { redraw.range(of: $0)?.upperBound }
        return ends.min() == redraw.endIndex ? String(redraw) : nil
      }

      /// Checks that the interface returned, ended by `signals`, with the terminal given back.
      func expectLeft(by signals: [Int32] = []) {
        #expect(running.finished())
        if case .failure(let error)? = running.result { Issue.record(error) }
        #expect(settings(secondary).c_lflag == before.c_lflag)
        #expect(shownText(primary, until: nil, recording: transcript).hasSuffix(TerminalSession.putBackSequence))
        #expect(endedBy.value == signals)
      }
    }

    /// Stores `name` with the made-up value and `arguments`.
    func stored(_ name: String, _ arguments: [String] = [], in store: TestStore) {
      let input = FakeInput(standardInput: Array("not-a-real-token".utf8))
      #expect(run(["set", name] + arguments, store: store, input: input).code == 0)
    }

    /// `context`, whose store opens only after `open` returns, which gets how many times it was asked: it may wait, or
    /// throw what the store would.
    private func opening(_ context: Context, _ open: @escaping @Sendable (Int) throws -> Void) -> Context {
      var context = context
      let inner = context.makeStore
      let asked = StoreOpenings()
      context.makeStore = {
        asked.record()
        try open(asked.value)
        return try inner()
      }
      return context
    }

    /// Runs the interface in `context` on a new pseudo-terminal of `columns` and 20 lines, and calls `body` once the
    /// screen shows `marker`. What stops the process for Control-Z, which a test never does, only records whether the
    /// terminal had echo back. A copied value stays for `clipboardLifetime`, and `clipboard`, the one that `context`
    /// copies to, is asked how many times it was cleared when the interface ends and when it stops.
    func withInterface(
      _ context: Context, columns: UInt16 = 240, until marker: String = "unlocked",
      clipboardLifetime: Duration = Interface.clipboardLifetime, clipboard: RecordingClipboard? = nil,
      ending: @escaping @Sendable (InterfaceState) -> Void = { _ in },
      _ body: (Driver, _ firstFrame: String) throws -> Void
    ) throws {
      try withPseudoTerminal { primary, secondary in
        var window = winsize(ws_row: 20, ws_col: columns, ws_xpixel: 0, ws_ypixel: 0)
        #expect(ioctl(primary, TIOCSWINSZ, &window) == 0)
        let before = settings(secondary)
        let (endedBy, stops, clearsAtEnd, clearsAtStop) = (Calls(), Calls(), Calls(), Calls())
        let clears: @Sendable () -> Int32 = { Int32(clipboard?.clears.count ?? 0) }
        let driver = Driver(
          primary: primary, secondary: secondary,
          running: BackgroundRun {
            try Interface.run(
              in: context, input: secondary, output: secondary, clipboardLifetime: clipboardLifetime,
              end: {
                clearsAtEnd.record(clears())
                endedBy.record($0)
              },
              stop: {
                clearsAtStop.record(clears())
                stops.record(settings(secondary).c_lflag & tcflag_t(ECHO) == 0 ? 0 : 1)
              }, ending: ending)
          }, endedBy: endedBy, stops: stops, clearsAtEnd: clearsAtEnd, clearsAtStop: clearsAtStop, before: before)
        defer {
          if !driver.running.finished(within: 0) {
            TerminalEvents.deliver(SIGHUP)
            #expect(driver.running.finished())
          }
        }
        try body(driver, driver.shown(until: marker))
      }
    }

    /// Two items in the folder `acme/`, the first with a url and the second expired. `adjust` changes the context.
    func withSeededInterface(
      opened: OpenedURLs = OpenedURLs(), environment: [String: String] = [:], columns: UInt16 = 240,
      adjusting adjust: (inout Context) -> Void = { _ in },
      ending: @escaping @Sendable (InterfaceState) -> Void = { _ in },
      _ body: (Driver, TestStore, _ firstFrame: String) throws -> Void
    ) throws {
      try withTestStore { store in
        stored("acme/LINKED", ["url=\(Self.url)"], in: store)
        stored("acme/PLAIN", ["expires=2000-01-01"], in: store)
        var context = testContext(store: store, environment: environment, opened: opened)
        adjust(&context)
        try withInterface(context, columns: columns, ending: ending) { try body($0, store, $1) }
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
        #expect(driver.redrawn(until: "acme/PLAIN:").contains("field"))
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

    @Test(arguments: [nil, SIGTERM])
    func answersKeysAndSignalsWhileTheFirstReadIsSlow(_ signal: Int32?) throws {
      try withTestStore { store in
        stored("acme/LINKED", in: store)
        let context = opening(testContext(store: store)) { _ in usleep(400_000) }
        try withInterface(context, until: "reading") { driver, firstFrame in
          #expect(!firstFrame.contains("unlocked"))
          if let signal { TerminalEvents.deliver(signal) } else { driver.type("q") }
          #expect(driver.running.finished(within: 0.3))
          driver.expectLeft(by: signal.map { [$0] } ?? [])
        }
      }
    }

    @Test func ignoresTheKeysThatNeedTheStoreWhileTheFirstReadIsSlow() throws {
      try withTestStore { store in
        stored("acme/LINKED", in: store)
        let context = opening(testContext(store: store)) { _ in usleep(400_000) }
        try withInterface(context, until: "reading") { driver, _ in
          driver.type("c/o?r")
          #expect(driver.shown(until: "unlocked").contains("unlocked"))
          // No overlay, filter or message was started: the bottom line is the keys again.
          #expect(driver.redrawn(until: "filter").contains("reload"))
          driver.type("q")
          driver.expectLeft()
        }
      }
    }

    @Test func keepsTheOldStoreAndSaysSoWhenAReloadFails() throws {
      let failing: (inout Context) -> Void = { context in
        context = opening(context) { count in
          if count > 1 { throw KeystowError.refused(reason: "no-such-reload") }
        }
      }
      try withSeededInterface(adjusting: failing) { driver, _, _ in
        driver.type("l")
        #expect(driver.shown(until: "PLAIN").contains("LINKED"))
        driver.type("r")
        let redrawn = driver.redrawn(until: "no-such-reload")
        #expect(redrawn.contains("LINKED"))
        #expect(!driver.running.finished(within: 0.2))
        driver.type("q")
        driver.expectLeft()
      }
    }

    @Test func showsAFirstReadThatFailsAsAnUnavailableStoreAndKeepsRunning() throws {
      try withTestStore { store in
        let context = opening(testContext(store: store)) { _ in
          throw KeystowError.keychain(operation: "no-such-operation", status: errSecAuthFailed)
        }
        try withInterface(context, until: "unavailable") { driver, _ in
          driver.type("c")
          #expect(driver.redrawn(until: "no-such-operation").contains("problems"))
          driver.type("\u{03}")
          driver.expectLeft()
        }
      }
    }

    @Test func stopsOnControlZDropsWhatFollowsItAndTakesTheTerminalOnce() throws {
      let entered = DispatchSemaphore(value: 0)
      let gate = DispatchSemaphore(value: 0)
      let waiting: (inout Context) -> Void = { context in
        context.openURL = { _ in
          entered.signal()
          gate.wait()
        }
      }
      try withSeededInterface(adjusting: waiting) { driver, _, _ in
        // The loop waits in `openURL`, so that Control-Z and `q` are read as one batch.
        driver.type("lj")
        driver.type("o")
        #expect(entered.wait(timeout: .now() + 5) == .success)
        driver.type("\u{1A}q")
        gate.signal()
        #expect(driver.shown(until: TerminalSession.takeSequence).contains(TerminalSession.putBackSequence))
        #expect(driver.stops.value == [1])
        #expect(!driver.running.finished(within: 0.2))
        // The continue that the stop brings finds the terminal taken; one that follows by SIGSTOP does not.
        TerminalEvents.deliver(SIGCONT)
        #expect(!shownText(driver.primary, until: nil).contains(TerminalSession.takeSequence))
        TerminalEvents.deliver(SIGCONT)
        #expect(driver.shown(until: TerminalSession.takeSequence).contains(TerminalSession.takeSequence))
        TerminalEvents.deliver(SIGTSTP)
        #expect(driver.shown(until: TerminalSession.takeSequence).contains(TerminalSession.putBackSequence))
        #expect(driver.stops.value == [1, 1])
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

/// Tells whether `condition` holds within five seconds. It is given the deadline, which a wait inside it passes on so
/// that it ends with this one.
func eventuallyBy(_ condition: (ContinuousClock.Instant) -> Bool) -> Bool {
  let deadline = ContinuousClock.now + .seconds(5)
  while !condition(deadline) {
    guard ContinuousClock.now < deadline else { return false }
    usleep(10_000)
  }
  return true
}

/// Tells whether `condition` holds within five seconds.
func eventually(_ condition: () -> Bool) -> Bool {
  eventuallyBy { _ in condition() }
}
