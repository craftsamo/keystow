import Foundation
import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowCLI

/// The forms of `n` and `v` on a pseudo-terminal, over a throwaway store, with made-up values: each is stored as typed
/// or pasted, and none of what the interface writes to the terminal holds a byte of it.
extension SignalSuites.InterfaceTests {
  /// A made-up value, which belongs to no account.
  static let madeUpValue = "Zq7#vK9!xW2~pL4"
  static let controlS = "\u{13}"
  static let right = "\u{1B}[C"

  /// A value pasted as the terminal brackets a paste.
  func pasted(_ text: String) -> String { "\u{1B}[200~" + text + "\u{1B}[201~" }

  /// Whether the item `name` holds exactly `expected`. It is compared here, so that a failure says only that the value
  /// differs.
  func holds(_ expected: String, in store: TestStore, of name: String) -> Bool {
    guard let value = try? store.open().value(of: ItemName(name)) else { return false }
    return value.data == Array(expected.utf8)
  }

  /// Whether the interface wrote any of `values`, or a piece of one of at least 3 characters, to the terminal.
  func wroteAny(of values: [String], to driver: Driver) -> Bool {
    let written = String(decoding: driver.transcript.value, as: UTF8.self)
    return values.flatMap { $0.pieces() }.contains { written.contains($0) }
  }

