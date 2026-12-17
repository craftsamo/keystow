import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowCLI

/// `d` on a pseudo-terminal, over a throwaway store: the box asks, and `y` removes the item through the code of `rm`.
extension SignalSuites.InterfaceTests {
  /// A store of the items `acme/REFERRER`, which refers to `acme/TOKEN`, and `acme/TOKEN`, with the interface over it.
  private func withReferredItem(_ body: (Driver, TestStore) throws -> Void) throws {
    try withTestStore { store in
      stored("acme/TOKEN", in: store)
      stored("acme/REFERRER", ["--ref", "source=acme/TOKEN"], in: store)
      try withInterface(testContext(store: store)) { driver, _ in try body(driver, store) }
    }
  }

  @Test func removesAnItemThatAnotherReferToWithTheWarningAndSelectsTheRowBefore() throws {
    try withReferredItem { driver, store in
      // The folder opens, and the second item in it is the token. The box names the item that refers to it.
      driver.type("ljjd")
      let asked = driver.redrawn(until: "cancel")
      #expect(asked.contains("acme/TOKEN?") && asked.contains("acme/REFERRER") && asked.contains("referred"))
      driver.type("y")
      #expect(
        eventually {
          let names = (try? store.open().items().map(\.name.rawValue)) ?? []
          return names == ["acme/REFERRER"]
        })
      // The warning is the command's, in the bottom line, and the box is gone.
      let warned = driver.redrawn(until: "warning:")
      #expect(warned.contains("warning:") && warned.contains("removed"))
      #expect(!driver.redrawn(until: "warning:").contains("cancel"))
      #expect(waitsForTheSelection(of: "REFERRER", driver))
      driver.type("q")
      driver.expectLeft()
    }
  }

  @Test func leavesTheItemWhereEscapeOrNCancelsTheBox() throws {
    try withReferredItem { driver, store in
      driver.type("ljjd\u{1B}")
      #expect(driver.redrawn(until: "filter").contains("reload"))
      driver.type("dn")
      #expect(driver.redrawn(until: "filter").contains("reload"))
      let names = try store.open().items().map(\.name.rawValue)
      #expect(names == ["acme/REFERRER", "acme/TOKEN"])
      driver.type("q")
      driver.expectLeft()
    }
  }
}
