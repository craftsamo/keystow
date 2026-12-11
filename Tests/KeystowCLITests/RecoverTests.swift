import Foundation
import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowCLI

/// `keystow recover` (decision 0006): a Mac whose keys do not open a store's protected values gets keys of its own,
/// with the recovery key.
@Suite struct RecoverTests: TierSuite {
  /// A terminal whose owner types `key`.
  private func typing(_ key: RecoveryKey) -> FakeInput {
    FakeInput(terminal: [.answer(.line(Array(key.text.utf8)))])
  }

  /// Runs `recover` on a Mac whose keys are `keys`, with `key` typed at its terminal.
  private func recover(_ store: TestStore, keys: SoftwareMacKeys, typing key: RecoveryKey) -> Run {
    run(["recover"], store: store, input: typing(key), keys: keys)
  }

  @Test func makesKeysForThisMacAndSealsEveryProtectedValueToThem() throws {
    try withTestStore { store in
      // A store as another Mac left it: its keys, two protected items and one that is not.
      let other = SoftwareMacKeys()
      let recovery = try setUpTier(of: store, keys: other)
      protect("keys/PHRASE", in: store, keys: other)
      protect("keys/SEED", in: store, keys: other)
      #expect(run(["set", "acme/TOKEN"], store: store, input: piped("not-a-real-token"), keys: other).code == 0)
      let before = try #require(try store.open().protectionRecord())

      let keys = SoftwareMacKeys(mac: 2)
      #expect(run(["get", "keys/PHRASE"], store: store, keys: keys).code == 7)
      let input = typing(recovery)
      let result = run(["recover"], store: store, input: input, keys: keys)
      #expect(result.code == 0 && result.output.isEmpty)
      #expect(result.error == "keystow: made keys for this Mac, and sealed 2 protected items to them\n")
      // One prompt, no screen and no dialog.
      #expect(input.prompts == 1 && input.shown.isEmpty && keys.reasons.isEmpty)

      // The record names keys that are this Mac's own, and the recovery key that it named.
      let after = try #require(try store.open().protectionRecord())
      #expect(keys.areOwn(after.keys) && !other.areOwn(after.keys))
      #expect(after.recovery == before.recovery)
      // This Mac reads the values after Touch ID now, and the recovery key opens them as before.
      #expect(run(["get", "keys/PHRASE"], store: store, keys: keys).output == phrase)
      #expect(run(["get", "keys/SEED"], store: store, keys: keys).output == phrase)
      #expect(try sealed("keys/SEED", in: store).open(with: recovery).data == Array(phrase.utf8))
      #expect(run(["check"], store: store, keys: keys).code == 0)
      // The other Mac's keys open them no longer, and the item that is not protected is as it was.
      #expect(run(["get", "keys/PHRASE"], store: store, keys: other).code == 7)
      #expect(run(["get", "acme/TOKEN"], store: store, keys: keys).output == "not-a-real-token")
    }
  }

  @Test func recoversProtectedItemsThatHaveNoKeysOnRecord() throws {
    try withTestStore { store in
      let elsewhere = SoftwareMacKeys()
      let recovery = try RecoveryKey()
      let sealed = try SealedValue.seal(
        try SecretValue(Array(phrase.utf8)), to: try elsewhere.publicKeys(of: try elsewhere.make()),
        recovery: recovery.recipient)
      try store.open().add(
        try ItemName("keys/PHRASE"), value: sealed.itemData, document: ItemDocument(exposure: .protected))
      let keys = SoftwareMacKeys(mac: 2)
      let result = recover(store, keys: keys, typing: recovery)
      #expect(result.code == 0)
      #expect(result.error == "keystow: made keys for this Mac, and sealed 1 protected item to them\n")
      #expect(run(["get", "keys/PHRASE"], store: store, keys: keys).output == phrase)
    }
  }

