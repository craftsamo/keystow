import Darwin
import Dispatch
import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowCLI

/// `y` on a pseudo-terminal, over a throwaway store, with a clipboard that records, keys of software for the Mac's and
/// made-up values: what is copied, when the clipboard is cleared, and that the value is never drawn. A full redraw has
/// no blank cells in it, since the blanks are not drawn, so what is looked for in it is one word at a time; the exact
/// line is the view's tests'.
///
/// What no key can fix, such as a result that is in the mailbox at the moment of a stop, is tried on a loop that these
/// tests make and call themselves, in `InterfaceCopyStopTests.swift`.
extension SignalSuites.InterfaceTests {
  /// The item that is copied, which is the first in the folder, and a second one after it, whose value is another's.
  private static let copiedName = "acme/COPIED"
  private static let copiedItem = try! ItemName(copiedName)
  private static let otherName = "acme/OTHER"

  /// The keys that open the folder `acme/` and select its first item.
  private static let selectCopied = "lj"

  /// The interface over a store of `acme/COPIED`, whose value is the made-up one, and `acme/OTHER`, with a tier of
  /// `keys`. `lifetime` is how long a copied value stays. `gate`, when there is one, is the Mac's keys in place of `keys`.
  /// `protectsTheItem` seals the value of the item that is copied.
  private func withCopying(
    lifetime: Duration = Interface.clipboardLifetime, environment: [String: String] = [:],
    keys: SoftwareMacKeys = SoftwareMacKeys(), gate: GatedMacKeys? = nil, protectsTheItem: Bool = false,
    atTheWrite reached: DispatchSemaphore? = nil, _ body: (Driver, RecordingClipboard) throws -> Void
  ) throws {
    try withTestStore { store in
      try setUpTier(of: store, keys: keys)
      let value = FakeInput(standardInput: Array(Self.madeUpValue.utf8))
      let exposure = protectsTheItem ? ["--exposure", "protected"] : []
      #expect(run(["set", Self.copiedName] + exposure, store: store, input: value, keys: keys).code == 0)
      stored(Self.otherName, in: store)
      let clipboard = RecordingClipboard(expecting: Self.madeUpValue)
      var context = testContext(store: store, environment: environment, keys: keys)
      // The worker finds the clipboard when it is about to ask its permit to write, whether or not it was revoked.
      context.clipboard = {
        reached?.signal()
        return clipboard
      }
      if let gate { context.macKeys = { gate } }
      try withInterface(context, clipboardLifetime: lifetime, clipboard: clipboard) { driver, _ in
        try body(driver, clipboard)
      }
    }
  }

  /// Whether the screen says that a value is held: the word that only its line has, and the first word of it.
  private func showsTheHeldCopy(_ driver: Driver) -> Bool {
    driver.redrawn(until: "clears").contains("copied")
  }

  /// Whether the interface wrote nothing of the made-up value to the terminal.
  private func wroteNoPieceOfTheValue(to driver: Driver) -> Bool {
    !wroteAny(of: [Self.madeUpValue], to: driver)
  }

  @Test func copiesTheValueAfterATouchShowsItHeldAndClearsWhereAKeyLeaves() throws {
    let keys = SoftwareMacKeys()
    try withCopying(keys: keys) { driver, clipboard in
      driver.type(Self.selectCopied + "y")
      #expect(showsTheHeldCopy(driver))
      #expect(clipboard.writes == [true] && clipboard.counts == [1] && clipboard.clears.isEmpty)
      #expect(keys.reasons == [Protection.reasonToCopy(Self.copiedItem)])
      driver.type("q")
      driver.expectLeft()
      #expect(clipboard.clears == [.init(count: 1, cleared: true)])
      #expect(wroteNoPieceOfTheValue(to: driver), "the interface wrote a piece of the value")
    }
  }

