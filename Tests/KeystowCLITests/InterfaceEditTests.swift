import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowCLI

extension ItemName {
  /// The value of a field that refers to the item named `text`.
  fileprivate static func reference(_ text: String) -> FieldValue { .reference(try! ItemName(text)) }
}

/// `e` on a pseudo-terminal, over a throwaway store, with made-up values: the fields and exposure of an item change,
/// through the code of `edit`, and its value is never typed, drawn or changed.
extension SignalSuites.InterfaceTests {
  /// The name of the item that the protected edits are made to.
  private static let sealedName = "acme/SEALED"

  /// A store with a tier of `keys` and the item `acme/SEALED` that holds the made-up value, protected, and the
  /// interface over it, with `keys` as the Mac's.
  private func withProtectedItem(
    keys: SoftwareMacKeys, _ body: (Driver, TestStore) throws -> Void
  ) throws {
    try withTestStore { store in
      try setUpTier(of: store, keys: keys)
      let input = FakeInput(standardInput: Array(Self.madeUpValue.utf8))
      #expect(
        run(["set", Self.sealedName, "--exposure", "protected"], store: store, input: input, keys: keys).code == 0)
      try withInterface(testContext(store: store, keys: keys)) { driver, _ in try body(driver, store) }
    }
  }

  @Test func changesAFieldAndAddsAReferenceToAnItemThatIsMissingWithItsWarning() throws {
    try withSeededInterface { driver, store, _ in
      // The first folder opens, and the first item in it is selected: its form has the type, the exposure, then the
      // description, the url and the account.
      driver.type("lje" + String(repeating: "\t", count: 2) + "a note")
      driver.type(String(repeating: "\t", count: 2) + "\u{12}me/nowhere" + Self.controlS)
      let name = try ItemName("acme/LINKED")
      let nowhere = ItemName.reference("me/nowhere")
      let changed = eventually {
        let fields = (try? store.open().item(name).document?.fields) ?? [:]
        return fields[FieldKey(.description)] == .text("a note") && fields[FieldKey(.account)] == nowhere
      }
      #expect(changed)
      // The warning is the command's, in the bottom line, and the form is closed.
      let warned = driver.redrawn(until: "warning:")
      let closed = driver.redrawn(until: "warning:")
      // What the command warns of is in the bottom line, in the pieces that a frame that changes few cells writes.
      #expect(warned.contains("warning:") && warned.contains("acme/LINKED:") && warned.contains("account"))
      #expect(!closed.contains("ctrl-s"))
      #expect(holds("not-a-real-token", in: store, of: "acme/LINKED"), "the value differs")
      driver.type("q")
      driver.expectLeft()
    }
  }

  @Test func takesAnItemOutOfProtectedWhereTheDialogIsApprovedAndKeepsItsValue() throws {
    let keys = SoftwareMacKeys()
    try withProtectedItem(keys: keys) { driver, store in
      driver.type("lje\t\u{1B}[C" + Self.controlS)
      let name = try ItemName(Self.sealedName)
      #expect(eventually { (try? store.open().item(name).document?.exposure) == .inject })
      #expect(driver.redrawn(until: "edited").contains("acme/SEALED"))
      // The value is what it was, now unsealed, and nothing of it was typed, or drawn.
      #expect(holds(Self.madeUpValue, in: store, of: Self.sealedName), "the value differs")
      #expect(keys.reasons == [Protection.reasonToUnprotect(name)])
      driver.type("q")
      driver.expectLeft()
      #expect(!wroteAny(of: [Self.madeUpValue], to: driver), "the interface wrote a piece of the value")
    }
  }

  @Test func keepsAnItemProtectedAndTheFormOpenWhereTheDialogIsRefused() throws {
    let keys = SoftwareMacKeys()
    keys.answer = .notApproved(.cancelled)
    try withProtectedItem(keys: keys) { driver, store in
      driver.type("lje\t\u{1B}[C" + Self.controlS)
      let screen = driver.redrawn(until: "cancelled")
      #expect(screen.contains("not approved: the Touch ID dialog was cancelled") && screen.contains("edit"))
      let name = try ItemName(Self.sealedName)
      #expect(try store.open().item(name).document?.exposure == .protected)
      #expect(!holds(Self.madeUpValue, in: store, of: Self.sealedName), "the value is stored unsealed")
      // The form takes keys again: the answer is yes the next time.
      keys.answer = .approved
      driver.type(Self.controlS)
      #expect(eventually { (try? store.open().item(name).document?.exposure) == .inject })
      #expect(driver.redrawn(until: "edited").contains("acme/SEALED"))
      #expect(holds(Self.madeUpValue, in: store, of: Self.sealedName), "the value differs")
      driver.type("q")
      driver.expectLeft()
      #expect(!wroteAny(of: [Self.madeUpValue], to: driver), "the interface wrote a piece of the value")
    }
  }

  @Test func saysThatNothingChangedAndLeavesTheItemAsItWas() throws {
    try withSeededInterface { driver, store, _ in
      driver.type("lje" + Self.controlS)
      #expect(
        driver.redrawn(until: "nothing").contains("changed") && !driver.redrawn(until: "nothing").contains("ctrl-s"))
      let items = try store.open().items()
      #expect(items.count == 2)
      driver.type("q")
      driver.expectLeft()
    }
  }
}
