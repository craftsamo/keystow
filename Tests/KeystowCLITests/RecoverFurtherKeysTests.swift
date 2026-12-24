import Foundation
import KeystowCore
import KeystowTestSupport
import Security
import Testing

@testable import KeystowCLI

/// `keystow recover` in a store whose items are sealed to several recovery keys, as after a replacement that was cut
/// short: it asks for further keys, and leaves what none of them opens.
@Suite struct RecoverFurtherKeysTests: RecoverySuite {
  /// Puts `bytes` in place of the store's note of a replacement, which it must have, as another version would.
  private func overwriteNote(_ bytes: [UInt8], in store: TestStore) throws {
    var keychain: SecKeychain?
    #expect(SecKeychainOpen(store.path, &keychain) == errSecSuccess)
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Store.protectionService,
      kSecAttrAccount as String: Store.replacementAccount, kSecMatchSearchList as String: [try #require(keychain)],
    ]
    let changes: [String: Any] = [kSecValueData as String: Data(bytes)]
    #expect(SecItemUpdate(query as CFDictionary, changes as CFDictionary) == errSecSuccess)
  }

  @Test(arguments: [false, true])
  func recoversWithBothKeysAStoreWhoseReplacementWasCutShort(newFirst: Bool) throws {
    try withTestStore { store in
      let other = SoftwareMacKeys()
      let (old, new) = try cutShort(store, keys: other)
      try note(new, in: store)
      let keys = SoftwareMacKeys(mac: 2)
      let input = newFirst ? typing(new, old) : typing(old, new)
      let result = run(["recover"], store: store, input: input, keys: keys)

      #expect(result.code == 0 && result.output.isEmpty)
      let asked = closed(newFirst ? "keys/SEED" : "keys/PHRASE")
      #expect(result.error == asked + made(2) + storeKeyTyped(newFirst ? 1 : 2, of: 2))
      #expect(input.messages.last == goOnPrompt)
      // Another Mac's keys are asked for no touch.
      #expect(keys.reasons.isEmpty)
      let record = try #require(try store.open().protectionRecord())
      #expect(record.recovery == new.recipient && keys.areOwn(record.keys))
      #expect(try store.open().recoveryReplacement() == nil)
      for name in ["keys/PHRASE", "keys/SEED"] {
        #expect(try sealed(name, in: store).open(with: new).data == Array(phrase.utf8))
        #expect(run(["get", name], store: store, keys: keys).output == phrase)
      }
      #expect(run(["check"], store: store, keys: keys).code == 0)
    }
  }

  @Test func keepsTheKeyThatTheRecordNamesWhereNoNoteNamesOne() throws {
    try withTestStore { store in
      let (old, new) = try cutShort(store, keys: SoftwareMacKeys())
      let keys = SoftwareMacKeys(mac: 2)
      let result = run(["recover"], store: store, input: typing(new, old), keys: keys)
      #expect(result.code == 0 && result.error == closed("keys/SEED") + made(2) + storeKeyTyped(2, of: 2))
      #expect(try store.open().protectionRecord()?.recovery == old.recipient)
      #expect(try sealed("keys/PHRASE", in: store).open(with: old).data == Array(phrase.utf8))
      #expect(run(["check"], store: store, keys: keys).code == 0)
    }
  }

  @Test func makesTheStoresKeyOneThatOpenedSomething() throws {
    try withTestStore { store in
      let other = SoftwareMacKeys()
      let (old, new) = try cutShort(store, keys: other)
      let third = try RecoveryKey()
      try protect("keys/THIRD", sealedTo: third, in: store, keys: other)
      // The note names a key that opens nothing here, and so does the record.
      let record = try #require(try store.open().protectionRecord())
      try store.open().setProtectionRecord(ProtectionRecord(keys: record.keys, recovery: try RecoveryKey().recipient))
      try note(try RecoveryKey(), in: store)

      // The last key that opened something is the one, though a key that opens nothing was typed after it.
      let input = typing(old, new, try RecoveryKey(), thenReturn: true)
      let result = run(["recover"], store: store, input: input, keys: SoftwareMacKeys(mac: 2))
      let asked = closed("keys/PHRASE") + closed("keys/THIRD") + closed("keys/THIRD") + closed("keys/THIRD")
      #expect(result.code == 11 && result.error == asked + made(2) + storeKeyTyped(2, of: 3) + leftOne)
      #expect(input.prompts == 4)
      #expect(try store.open().protectionRecord()?.recovery == new.recipient)

      // Once a further key opens the rest, the key that the record names is still preferred.
      let keys = SoftwareMacKeys(mac: 2)
      let all = run(["recover"], store: store, input: typing(old, third, new), keys: keys)
      #expect(all.code == 0 && all.error.hasSuffix(made(3) + storeKeyTyped(3, of: 3)))
      #expect(try store.open().protectionRecord()?.recovery == new.recipient)
      #expect(run(["check"], store: store, keys: keys).code == 0)
    }
  }

  @Test func prefersTheKeyOfTheNoteAmongThree() throws {
    try withTestStore { store in
      let other = SoftwareMacKeys()
      let (old, new) = try cutShort(store, keys: other)
      let third = try RecoveryKey()
      try protect("keys/THIRD", sealedTo: third, in: store, keys: other)
      try note(new, in: store)
      let keys = SoftwareMacKeys(mac: 2)
      let result = run(["recover"], store: store, input: typing(try RecoveryKey(), third, new, old), keys: keys)
      #expect(result.code == 0 && result.error.hasSuffix(made(3) + storeKeyTyped(3, of: 4)))
      #expect(try store.open().protectionRecord()?.recovery == new.recipient)
      #expect(run(["check"], store: store, keys: keys).code == 0)
    }
  }

