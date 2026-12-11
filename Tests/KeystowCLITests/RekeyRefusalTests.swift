import Foundation
import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowCLI

/// What stops `keystow rekey` (decision 0006): whatever shows without a touch stops it before anyone is asked for
/// one or is shown a key, a dialog that is not approved stops it before a key is shown, and a store that changed
/// while its owner had the key on the screen is left as it is.
@Suite struct RekeyRefusalTests: RekeySuite {
  @Test(arguments: [TouchIDUnavailable.notInReach, .noFinger, .lockedOut])
  func setsNothingUpOnAMacWhereTouchIDCannotBeAskedFor(_ why: TouchIDUnavailable) throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      keys.unavailable = why
      let input = FakeInput(terminal: [.keyShown])
      let result = rekey(store, keys: keys, input)
      #expect(result.code == 7 && result.error.hasPrefix("keystow: Touch ID cannot be asked for: "))
      // Nobody was shown a key for a store that cannot use it.
      #expect(input.shown.isEmpty && !FileManager.default.fileExists(atPath: store.path))
    }
  }

  @Test func showsNoKeyForAStoreThatLostItsFile() throws {
    try withTestStore { store in
      #expect(run(["set", "acme/TOKEN"], store: store, input: piped("not-a-real-token")).code == 0)
      store.removeFile()
      let input = FakeInput(terminal: [.keyShown])
      let result = rekey(store, keys: SoftwareMacKeys(), input)
      #expect(result.code == 7 && result.error.hasPrefix("keystow: the store is unavailable: "))
      #expect(input.shown.isEmpty && !FileManager.default.fileExists(atPath: store.path))
    }
  }

  @Test(arguments: [NotApproved.cancelled, .unanswered, .takenAway, .noMatch])
  func showsNoKeyAndChangesNothingWhenTheDialogIsNotApproved(_ why: NotApproved) throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      rekey(store, keys: keys)
      protect("keys/PHRASE", in: store, keys: keys)
      let record = try store.open().protectionRecord()
      let before = try sealed("keys/PHRASE", in: store)
      keys.answer = .notApproved(why)
      let input = FakeInput(terminal: [.keyShown])
      let result = rekey(store, keys: keys, input)
      #expect(result.code == 3 && result.error.hasPrefix("keystow: not approved: "))
      #expect(input.shown.isEmpty && input.prompts == 0)
      #expect(try store.open().protectionRecord() == record)
      #expect(try sealed("keys/PHRASE", in: store) == before)
    }
  }

  @Test func showsNoKeyWhenTheKeysRefuseAfterAnApproval() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      rekey(store, keys: keys)
      protect("keys/PHRASE", in: store, keys: keys)
      keys.refusesAfterApproval = true
      let input = FakeInput(terminal: [.keyShown])
      let result = rekey(store, keys: keys, input)
      // The old recovery key is what recovers now, and nobody was given a new one in its place.
      #expect(result.code == 7 && result.error.contains("keystow recover"))
      #expect(input.shown.isEmpty)
    }
  }

  @Test func refusesBeforeItAsksForAnythingWhatRecoveryIsFor() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      rekey(store, keys: keys)
      protect("keys/PHRASE", in: store, keys: keys)

      // Another Mac's keys.
      let other = SoftwareMacKeys(mac: 2)
      let elsewhere = FakeInput(terminal: [.keyShown])
      let refused = rekey(store, keys: other, elsewhere)
      #expect(refused.code == 7 && refused.error.contains("keystow recover"))
      #expect(elsewhere.prompts == 0 && other.reasons.isEmpty)

      // A value that is sealed to other keys than the ones that the store names now.
      let record = try #require(try store.open().protectionRecord())
      try store.open().setProtectionRecord(ProtectionRecord(keys: try keys.make(), recovery: record.recovery))
      let input = FakeInput(terminal: [.keyShown])
      let sealedElsewhere = rekey(store, keys: keys, input)
      #expect(sealedElsewhere.code == 7)
      #expect(sealedElsewhere.error.hasPrefix("keystow: keys/PHRASE: ") && sealedElsewhere.error.contains("recover"))
      #expect(input.prompts == 0 && keys.reasons.isEmpty)
    }
  }

  @Test func refusesAStoreWhoseProtectedItemsHaveNoKeysOnRecord() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      let value = try SecretValue(Array(phrase.utf8))
      let sealed = try SealedValue.seal(
        value, to: try keys.publicKeys(of: try keys.make()), recovery: try RecoveryKey().recipient)
      try store.open().add(
        try ItemName("keys/PHRASE"), value: sealed.itemData, document: ItemDocument(exposure: .protected))
      let input = FakeInput(terminal: [.keyShown])
      let result = rekey(store, keys: keys, input)
      #expect(result.code == 7 && result.error.contains("keystow recover"))
      #expect(input.prompts == 0)
      #expect(try store.open().protectionRecord() == nil)
    }
  }

  @Test func refusesAStoreThatHoldsWhatItCannotReadAsProtected() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      rekey(store, keys: keys)
      // A protected item whose data is no sealed value.
      try store.open().add(
        try ItemName("guarded"), value: try SecretValue(Array(phrase.utf8)),
        document: ItemDocument(exposure: .protected))
      let unsealed = rekey(store, keys: keys)
      #expect(unsealed.code == 7 && unsealed.error.hasPrefix("keystow: guarded: "))
      #expect(!unsealed.error.contains(phrase))
      #expect(run(["rm", "guarded"], store: store, keys: keys).code == 0)
      // An item of a later format, which may be protected for all that this version can tell.
      try store.addItemOfALaterFormat("later")
      let later = rekey(store, keys: keys)
      #expect(later.code == 7 && later.error.hasPrefix("keystow: later: "))
    }
  }

  @Test func changesNothingWhenTheStoreChangedWhileTheKeyWasShown() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      rekey(store, keys: keys)
      protect("keys/PHRASE", in: store, keys: keys)
      let record = try store.open().protectionRecord()
      // While the key is on the screen, the item gets another value from elsewhere.
      let input = ChangingTheStore(typing: FakeInput(terminal: [.keyShown])) {
        let set = run(["set", "keys/PHRASE", "--replace"], store: store, input: piped("another phrase"), keys: keys)
        #expect(set.code == 0)
      }
      let result = run(["rekey"], store: store, input: input, environment: terminal, keys: keys)
      #expect(result.code == 1 && result.output.isEmpty)
      #expect(
        result.error == """
          keystow: the store's keys or its protected items changed meanwhile, so nothing is changed
          keystow: the recovery key was not recorded, so it opens nothing of this store

          """)
      #expect(try store.open().protectionRecord() == record)
      #expect(run(["get", "keys/PHRASE"], store: store, keys: keys).output == "another phrase")
    }
  }

  @Test func setsNothingUpWhenAnotherRunDidMeanwhile() throws {
    try withTestStore { store throws in
      let keys = SoftwareMacKeys()
      // While the key is on the screen, another run of the command sets the tier up.
      var others: ProtectionRecord?
      let input = ChangingTheStore(typing: FakeInput(terminal: [.keyShown])) {
        #expect(rekey(store, keys: keys).code == 0)
        others = try? store.open().protectionRecord()
      }
      let result = run(["rekey"], store: store, input: input, environment: terminal, keys: keys)
      #expect(result.code == 1)
      #expect(result.error.contains("changed meanwhile") && result.error.contains("was not recorded"))
      // The store's keys and its recovery key are the other run's.
      #expect(others != nil)
      #expect(try store.open().protectionRecord() == others)
    }
  }
}

/// A terminal whose screens are answered by `typing`, while something else changes the store: `change` runs each
/// time a screen is up, before the answer is typed.
private final class ChangingTheStore: InputSource, @unchecked Sendable {
  private let typing: FakeInput
  private let change: () -> Void

  init(typing: FakeInput, _ change: @escaping () -> Void) {
    self.typing = typing
    self.change = change
  }

  var isTerminal: Bool { typing.isTerminal }
  func readAll() throws -> [UInt8] { try typing.readAll() }
  func prompt(_ message: String) throws -> PromptAnswer { try typing.prompt(message) }

  func show(_ text: String, prompt message: String) throws -> PromptAnswer {
    change()
    return try typing.show(text, prompt: message)
  }
}
