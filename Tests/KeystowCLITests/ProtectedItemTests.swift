import Foundation
import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowCLI

/// Protected items through `set`, `get` and `edit` (decision 0006). Every store lives in a throwaway directory, the
/// Mac's keys are keys of software, and no dialog is raised: `SoftwareMacKeys` counts the ones that would be, and a
/// test says what each comes to.
@Suite struct ProtectedItemTests {
  private let phrase = "not a real phrase of words"
  private let armor = "-----BEGIN AGE ENCRYPTED FILE-----"

  private func piped(_ text: String) -> FakeInput { FakeInput(standardInput: Array(text.utf8)) }

  /// A store whose tier is set up, with the keys that stand for its Mac's.
  private func withTier(_ body: (TestStore, SoftwareMacKeys) throws -> Void) throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      try setUpTier(of: store, keys: keys)
      try body(store, keys)
    }
  }

  /// What the store holds for `name`: its document, and its data as text.
  private func held(_ name: String, in store: TestStore) throws -> (document: ItemDocument, data: String) {
    let (document, data) = try store.open().reveal(try ItemName(name))
    return (document, String(decoding: data.data, as: UTF8.self))
  }

  @Test func setStoresAProtectedValueSealedAndAsksForNothing() throws {
    try withTier { store, keys in
      let set = run(
        ["set", "keys/PHRASE", "type=mnemonic-phrase", "--exposure", "protected"], store: store,
        input: piped(phrase), keys: keys)
      #expect(set.code == 0)
      #expect(set.output.isEmpty && set.error.isEmpty)
      let held = try held("keys/PHRASE", in: store)
      #expect(held.document.exposure == .protected)
      #expect(held.data.hasPrefix(armor) && !held.data.contains(phrase))
      #expect(keys.reasons.isEmpty)
    }
  }

  @Test func getOpensAProtectedValueAfterOneDialogThatNamesTheItem() throws {
    try withTier { store, keys in
      #expect(
        run(["set", "keys/PHRASE", "--exposure", "protected"], store: store, input: piped(phrase), keys: keys).code == 0
      )
      let get = run(["get", "keys/PHRASE"], store: store, keys: keys)
      #expect(get.code == 0)
      #expect(get.output == phrase && get.error.isEmpty)
      #expect(keys.reasons == ["read the protected item keys/PHRASE"])
      #expect(run(["get", "keys/PHRASE"], store: store, outputIsTerminal: true, keys: keys).output == phrase + "\n")
      #expect(keys.reasons.count == 2)
    }
  }

  @Test func setRefusesAProtectedValueBeforeTheStoreHasARecoveryKey() throws {
    try withTestStore { store in
      let input = piped(phrase)
      let set = run(["set", "keys/PHRASE", "--exposure", "protected"], store: store, input: input)
      #expect(set.code == 7)
      #expect(set.error.contains("keystow rekey"))
      // The value was not asked for, and nothing was made for the refusal.
      #expect(input.reads == 0)
      #expect(!FileManager.default.fileExists(atPath: store.path))
    }
  }

  @Test func setRefusesAProtectedValueWhereTheKeysAreAnotherMacs() throws {
    try withTier { store, _ in
      let input = piped(phrase)
      let set = run(
        ["set", "keys/PHRASE", "--exposure", "protected"], store: store, input: input, keys: SoftwareMacKeys(mac: 2))
      #expect(set.code == 7)
      #expect(set.error.contains("keystow recover"))
      #expect(input.reads == 0)
      #expect(run(["ls"], store: store).output.isEmpty)
    }
  }

  @Test(arguments: [NotApproved.cancelled, .unanswered, .takenAway, .noMatch])
  func getWritesNothingWhenTheDialogIsNotApproved(_ why: NotApproved) throws {
    try withTier { store, keys in
      #expect(
        run(["set", "keys/PHRASE", "--exposure", "protected"], store: store, input: piped(phrase), keys: keys).code == 0
      )
      keys.answer = .notApproved(why)
      let get = run(["get", "keys/PHRASE"], store: store, keys: keys)
      #expect(get.code == 3)
      #expect(get.output.isEmpty)
      #expect(get.error.hasPrefix("keystow: not approved: "))
      #expect(!get.error.contains(phrase))
    }
  }

  @Test func getRefusesBeforeADialogWhatItCanTellWithoutOne() throws {
    try withTier { store, keys in
      #expect(
        run(["set", "keys/PHRASE", "--exposure", "protected"], store: store, input: piped(phrase), keys: keys).code == 0
      )

      keys.unavailable = .lockedOut
      let locked = run(["get", "keys/PHRASE"], store: store, keys: keys)
      #expect(locked.code == 7 && locked.error.contains("locked after tries that failed"))
      keys.unavailable = nil

      let other = SoftwareMacKeys(mac: 2)
      let elsewhere = run(["get", "keys/PHRASE"], store: store, keys: other)
      #expect(elsewhere.code == 7 && elsewhere.error.contains("keystow recover"))

      #expect(keys.reasons.isEmpty && other.reasons.isEmpty)
      #expect(locked.output.isEmpty && elsewhere.output.isEmpty)
    }
  }

  @Test func getSaysThatRecoveryIsTheWayOnWhenTheKeysRefuseAfterAnApproval() throws {
    try withTier { store, keys in
      #expect(
        run(["set", "keys/PHRASE", "--exposure", "protected"], store: store, input: piped(phrase), keys: keys).code == 0
      )
      keys.refusesAfterApproval = true
      let get = run(["get", "keys/PHRASE"], store: store, keys: keys)
      #expect(get.code == 7 && get.output.isEmpty)
      #expect(get.error.contains("fingers were added or removed") && get.error.contains("keystow recover"))
    }
  }

  @Test func getIsRefusedUnderNoRevealBeforeAnythingIsAskedFor() throws {
    try withTier { store, keys in
      #expect(
        run(["set", "keys/PHRASE", "--exposure", "protected"], store: store, input: piped(phrase), keys: keys).code == 0
      )
      let openings = StoreOpenings()
      let get = run(
        ["get", "keys/PHRASE"], store: store, environment: ["KEYSTOW_NO_REVEAL": "1"], openings: openings, keys: keys)
      #expect(get.code == 8)
      #expect(openings.value == 0 && keys.reasons.isEmpty)
    }
  }

  @Test func getRefusesAProtectedItemThatHoldsNoSealedValue() throws {
    try withTier { store, keys in
      try store.open().add(
        try ItemName("guarded"), value: try SecretValue(Array(phrase.utf8)),
        document: ItemDocument(exposure: .protected))
      let get = run(["get", "guarded"], store: store, keys: keys)
      #expect(get.code == 7 && get.output.isEmpty)
      #expect(get.error.contains("guarded") && !get.error.contains(phrase))
      #expect(keys.reasons.isEmpty)
    }
  }

  @Test func setReplacesAProtectedValueWithoutOpeningTheOldOne() throws {
    try withTier { store, keys in
      #expect(
        run(
          ["set", "keys/PHRASE", "note=first", "--exposure", "protected"], store: store, input: piped(phrase),
          keys: keys
        ).code == 0)
      let before = try held("keys/PHRASE", in: store).data
      #expect(
        run(["set", "keys/PHRASE", "--replace"], store: store, input: piped("another made-up phrase"), keys: keys).code
          == 0)
      let after = try held("keys/PHRASE", in: store)
      #expect(after.document.exposure == .protected && after.data.hasPrefix(armor) && after.data != before)
      #expect(after.document.fields == [try FieldKey("note"): .text("first")])
      #expect(keys.reasons.isEmpty)
      #expect(run(["get", "keys/PHRASE"], store: store, keys: keys).output == "another made-up phrase")
    }
  }

  @Test func setReplacesAProtectedItemWithAnUnprotectedOneAndOpensNothing() throws {
    try withTier { store, keys in
      #expect(run(["set", "a", "--exposure", "protected"], store: store, input: piped(phrase), keys: keys).code == 0)
      #expect(
        run(["set", "a", "--replace", "--exposure", "explicit"], store: store, input: piped("rotated"), keys: keys).code
          == 0)
      let held = try held("a", in: store)
      #expect(held.document.exposure == .explicit && held.data == "rotated")
      #expect(keys.reasons.isEmpty)
    }
  }

  @Test func setProtectsAnItemThatItReplaces() throws {
    try withTier { store, keys in
      #expect(run(["set", "a"], store: store, input: piped("first"), keys: keys).code == 0)
      #expect(
        run(["set", "a", "--replace", "--exposure", "protected"], store: store, input: piped(phrase), keys: keys).code
          == 0)
      let held = try held("a", in: store)
      #expect(held.document.exposure == .protected && held.data.hasPrefix(armor))
      #expect(run(["get", "a"], store: store, keys: keys).output == phrase)
    }
  }

  @Test func editSealsTheValueOfAnItemThatBecomesProtected() throws {
    try withTier { store, keys in
      #expect(run(["set", "a", "type=private-key"], store: store, input: piped(phrase), keys: keys).code == 0)
      let edit = run(["edit", "a", "note=guarded", "--exposure", "protected"], store: store, keys: keys)
      #expect(edit.code == 0 && edit.output.isEmpty && edit.error.isEmpty)
      let held = try held("a", in: store)
      #expect(held.document.exposure == .protected)
      #expect(held.document.fields == [FieldKey(.type): .text("private-key"), try FieldKey("note"): .text("guarded")])
      #expect(held.data.hasPrefix(armor) && !held.data.contains(phrase))
      #expect(keys.reasons.isEmpty)
      #expect(run(["get", "a"], store: store, keys: keys).output == phrase)
    }
  }

  @Test func editOpensTheValueOfAnItemThatStopsBeingProtected() throws {
    try withTier { store, keys in
      #expect(run(["set", "a", "--exposure", "protected"], store: store, input: piped(phrase), keys: keys).code == 0)
      let edit = run(["edit", "a", "--exposure", "explicit"], store: store, keys: keys)
      #expect(edit.code == 0 && edit.output.isEmpty)
      #expect(keys.reasons == ["take the protection off the item a"])
      let held = try held("a", in: store)
      #expect(held.document.exposure == .explicit && held.data == phrase)
    }
  }

  @Test func editLeavesAProtectedItemSealedWhenTheDialogIsNotApproved() throws {
    try withTier { store, keys in
      #expect(run(["set", "a", "--exposure", "protected"], store: store, input: piped(phrase), keys: keys).code == 0)
      let before = try held("a", in: store)
      keys.answer = .notApproved(.cancelled)
      #expect(run(["edit", "a", "note=x", "--exposure", "inject"], store: store, keys: keys).code == 3)
      let after = try held("a", in: store)
      #expect(after.document == before.document && after.data == before.data)
    }
  }

  @Test func editChangesTheFieldsOfAProtectedItemAndAsksForNothing() throws {
    try withTier { store, keys in
      #expect(run(["set", "a", "--exposure", "protected"], store: store, input: piped(phrase), keys: keys).code == 0)
      let before = try held("a", in: store).data
      #expect(run(["edit", "a", "note=kept", "--exposure", "protected"], store: store, keys: keys).code == 0)
      let after = try held("a", in: store)
      #expect(after.data == before)
      #expect(after.document.fields == [try FieldKey("note"): .text("kept")])
      #expect(keys.reasons.isEmpty)
    }
  }

  @Test func editRefusesToProtectBeforeTheStoreHasARecoveryKey() throws {
    try withTestStore { store in
      #expect(run(["set", "a"], store: store, input: piped(phrase)).code == 0)
      let edit = run(["edit", "a", "--exposure", "protected"], store: store)
      #expect(edit.code == 7 && edit.error.contains("keystow rekey"))
      let held = try held("a", in: store)
      #expect(held.document.exposure == .inject && held.data == phrase)
    }
  }

  @Test func listingsSayWhichItemsAreProtectedAndShowNoValue() throws {
    try withTier { store, keys in
      #expect(
        run(["set", "keys/PHRASE", "--exposure", "protected"], store: store, input: piped(phrase), keys: keys).code == 0
      )
      #expect(run(["set", "acme/TOKEN"], store: store, input: piped("not-a-real-token"), keys: keys).code == 0)
      #expect(run(["ls", "--exposure", "protected"], store: store, keys: keys).output == "keys/PHRASE\n")
      #expect(run(["ls"], store: store, keys: keys).output == "acme/TOKEN\nkeys/PHRASE\n")
      let show = run(["show", "keys/PHRASE"], store: store, keys: keys)
      #expect(show.output.contains("exposure: protected") && !show.output.contains(armor))
      let json = run(["ls", "--json"], store: store, keys: keys).output
      #expect(json.contains(#""exposure":"protected""#) && !json.contains("AGE ENCRYPTED"))
      // Renaming and removing open nothing, so they ask for nothing.
      #expect(run(["mv", "keys/PHRASE", "keys/SEED"], store: store, keys: keys).code == 0)
      #expect(run(["get", "keys/SEED"], store: store, keys: keys).output == phrase)
      #expect(keys.reasons == ["read the protected item keys/SEED"])
      #expect(run(["rm", "keys/SEED"], store: store, keys: keys).code == 0)
      #expect(keys.reasons.count == 1)
    }
  }
}