  @Test func saysWhichKeyTheStoreHasWhereThatCanBeInDoubt() throws {
    try withTestStore { store in
      let (old, new) = try cutShort(store, keys: SoftwareMacKeys())
      try note(new, in: store)
      // One key, which the note names and the record does not.
      let named = run(["recover"], store: store, input: entering(new, nil), keys: SoftwareMacKeys(mac: 2))
      #expect(named.error == closed("keys/SEED") + made(1) + tookTheTyped + leftOne)
      // The record names it now, so that the replacement is done, though the note is there still.
      let same = run(["recover"], store: store, input: entering(new, nil), keys: SoftwareMacKeys(mac: 5))
      #expect(same.error == closed("keys/SEED") + made(1) + leftOne)
      let another = run(["recover"], store: store, input: entering(old, nil), keys: SoftwareMacKeys(mac: 6))
      #expect(another.error == closed("keys/PHRASE") + made(1) + tookTheTyped + leftOne)
      // A note that this version cannot read.
      try overwriteNote(Array(#"{"v":2}"#.utf8), in: store)
      let unreadable = run(["recover"], store: store, input: entering(old, nil), keys: SoftwareMacKeys(mac: 3))
      #expect(unreadable.error == closed("keys/PHRASE") + made(1) + leftOne)
      // Two keys, of which one opens nothing.
      let two = entering(try RecoveryKey(), old, nil)
      let both = run(["recover"], store: store, input: two, keys: SoftwareMacKeys(mac: 4))
      #expect(both.error.hasSuffix(made(1) + storeKeyTyped(2, of: 2) + leftOne))
    }
  }

  @Test func leavesWhatNoTypedKeyOpensAsItIsAfterAnEmptyLine() throws {
    try withTestStore { store in
      let other = SoftwareMacKeys()
      let (old, new) = try cutShort(store, keys: other)
      try note(new, in: store)
      let left = try sealed("keys/PHRASE", in: store)

      let keys = SoftwareMacKeys(mac: 2)
      let one = run(["recover"], store: store, input: typing(old, thenReturn: true), keys: keys)
      #expect(one.code == 11 && one.output.isEmpty)
      #expect(one.error == closed("keys/PHRASE") + made(1) + keptTheTyped + leftOne)
      #expect(try sealed("keys/PHRASE", in: store) == left)
      #expect(run(["get", "keys/SEED"], store: store, keys: keys).output == phrase)
      #expect(try store.open().protectionRecord()?.recovery == old.recipient)
      #expect(try store.open().recoveryReplacement()?.recovery == new.recipient)

      let both = run(["recover"], store: store, input: typing(old, new), keys: keys)
      #expect(both.code == 0 && both.error == closed("keys/PHRASE") + made(2) + storeKeyTyped(2, of: 2))
      #expect(try store.open().protectionRecord()?.recovery == new.recipient)
      #expect(run(["get", "keys/PHRASE"], store: store, keys: keys).output == phrase)
      #expect(run(["check"], store: store, keys: keys).code == 0)
    }
  }

  @Test func countsTheItemsThatItLeft() throws {
    try withTestStore { store in
      let other = SoftwareMacKeys()
      let (old, new) = try cutShort(store, keys: other)
      try protect("keys/THIRD", sealedTo: new, in: store, keys: other)
      let result = run(["recover"], store: store, input: typing(old, thenReturn: true), keys: SoftwareMacKeys(mac: 2))
      #expect(result.code == 11)
      #expect(result.error.hasSuffix(made(1) + "keystow: left 2 protected items as they were\n"))
    }
  }

  @Test func changesNothingWhenTheQuestionForAnotherKeyIsClosed() throws {
    try withTestStore { store in
      let (old, new) = try cutShort(store, keys: SoftwareMacKeys())
      try note(new, in: store)
      let record = try store.open().protectionRecord()
      let before = try [sealed("keys/PHRASE", in: store), sealed("keys/SEED", in: store)]
      let result = recover(store, keys: SoftwareMacKeys(mac: 2), typing: old)
      #expect(result.code == 3 && result.error == closed("keys/PHRASE") + "keystow: cancelled\n")
      #expect(try store.open().protectionRecord() == record)
      #expect(try [sealed("keys/PHRASE", in: store), sealed("keys/SEED", in: store)] == before)
      #expect(try store.open().recoveryReplacement()?.recovery == new.recipient)
    }
  }

  @Test(arguments: [UInt8(1), 2])
  func changesNothingAndAsksForNoTouchWhenNoKeyOfTheStoreWasTyped(mac: UInt8) throws {
    try withTestStore { store in
      let _ = try cutShort(store, keys: SoftwareMacKeys())
      let record = try store.open().protectionRecord()
      let before = try [sealed("keys/PHRASE", in: store), sealed("keys/SEED", in: store)]
      let input = typing(try RecoveryKey(), thenReturn: true)
      let keys = SoftwareMacKeys(mac: mac)
      let result = run(["recover"], store: store, input: input, keys: keys)
      #expect(result.code == 11 && result.error == closed("keys/PHRASE") + closed("keys/SEED"))
      #expect(keys.reasons.isEmpty)
      #expect(try store.open().protectionRecord() == record)
      #expect(try [sealed("keys/PHRASE", in: store), sealed("keys/SEED", in: store)] == before)
    }
  }
}
