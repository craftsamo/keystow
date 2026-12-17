import Darwin
import KeystowCore
import Testing

@testable import KeystowCLI

extension SignalSuites {
  /// The results of a copy that are in the mailbox when the loop stops or hears of them late, on a loop that these tests
  /// make over a pseudo-terminal and call themselves, since no key typed to a running interface can fix the moment at
  /// which a worker's result is queued and the loop has not yet taken it. Every value is a made-up one that is only
  /// compared.
  @Suite struct InterfaceCopyStopTests {
    typealias Fixtures = InterfaceFixtures

    private let token = Fixtures.name("acme/web/TOKEN")
    private let value = RecordingClipboard.madeUpValue

    /// A loop over a pseudo-terminal of 100 columns, with the first read of a store of fixtures already applied, and the
    /// item `token` selected, and a clipboard that records.
    private func withLoop(_ body: (inout Interface.Loop, RecordingClipboard) throws -> Void) throws {
      try withPseudoTerminal { primary, secondary in
        var window = winsize(ws_row: 20, ws_col: 100, ws_xpixel: 0, ws_ypixel: 0)
        #expect(ioctl(primary, TIOCSWINSZ, &window) == 0)
        let session = try TerminalSession(input: secondary, output: secondary)
        let events = try TerminalEvents(input: secondary)
        defer { events.release() }
        try session.take()
        defer { session.putBack() }
        let clipboard = RecordingClipboard(expecting: value)
        var context = testContext()
        context.clipboard = { clipboard }
        var loop = Interface.Loop(
          context: context, session: session, events: events, renderer: Renderer(colors: false),
          size: try session.size(), clipboardLifetime: Interface.clipboardLifetime)
        loop.state.apply(Fixtures.snapshot())
        loop.state.select(token)
        try body(&loop, clipboard)
      }
    }

    /// Starts a copy as the loop does, with no thread: the state waits for its dialog and the loop holds its permit.
    private func startingACopy(_ loop: inout Interface.Loop) -> CopyPermit {
      let permit = CopyPermit()
      loop.copying = permit
      _ = loop.state.handle(.character("y"), layout: InterfaceLayout(size: loop.size))
      return permit
    }

    /// What the worker of `permit` does when it has written: the write, and the result that it leaves in the mailbox.
    private func writing(
      _ permit: CopyPermit, to clipboard: RecordingClipboard, into loop: Interface.Loop,
      at written: ContinuousClock.Instant
    ) throws -> Int {
      let count = try permit.write { try clipboard.write(SecretBytes(copying: Array(value.utf8))) }
      let outcome = CopyOutcome(name: token, changeCount: count, writtenAt: written)
      permit.deliver { loop.mailbox.post(.copied(permit, .success(outcome))) }
      return count
    }

    private func drawn(_ loop: Interface.Loop) -> String {
      InterfaceView.draw(loop.state, size: loop.size, home: nil).screen.text
    }

    @Test func clearsAResultThatWasQueuedWhenTheProcessStopsAndShowsNoCopiedLineAfterIt() throws {
      try withLoop { loop, clipboard in
        let permit = startingACopy(&loop)
        let count = try writing(permit, to: clipboard, into: loop, at: .now)
        #expect(loop.state.isCopying)
        // Control-Z comes before the loop has taken the result of the worker.
        var clearsAtStop = 0
        try loop.suspend(stop: { clearsAtStop = clipboard.clears.count })
        #expect(clearsAtStop >= 1 && clipboard.clears.first == .init(count: count, cleared: true))
        #expect(clipboard.clears.allSatisfy { $0.count == count })
        #expect(loop.state.held == nil && !loop.state.isCopying && loop.copying == nil)
        #expect(loop.mailbox.takeAll().isEmpty)
        let screen = drawn(loop)
        #expect(!screen.contains("copied") && !screen.contains("clears in") && !screen.contains("waiting"))
      }
    }

    @Test func clearsAndDropsAResultOfACopyThatWasRevokedWhileAnotherIsWaited() throws {
      try withLoop { loop, clipboard in
        let old = startingACopy(&loop)
        let count = try writing(old, to: clipboard, into: loop, at: .now)
        // The old copy was revoked, and the person asked for another before the loop took the old result.
        #expect(old.revoke() == count)
        let current = startingACopy(&loop)
        loop.applyQueuedResults()
        #expect(clipboard.clears == [.init(count: count, cleared: true)])
        #expect(loop.copying === current && loop.state.isCopying && loop.state.held == nil)
        #expect(!drawn(loop).contains("copied"))
      }
    }

    @Test func holdsTheResultOfTheCopyThatIsWaitedForAndClearsItAtOnceWhenItsTimeWasOver() throws {
      try withLoop { loop, clipboard in
        let permit = startingACopy(&loop)
        // The worker wrote 31 seconds ago by the loop's clock, as when the loop was busy until now.
        let count = try writing(permit, to: clipboard, into: loop, at: .now - .seconds(31))
        loop.applyQueuedResults()
        #expect(loop.copying == nil && !loop.state.isCopying)
        #expect(loop.state.held?.changeCount == count && clipboard.clears.isEmpty)
        loop.keepTimeOfHeldCopy()
        #expect(clipboard.clears == [.init(count: count, cleared: true)])
        #expect(loop.state.held == nil)
        #expect(loop.state.message == InterfaceMessage(text: "the clipboard was cleared", isError: false))
      }
    }
  }
}
