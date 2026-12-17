import Darwin
import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowCLI

/// A Touch ID dialog that waits, on a pseudo-terminal: `e` takes a protected item out of protection, and the keys of
/// the Mac hold their approval until the test lets it go. The value is the made-up one, and it is never typed.
extension SignalSuites.InterfaceTests {
  /// A store with a tier, the protected item `acme/SEALED` and another one after it, and the interface over it with
  /// `gate` as the Mac's keys. The gate is let go of when the test is done, whatever came of it.
  private func withHeldDialog(_ body: (Driver, TestStore, GatedMacKeys) throws -> Void) throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      let gate = GatedMacKeys(keys)
      defer { gate.release() }
      try setUpTier(of: store, keys: keys)
      let input = FakeInput(standardInput: Array(Self.madeUpValue.utf8))
      #expect(run(["set", "acme/SEALED", "--exposure", "protected"], store: store, input: input, keys: keys).code == 0)
      stored("acme/ZZZ", in: store)
      var context = testContext(store: store, keys: keys)
      context.macKeys = { gate }
      try withInterface(context) { driver, _ in try body(driver, store, gate) }
    }
  }

  /// The keys that take `acme/SEALED` out of protection: the folder opens, the item is selected, `e` opens its form,
  /// Tab goes to the exposure, which Right sets to `inject`, and Control-S saves.
  private var unprotecting: String { "lje\t\u{1B}[C" + Self.controlS }

  @Test func saysThatItWaitsForTouchIDTakesNoKeyButTheOnesThatLeaveOrStopRedrawsAndThenFinishes() throws {
    try withHeldDialog { driver, store, gate in
      let name = try ItemName("acme/SEALED")
      driver.type(unprotecting)
      #expect(gate.waitUntilAsked())
      #expect(driver.redrawn(until: "waiting").contains("Touch"))
      // Neither `j` nor `q` acts, and the dialog is still the one that waits.
      driver.type("jq")
      #expect(!driver.running.finished(within: 0.3))
      // A change of size redraws it, with the same words.
      var window = winsize(ws_row: 20, ws_col: 150, ws_xpixel: 0, ws_ypixel: 0)
      #expect(ioctl(driver.primary, TIOCSWINSZ, &window) == 0)
      #expect(driver.redrawn(until: "waiting").contains("Touch"))
      #expect(try store.open().item(name).document?.exposure == .protected)
      gate.release()
      #expect(eventually { (try? store.open().item(name).document?.exposure) == .inject })
      #expect(driver.redrawn(until: "edited").contains("acme/SEALED"))
      #expect(holds(Self.madeUpValue, in: store, of: "acme/SEALED"), "the value differs")
      // The selection is where it was: `j` did not move it to the item below.
      #expect(waitsForTheSelection(of: "SEALED", driver))
      driver.type("q")
      driver.expectLeft()
      #expect(!wroteAny(of: [Self.madeUpValue], to: driver), "the interface wrote a piece of the value")
    }
  }

  @Test func leavesWhileTheDialogWaitsOnControlC() throws {
    try withHeldDialog { driver, store, gate in
      driver.type(unprotecting)
      #expect(gate.waitUntilAsked())
      #expect(driver.redrawn(until: "waiting").contains("Touch"))
      driver.type("\u{03}")
      driver.expectLeft()
      let item = try store.open().item(ItemName("acme/SEALED"))
      #expect(item.document?.exposure == .protected)
      #expect(!wroteAny(of: [Self.madeUpValue], to: driver), "the interface wrote a piece of the value")
    }
  }
}
