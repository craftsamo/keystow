import Foundation
import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowCLI

/// `keystow recover` in a store that holds damaged items: it names them and recovers the others.
@Suite struct RecoverDamageTests: RecoverySuite {
  /// Puts what `change` makes of the file inside the armor of the item's sealed value in its place.
  private func damage(_ name: String, in store: TestStore, _ change: (inout [UInt8]) throws -> Void) throws {
    let lines = try sealed(name, in: store).text.split(separator: "\n").map(String.init)
    var file = [UInt8](try #require(Data(base64Encoded: lines.dropFirst().dropLast().joined())))
    try change(&file)
    let body = Data(file).base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
    let text = "\(lines[0])\n\(body)\n\(lines[lines.count - 1])\n"
    _ = try SealedValue(text: text)
    try store.open().update(try ItemName(name), value: try SecretValue(Array(text.utf8)))
  }

  /// Changes the character of the header at `index`, which begins a line of base64, to another of its alphabet.
  private func change(_ file: inout [UInt8], at index: Int) {
    file[index] = file[index] == UInt8(ascii: "A") ? UInt8(ascii: "B") : UInt8(ascii: "A")
  }

  private func damagePayload(of name: String, in store: TestStore) throws {
    try damage(name, in: store) { file in file[file.count - 1] ^= 1 }
  }

  private func damageHeaderMAC(of name: String, in store: TestStore) throws {
    try damage(name, in: store) { file in
      let line = try #require(file.firstRange(of: Array("\n--- ".utf8)))
      change(&file, at: line.upperBound)
    }
  }

  private func damageRecoveryStanza(of name: String, in store: TestStore) throws {
    try damage(name, in: store) { file in
      let stanza = try #require(file.firstRange(of: Array("\n-> mlkem768x25519 ".utf8)))
      let end = try #require(file[stanza.upperBound...].firstIndex(of: UInt8(ascii: "\n")))
      change(&file, at: end + 1)
    }
  }

  @Test(arguments: [UInt8(1), 2])
  func namesDamagedItemsAndRecoversTheOthers(mac: UInt8) throws {
    try withTestStore { store in
      let other = SoftwareMacKeys()
      let recovery = try setUpTier(of: store, keys: other)
      for name in ["keys/MAC", "keys/PAYLOAD", "keys/SEED"] { protect(name, in: store, keys: other) }
      try damageHeaderMAC(of: "keys/MAC", in: store)
      try damagePayload(of: "keys/PAYLOAD", in: store)
      let unsealed = try SecretValue(Array("not a sealed value".utf8))
      try store.open().add(try ItemName("keys/NONE"), value: unsealed, document: ItemDocument(exposure: .protected))
      let before = try ["keys/MAC", "keys/PAYLOAD"].map { name in try sealed(name, in: store) }

      // A damaged item is left also where this Mac's keys are the store's, since no key opens it.
      let keys = SoftwareMacKeys(mac: mac)
      let input = typing(recovery)
      let result = run(["recover"], store: store, input: input, keys: keys)
      #expect(result.code == 11 && result.output.isEmpty && input.prompts == 1)
      let named = damaged("keys/MAC") + damaged("keys/NONE") + damaged("keys/PAYLOAD")
      #expect(result.error == named + made(1) + "keystow: left 3 protected items as they were\n")
      #expect(try ["keys/MAC", "keys/PAYLOAD"].map { name in try sealed(name, in: store) } == before)
      #expect(try store.open().value(of: try ItemName("keys/NONE")) == unsealed)
      #expect(run(["get", "keys/SEED"], store: store, keys: keys).output == phrase)
    }
  }

  @Test func namesADamagedItemOnceAndAlsoWhereItChangesNothing() throws {
    try withTestStore { store in
      let other = SoftwareMacKeys()
      let (old, new) = try cutShort(store, keys: other)
      try damagePayload(of: "keys/PHRASE", in: store)
      let record = try store.open().protectionRecord()

      // The damage of an item shows once a key that fits it is typed.
      let stranger = try RecoveryKey()
      let none = run(
        ["recover"], store: store, input: typing(stranger, thenReturn: true), keys: SoftwareMacKeys(mac: 2))
      #expect(none.code == 11 && none.error == closed("keys/PHRASE") + closed("keys/SEED"))
      let cancelled = recover(store, keys: SoftwareMacKeys(mac: 2), typing: new)
      #expect(cancelled.code == 3)
      #expect(cancelled.error == damaged("keys/PHRASE") + closed("keys/SEED") + "keystow: cancelled\n")
      #expect(try store.open().protectionRecord() == record)

      let both = run(["recover"], store: store, input: typing(new, old), keys: SoftwareMacKeys(mac: 2))
      #expect(both.code == 11)
      #expect(both.error == damaged("keys/PHRASE") + closed("keys/SEED") + made(1) + storeKeyTyped(2, of: 2) + leftOne)
    }
  }

  @Test func countsAnItemWhoseRecoveryStanzaWasChangedAsOneThatNoKeyOpens() throws {
    try withTestStore { store in
      let other = SoftwareMacKeys()
      let recovery = try setUpTier(of: store, keys: other)
      protect("keys/PHRASE", in: store, keys: other)
      protect("keys/SEED", in: store, keys: other)
      try damageRecoveryStanza(of: "keys/PHRASE", in: store)
      let held = try sealed("keys/PHRASE", in: store)
      let result = run(
        ["recover"], store: store, input: typing(recovery, thenReturn: true), keys: SoftwareMacKeys(mac: 2))
      #expect(result.code == 11 && result.error == closed("keys/PHRASE") + made(1) + leftOne)
      #expect(try sealed("keys/PHRASE", in: store) == held)
    }
  }

  @Test func namesAsDamagedWhatItsOwnKeysDoNotOpenAndTriesTheRestAgain() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      let (old, new) = try cutShort(store, keys: keys)
      try protect("keys/THIRD", sealedTo: new, in: store, keys: keys)
      try damageRecoveryStanza(of: "keys/PHRASE", in: store)
      let left = try sealed("keys/PHRASE", in: store)
      let result = run(["recover"], store: store, input: typing(old, thenReturn: true), keys: keys)
      #expect(keys.reasons == ["recover 2 protected items", "recover the protected item keys/THIRD"])
      #expect(result.code == 11)
      let named = closed("keys/PHRASE") + closed("keys/THIRD") + damaged("keys/PHRASE")
      #expect(result.error == named + made(2) + leftOne)
      #expect(try sealed("keys/PHRASE", in: store) == left)
      #expect(run(["get", "keys/THIRD"], store: store, keys: keys).output == phrase)
    }
  }
}
