import Foundation
import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowCLI

/// `m` on a pseudo-terminal, over a throwaway store: an item or a folder is renamed through the code of `mv`, and the
/// selection follows it.
extension SignalSuites.InterfaceTests {
  /// Whether the row that the tree selects, drawn in reverse, holds `text`, as in a full redraw.
  func selects(_ text: String, in screen: String) -> Bool {
    screen.range(of: "\u{1B}\\[7m[ ▸▾]*" + NSRegularExpression.escapedPattern(for: text), options: .regularExpression)
      != nil
  }

  /// Waits for a redraw in which the tree selects `text`.
  func waitsForTheSelection(of text: String, _ driver: Driver) -> Bool {
    eventuallyBy { deadline in selects(text, in: driver.redrawn(until: text, by: deadline)) }
  }

  /// The names of the items that `store` holds, in the order of `ls`.
  func itemNames(in store: TestStore) throws -> [String] {
    try store.open().items().map(\.name.rawValue)
  }

  @Test func renamesAnItemThatAnotherReferToAndRewritesTheReferenceAndSelectsTheNewName() throws {
    try withTestStore { store in
      stored("acme/TOKEN", in: store)
      stored("acme/REFERRER", ["--ref", "source=acme/TOKEN"], in: store)
      try withInterface(testContext(store: store)) { driver, _ in
        // The folder opens, and the second item in it is the token.
        driver.type("ljjm\u{15}acme/RENAMED\r")
        let renamed = try ItemName("acme/RENAMED")
        let reference = try FieldKey("source")
        #expect(
          eventually {
            let fields = (try? store.open().item(ItemName("acme/REFERRER")).document?.fields) ?? [:]
            return fields[reference] == .reference(renamed)
          })
        #expect(holds("not-a-real-token", in: store, of: "acme/RENAMED"), "the value differs")
        let names = try itemNames(in: store)
        #expect(names == ["acme/REFERRER", "acme/RENAMED"])
        #expect(driver.redrawn(until: "moved").contains("moved"))
        #expect(waitsForTheSelection(of: "RENAMED", driver))
        driver.type("q")
        driver.expectLeft()
      }
    }
  }

  @Test func renamesAFolderWithEveryItemInItAndSelectsTheNewFolder() throws {
    try withSeededInterface { driver, store, _ in
      driver.type("m\u{15}site/\r")
      #expect(
        eventually {
          let names = (try? itemNames(in: store)) ?? []
          return names == ["site/LINKED", "site/PLAIN"]
        })
      #expect(holds("not-a-real-token", in: store, of: "site/LINKED"), "the value differs")
      #expect(driver.redrawn(until: "moved").contains("moved"))
      #expect(waitsForTheSelection(of: "site/", driver))
      driver.type("q")
      driver.expectLeft()
    }
  }

  @Test func refusesANameThatIsTakenAndLeavesTheFormOpenUntilEscape() throws {
    try withSeededInterface { driver, store, _ in
      driver.type("ljm\u{15}acme/PLAIN")
      #expect(driver.redrawn(until: "already").contains("acme/PLAIN:"))
      driver.type("\r")
      let names = try itemNames(in: store)
      #expect(names == ["acme/LINKED", "acme/PLAIN"])
      driver.type("\u{1B}")
      #expect(driver.redrawn(until: "filter").contains("reload"))
      driver.type("q")
      driver.expectLeft()
    }
  }
}
