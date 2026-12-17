import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowCLI

/// What a form refuses, or does not open for, on a pseudo-terminal.
extension SignalSuites.InterfaceTests {
  @Test func vOnAProtectedItemOpensNoFormWhereTheStoreKeysAreAnotherMacs() throws {
    try withTestStore { store in
      let creator = SoftwareMacKeys(mac: 1)
      try setUpTier(of: store, keys: creator)
      let input = FakeInput(standardInput: Array("not-a-real-token".utf8))
      #expect(
        run(["set", "acme/SEALED", "--exposure", "protected"], store: store, input: input, keys: creator).code == 0)
      try withInterface(testContext(store: store, keys: SoftwareMacKeys(mac: 2))) { driver, _ in
        driver.type("ljv")
        // The reason is a red run of the bottom line, and no form opened over the panes.
        let screen = driver.redrawn(until: "changed")
        #expect(screen.contains("the store's keys are another Mac's, or were changed"))
        #expect(!screen.contains("ctrl-s"))
        driver.type("q")
        driver.expectLeft()
      }
    }
  }

  @Test func theValueTakesNoKeyUntilTheNameIsFinishedAndNothingOfItIsWritten() throws {
    try withSeededInterface { driver, store, _ in
      // The value comes first, while the name is still the folder: it is not taken, and the row says so.
      driver.type("n" + String(repeating: "\t", count: 8) + Self.madeUpValue)
      let locked = driver.redrawn(until: "above")
      #expect(locked.contains("fix the rows above first") && !locked.contains("typed"))
      driver.type("\u{1B}")
      #expect(driver.redrawn(until: "filter").contains("reload"))
      driver.type("q")
      driver.expectLeft()
      let items = try store.open().items()
      #expect(items.count == 2)
      #expect(!wroteAny(of: [Self.madeUpValue], to: driver), "the interface wrote a piece of the value")
    }
  }
}