  @Test func givesANewStoreARecoveryKeyThatExists() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      let recovery = try RecoveryKey()
      let result = recover(store, keys: keys, typing: recovery)
      #expect(result.code == 0 && result.error == "keystow: made keys for this Mac\n")
      let record = try #require(try store.open().protectionRecord())
      #expect(record.recovery == recovery.recipient && keys.areOwn(record.keys))
      protect("keys/PHRASE", in: store, keys: keys)
      #expect(try sealed("keys/PHRASE", in: store).open(with: recovery).data == Array(phrase.utf8))
    }
  }

  @Test func namesEachItemThatTheKeyDoesNotOpenAndChangesNothing() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      let recovery = try setUpTier(of: store, keys: keys)
      protect("keys/PHRASE", in: store, keys: keys)
      // A second item is sealed to another recovery key, as after a replacement that stopped part way.
      let record = try #require(try store.open().protectionRecord())
      try store.open().setProtectionRecord(ProtectionRecord(keys: record.keys, recovery: try RecoveryKey().recipient))
      protect("keys/SEED", in: store, keys: keys)
      let before = try store.open().protectionRecord()
      let sealedBefore = try sealed("keys/SEED", in: store)

      let one = recover(store, keys: SoftwareMacKeys(mac: 2), typing: recovery)
      #expect(one.code == 11 && one.output.isEmpty)
      #expect(one.error == "keystow: keys/SEED: the recovery key does not open the item\n")
      let neither = recover(store, keys: SoftwareMacKeys(mac: 2), typing: try RecoveryKey())
      #expect(neither.code == 11)
      #expect(
        neither.error == """
          keystow: keys/PHRASE: the recovery key does not open the item
          keystow: keys/SEED: the recovery key does not open the item

          """)
      #expect(try store.open().protectionRecord() == before)
      #expect(try sealed("keys/SEED", in: store) == sealedBefore)
    }
  }

  @Test func givesUpOnWhatIsNoKeyOrOnAPromptThatIsClosedWithNothingChanged() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      try setUpTier(of: store, keys: keys)
      protect("keys/PHRASE", in: store, keys: keys)
      let before = try store.open().protectionRecord()
      let wrong = FakeInput.Answer.answer(.line(Array("nonsense".utf8)))
      let refused = run(["recover"], store: store, input: FakeInput(terminal: [wrong, wrong, wrong]), keys: keys)
      #expect(refused.code == 6 && refused.output.isEmpty)
      #expect(run(["recover"], store: store, input: FakeInput(terminal: []), keys: keys).code == 3)
      #expect(try store.open().protectionRecord() == before)
    }
  }

  @Test func needsATerminalAndReadsNoKeyFromStandardInput() throws {
    try withTestStore { store in
      let input = piped("AGE-SECRET-KEY-PQ-1NOTAREALKEY\n")
      let openings = StoreOpenings()
      let result = run(["recover"], store: store, input: input, openings: openings)
      #expect(result.code == 1 && result.error.contains("at a terminal"))
      #expect(input.reads == 0 && input.prompts == 0 && openings.value == 0)
    }
  }

  @Test func isNotRefusedWhileValuesAreNotRevealed() throws {
    try withTestStore { store in
      let input = typing(try RecoveryKey())
      let result = run(["recover"], store: store, input: input, environment: ["KEYSTOW_NO_REVEAL": "1"])
      #expect(result.code == 0 && result.output.isEmpty)
    }
  }

  @Test func asksForNoKeyWhereItCouldNotUseOne() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      let recovery = try setUpTier(of: store, keys: keys)
      protect("keys/PHRASE", in: store, keys: keys)

      // A Mac on which Touch ID cannot be asked for makes no keys.
      let without = SoftwareMacKeys(mac: 2)
      without.unavailable = .noFinger
      let noTouchID = typing(recovery)
      let unavailable = run(["recover"], store: store, input: noTouchID, keys: without)
      #expect(unavailable.code == 7 && unavailable.error.hasPrefix("keystow: Touch ID cannot be asked for: "))
      #expect(noTouchID.prompts == 0)

      // An item of a later format may be protected, for all that this version can tell.
      try store.addItemOfALaterFormat("later")
      let unreadable = typing(recovery)
      let later = run(["recover"], store: store, input: unreadable, keys: keys)
      #expect(later.code == 7 && later.error.hasPrefix("keystow: later: "))
      #expect(unreadable.prompts == 0)
    }
  }
}