  @Test func countsTheSecondsDownWhileTheValueIsHeldWithNoKeyPressed() throws {
    try withCopying { driver, clipboard in
      driver.type(Self.selectCopied + "y")
      #expect(showsTheHeldCopy(driver))
      usleep(1_300_000)
      // The number is a word of its own in a redraw, between the cursor positions that reach it and the unit after it.
      let screen = driver.redrawn(until: "clears")
      let seconds = screen.firstMatch(of: /\u{1B}\[\d+;\d+H(\d+)\u{1B}\[\d+;\d+Hs/).flatMap { Int($0.1) }
      // More than a second has passed, and less than the thirty that clear the value.
      #expect(seconds.map { (1...29).contains($0) } == true, "the line does not count down")
      #expect(clipboard.clears.isEmpty)
      driver.type("q")
      driver.expectLeft()
    }
  }

  @Test func clearsOnTimeAtTheCountOfItsWriteAndSaysSo() throws {
    try withCopying(lifetime: .seconds(1.2)) { driver, clipboard in
      driver.type(Self.selectCopied + "y")
      #expect(eventually { clipboard.clears == [.init(count: 1, cleared: true)] })
      #expect(driver.redrawn(until: "cleared").contains("clipboard"))
      driver.type("q")
      driver.expectLeft()
      // Nothing is held any more, so nothing is cleared again.
      #expect(clipboard.clears.count == 1)
    }
  }

  @Test func leavesAloneWhatWasCopiedElsewhereAndSaysNothing() throws {
    try withCopying(lifetime: .seconds(1.2)) { driver, clipboard in
      driver.type(Self.selectCopied + "y")
      #expect(eventually { clipboard.writes == [true] })
      clipboard.copyElsewhere()
      #expect(eventually { clipboard.clears == [.init(count: 1, cleared: false)] })
      let screen = driver.redrawn(until: "reload")
      #expect(screen.contains("reload") && !screen.contains("cleared"))
      driver.type("q")
      driver.expectLeft()
      #expect(clipboard.clears.count == 1)
    }
  }

  @Test func clearsWhereControlCLeaves() throws {
    try withCopying { driver, clipboard in
      driver.type(Self.selectCopied + "y")
      #expect(showsTheHeldCopy(driver))
      driver.type("\u{03}")
      driver.expectLeft()
      #expect(clipboard.clears == [.init(count: 1, cleared: true)])
    }
  }

  @Test func clearsBeforeAnEndingSignalEndsTheProcess() throws {
    try withCopying { driver, clipboard in
      driver.type(Self.selectCopied + "y")
      #expect(showsTheHeldCopy(driver))
      TerminalEvents.deliver(SIGTERM)
      driver.expectLeft(by: [SIGTERM])
      #expect(clipboard.clears == [.init(count: 1, cleared: true)])
      // It had been cleared when `end` was called, and not only afterwards.
      #expect(driver.clearsAtEnd.value == [1])
    }
  }

  @Test func clearsBeforeControlZStopsTheProcessAndHoldsNothingAfterIt() throws {
    try withCopying { driver, clipboard in
      driver.type(Self.selectCopied + "y")
      #expect(showsTheHeldCopy(driver))
      driver.type("\u{1A}")
      #expect(driver.shown(until: TerminalSession.takeSequence).contains(TerminalSession.putBackSequence))
      #expect(driver.stops.value == [1] && driver.clearsAtStop.value == [1])
      #expect(clipboard.clears == [.init(count: 1, cleared: true)])
      let screen = driver.redrawn(until: "reload")
      #expect(screen.contains("reload") && !screen.contains("clears"))
      driver.type("q")
      driver.expectLeft()
      #expect(clipboard.clears.count == 1)
    }
  }

  @Test func clearsWhereTheTerminalFailsAndTheLoopThrows() throws {
    try withCopying { driver, clipboard in
      driver.type(Self.selectCopied + "y")
      #expect(showsTheHeldCopy(driver))
      // A terminal with no columns cannot be drawn on, which ends the interface with an error.
      var window = winsize(ws_row: 20, ws_col: 0, ws_xpixel: 0, ws_ypixel: 0)
      #expect(ioctl(driver.primary, TIOCSWINSZ, &window) == 0)
      TerminalEvents.deliver(SIGWINCH)
      #expect(driver.running.finished())
      guard case .failure(let error)? = driver.running.result else {
        Issue.record("the interface did not throw")
        return
      }
      #expect((error as? KeystowError)?.exitCode == 1)
      #expect(clipboard.clears == [.init(count: 1, cleared: true)])
    }
  }

  @Test func aSecondCopyTakesTheFirstOnesPlaceAndOnlyItIsCleared() throws {
    try withCopying { driver, clipboard in
      driver.type(Self.selectCopied + "y")
      // The first copy is held, which its countdown line says, before the second one is asked for.
      #expect(showsTheHeldCopy(driver))
      #expect(clipboard.counts == [1])
      driver.type("jy")
      #expect(eventually { clipboard.counts == [1, 2] })
      #expect(showsTheHeldCopy(driver))
      #expect(clipboard.writes == [true, false])
      driver.type("q")
      driver.expectLeft()
      #expect(clipboard.clears == [.init(count: 2, cleared: true)])
    }
  }

  @Test func writesNothingWhereTheDialogIsRefusedAndClearsNothingWhenItLeaves() throws {
    let keys = SoftwareMacKeys()
    keys.answer = .notApproved(.cancelled)
    try withCopying(keys: keys) { driver, clipboard in
      driver.type(Self.selectCopied + "y")
      #expect(driver.redrawn(until: "cancelled").contains("not approved: the Touch ID dialog was cancelled"))
      #expect(keys.reasons == [Protection.reasonToCopy(Self.copiedItem)])
      driver.type("q")
      driver.expectLeft()
      #expect(clipboard.writes.isEmpty && clipboard.clears.isEmpty)
    }
  }

  @Test func asksForNothingAndWritesNothingWhereValuesAreNotRevealed() throws {
    let keys = SoftwareMacKeys()
    try withCopying(environment: ["KEYSTOW_NO_REVEAL": "1"], keys: keys) { driver, clipboard in
      driver.type(Self.selectCopied + "y")
      #expect(driver.redrawn(until: "revealed").contains("values are not revealed while KEYSTOW_NO_REVEAL is set"))
      // The keys act as before, as nothing waits.
      driver.type("q")
      driver.expectLeft()
      #expect(keys.reasons.isEmpty && clipboard.writes.isEmpty && clipboard.clears.isEmpty)
    }
  }

  @Test func opensAProtectedItemUnderTheOneDialogOfTheCopy() throws {
    let keys = SoftwareMacKeys()
    try withCopying(keys: keys, protectsTheItem: true) { driver, clipboard in
      let before = keys.reasons.count
      driver.type(Self.selectCopied + "y")
      #expect(showsTheHeldCopy(driver))
      #expect(Array(keys.reasons.dropFirst(before)) == [Protection.reasonToCopy(Self.copiedItem)])
      #expect(clipboard.writes == [true])
      driver.type("q")
      driver.expectLeft()
      #expect(wroteNoPieceOfTheValue(to: driver), "the interface wrote a piece of the value")
    }
  }

  @Test func takesNoKeyWhileTheDialogWaitsAndCopiesWhenItIsApproved() throws {
    let gate = GatedMacKeys(SoftwareMacKeys())
    defer { gate.release() }
    try withCopying(gate: gate) { driver, clipboard in
      driver.type(Self.selectCopied + "y")
      #expect(gate.waitUntilAsked())
      #expect(driver.redrawn(until: "waiting").contains("Touch"))
      driver.type("jq")
      #expect(!driver.running.finished(within: 0.3))
      gate.release()
      #expect(showsTheHeldCopy(driver))
      #expect(clipboard.writes == [true])
      driver.type("q")
      driver.expectLeft()
    }
  }

  @Test func writesNothingWhereTheInterfaceIsLeftWhileTheDialogWaits() throws {
    let gate = GatedMacKeys(SoftwareMacKeys())
    defer { gate.release() }
    let atTheWrite = DispatchSemaphore(value: 0)
    try withCopying(gate: gate, atTheWrite: atTheWrite) { driver, clipboard in
      driver.type(Self.selectCopied + "y")
      #expect(gate.waitUntilAsked())
      #expect(driver.redrawn(until: "waiting").contains("Touch"))
      driver.type("\u{03}")
      driver.expectLeft()
      // The approval comes after the interface was left, and the copy that waited for it was revoked. The worker is let go
      // of, and the wait is for it to reach its write, which is bounded: the instant after it, it is told that it was
      // revoked, which the test of the worker alone (`InterfaceCopyTests`) joins the thread to see.
      gate.release()
      #expect(atTheWrite.wait(timeout: .now() + 5) == .success, "the worker never reached its write")
      #expect(clipboard.writes.isEmpty && clipboard.clears.isEmpty)
    }
  }
}