  @Test func storesANewItemTypedInAFolderAndSelectsItWithoutWritingTheValue() throws {
    try withSeededInterface { driver, store, _ in
      driver.type("nNEW_TOKEN" + String(repeating: "\t", count: 8) + Self.madeUpValue)
      #expect(driver.redrawn(until: "typed").contains("typed"))
      driver.type(Self.controlS)
      #expect(eventually { holds(Self.madeUpValue, in: store, of: "acme/NEW_TOKEN") }, "the value differs")
      // The message, and the title of the pane of the item that is selected, name it: a redraw has no spaces to match.
      var screen = ""
      #expect(
        eventually {
          screen = driver.redrawn(until: "stored")
          return screen.occurrences(of: "acme/NEW_TOKEN") == 2
        })
      #expect(!screen.contains("ctrl-s"))
      let document = try store.open().item(ItemName("acme/NEW_TOKEN")).document
      #expect(document?.exposure == .inject && document?.fields.isEmpty == true)
      driver.type("q")
      driver.expectLeft()
      #expect(!wroteAny(of: [Self.madeUpValue], to: driver), "the interface wrote a piece of the value")
      // What the transcript holds is what was drawn, so that an empty one proves nothing.
      #expect(wroteAny(of: ["NEW_TOKEN"], to: driver))
    }
  }

  @Test func doesNotStoreAnItemWhoseNameIsTakenSaysWhyAndEscapeClosesTheForm() throws {
    try withSeededInterface { driver, store, _ in
      driver.type("nLINKED" + String(repeating: "\t", count: 8) + Self.madeUpValue + Self.controlS)
      // The focus goes back to the name, whose reason shows.
      #expect(driver.redrawn(until: "already").contains("acme/LINKED:"))
      #expect(holds("not-a-real-token", in: store, of: "acme/LINKED"), "the value differs")
      driver.type("\u{1B}")
      #expect(driver.redrawn(until: "filter").contains("reload"))
      driver.type("q")
      driver.expectLeft()
      let items = try store.open().items()
      #expect(items.count == 2)
      #expect(!wroteAny(of: [Self.madeUpValue], to: driver), "the interface wrote a piece of the value")
    }
  }

  @Test func givesAnItemAPastedValueAndKeepsItsFields() throws {
    try withSeededInterface { driver, store, _ in
      driver.type("lj" + "v" + pasted(Self.madeUpValue + "\n") + Self.controlS)
      #expect(eventually { holds(Self.madeUpValue, in: store, of: "acme/LINKED") }, "the value differs")
      let screen = driver.redrawn(until: "gave")
      #expect(screen.contains(Self.url) && !screen.contains("ctrl-s"))
      let fields = try store.open().item(ItemName("acme/LINKED")).document?.fields
      #expect(fields == [FieldKey(.url): .text(Self.url)])
      driver.type("q")
      driver.expectLeft()
      #expect(!wroteAny(of: [Self.madeUpValue], to: driver), "the interface wrote a piece of the value")
    }
  }

  @Test func refusesAPasteOfSeveralLinesNamingTheItem() throws {
    try withSeededInterface { driver, store, _ in
      let lines = ["Zq7#vK9", "xW2~pL4"]
      driver.type("ljv" + pasted(lines.joined(separator: "\n")))
      // The title of the form and the message name the item.
      #expect(driver.redrawn(until: "several").occurrences(of: "acme/LINKED") == 2)
      driver.type(Self.controlS)
      #expect(driver.redrawn(until: "empty").contains("ctrl-s"))
      #expect(holds("not-a-real-token", in: store, of: "acme/LINKED"), "the value differs")
      driver.type("\u{03}")
      driver.expectLeft()
      #expect(!wroteAny(of: lines, to: driver), "the interface wrote a piece of the value")
    }
  }

  @Test func doesNotStoreAProtectedItemWhereTheStoreCannotSeal() throws {
    try withSeededInterface { driver, store, _ in
      driver.type("nSEALED" + String(repeating: "\t", count: 2) + Self.right + Self.right)
      driver.type(String(repeating: "\t", count: 6) + Self.madeUpValue + Self.controlS)
      // The focus goes back to the exposure, whose reason shows: the last words of ItemForm.cannotProtectProblem.
      #expect(driver.redrawn(until: "yet").contains("protected"))
      #expect(throws: KeystowError.self) { _ = try store.open().item(ItemName("acme/SEALED")) }
      driver.type("\u{03}")
      driver.expectLeft()
      #expect(!wroteAny(of: [Self.madeUpValue], to: driver), "the interface wrote a piece of the value")
    }
  }

  @Test func storesAProtectedItemSealedWhereTheStoreCanSeal() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      try setUpTier(of: store, keys: keys)
      try withInterface(testContext(store: store, keys: keys)) { driver, _ in
        driver.type("nSEALED" + String(repeating: "\t", count: 2) + Self.right + Self.right)
        driver.type(String(repeating: "\t", count: 6) + Self.madeUpValue + Self.controlS)
        #expect(eventually { (try? store.open().item(ItemName("SEALED")).document?.exposure) == .protected })
        #expect(!holds(Self.madeUpValue, in: store, of: "SEALED"), "the value is stored unsealed")
        let name = try ItemName("SEALED")
        _ = try Protection.sealedValue(of: name, in: try store.open().value(of: name))
        #expect(driver.redrawn(until: "stored").contains("SEALED"))
        driver.type("q")
        driver.expectLeft()
        #expect(!wroteAny(of: [Self.madeUpValue], to: driver), "the interface wrote a piece of the value")
      }
    }
  }

  @Test func keepsTheFormWithItsValueWhenTheStoreRefusesAndReadsTheStoreAgain() throws {
    try withSeededInterface { driver, store, _ in
      // The item appears after the interface read the store, so that the form does not know it.
      stored("acme/RACE", in: store)
      driver.type("nRACE" + String(repeating: "\t", count: 8) + Self.madeUpValue + Self.controlS)
      #expect(driver.redrawn(until: "already").contains("ctrl-s"))
      #expect(holds("not-a-real-token", in: store, of: "acme/RACE"), "the value differs")
      driver.type("\u{1B}")
      #expect(driver.redrawn(until: "filter").contains("reload"))
      driver.type("l")
      #expect(driver.redrawn(until: "RACE").contains("LINKED"))
      driver.type("q")
      driver.expectLeft()
      #expect(!wroteAny(of: [Self.madeUpValue], to: driver), "the interface wrote a piece of the value")
    }
  }
}
