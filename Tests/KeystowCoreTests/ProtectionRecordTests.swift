import Foundation
import KeystowTestSupport
import Security
import Testing

@testable import KeystowCore

/// `ProtectionRecord` and `RecoveryReplacement` as bytes, and where the store keeps them. Every store lives in a
/// throwaway directory, and what stands for keys of the Secure Enclave is made-up bytes: a record only carries them.
@Suite struct ProtectionRecordTests {
  /// A record whose key representations are made-up bytes, and whose recovery key is made for the test.
  private func record(_ seed: UInt8 = 1) throws -> ProtectionRecord {
    ProtectionRecord(
      keys: MacKeyRepresentations(
        curve: (0..<200).map { UInt8(truncatingIfNeeded: $0) &+ seed },
        lattice: (0..<300).map { UInt8(truncatingIfNeeded: $0 &* 3) &+ seed }),
      recovery: try RecoveryKey().recipient)
  }

  private func object(_ record: ProtectionRecord) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: Data(record.encoded())) as? [String: Any])
  }

  private func bytes(_ object: [String: Any]) throws -> [UInt8] {
    Array(try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]))
  }

  @Test func readsBackWhatItWrote() throws {
    let record = try record()
    #expect(ProtectionRecord(decoding: record.encoded()) == record)
  }

  @Test func writesItsFormatTheKeysInBase64AndTheRecoveryKeysPublicHalf() throws {
    let record = try record()
    let object = try object(record)
    #expect(Set(object.keys) == ["v", "curve", "lattice", "recovery"])
    #expect(object["v"] as? Int == 1)
    #expect(object["curve"] as? String == Data(record.keys.curve).base64EncodedString())
    #expect(object["lattice"] as? String == Data(record.keys.lattice).base64EncodedString())
    #expect(object["recovery"] as? String == record.recovery.text)
    // The same record is always the same bytes.
    #expect(record.encoded() == record.encoded())
    #expect(String(decoding: record.encoded(), as: UTF8.self).hasPrefix(#"{"curve":""#))
  }

  @Test func doesNotReadWhatThisVersionDoesNotKnow() throws {
    let good = try object(record())
    let edits: [(inout [String: Any]) -> Void] = [
      { $0["v"] = 2 },
      { $0["v"] = "1" },
      { $0["v"] = 1.5 },
      { $0["v"] = true },
      { $0["v"] = nil },
      { $0["more"] = "x" },
      { $0["curve"] = nil },
      { $0["curve"] = "" },
      { $0["curve"] = "AB==" },
      { $0["lattice"] = "not base64" },
      { $0["lattice"] = 7 },
      { $0["recovery"] = "age1pq1qqqq" },
      { $0["recovery"] = nil },
    ]
    for edit in edits {
      var changed = good
      edit(&changed)
      #expect(ProtectionRecord(decoding: try bytes(changed)) == nil)
    }
    #expect(ProtectionRecord(decoding: []) == nil)
    #expect(ProtectionRecord(decoding: Array("[]".utf8)) == nil)
    #expect(ProtectionRecord(decoding: try bytes(good)) != nil)
  }

  @Test func hasNoneInAStoreThatDoesNotExistAndMakesNone() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      #expect(try store.protectionRecord() == nil)
      #expect(!store.exists)
    }
  }

  @Test func hasNoneInAStoreThatOnlyHoldsItems() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      try store.add(
        try ItemName("acme/TOKEN"), value: try SecretValue(Array("not-a-real-token".utf8)),
        document: ItemDocument(exposure: .inject))
      #expect(try store.protectionRecord() == nil)
    }
  }

  @Test func isKeptByTheStoreWhichItsFirstWriteCreates() throws {
    try withTestStore { testStore in
      let record = try record()
      try testStore.open().setProtectionRecord(record)
      #expect(FileManager.default.fileExists(atPath: testStore.path))
      #expect(try testStore.keeper.password(for: testStore.path) != nil)
      // Another process opens the store and reads the record, also after the store was locked.
      #expect(try testStore.open().protectionRecord() == record)
      testStore.lock()
      #expect(try testStore.open().protectionRecord() == record)
    }
  }

  @Test func isReplacedByTheNextOne() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      let first = try record(1)
      let second = try record(2)
      try store.setProtectionRecord(first)
      try store.setProtectionRecord(second)
      #expect(try testStore.open().protectionRecord() == second)
      try store.setProtectionRecord(second)
      #expect(try store.protectionRecord() == second)
    }
  }

  @Test func isNoItemAndIsInNoListing() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      try store.setProtectionRecord(try record())
      #expect(try store.items().isEmpty)
      let name = try ItemName("acme/TOKEN")
      try store.add(
        name, value: try SecretValue(Array("not-a-real-token".utf8)), document: ItemDocument(exposure: .inject))
      #expect(try store.items().map(\.name) == [name])
      #expect(try store.items(directlyIn: try Folder("acme/")).map(\.name) == [name])
      // An item may have the name that the record's account has, and neither is the other.
      let keys = try ItemName("keys")
      try store.add(
        keys, value: try SecretValue(Array("not-a-real-value".utf8)), document: ItemDocument(exposure: .inject))
      try store.remove(keys)
      #expect(try store.protectionRecord() != nil)
    }
  }

  @Test func isRefusedWhenThisVersionCannotReadIt() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      var later = try object(record())
      later["v"] = 2
      try store.setProtectionRecord(try record())
      try testStore.writeKeysRecord(try bytes(later))
      #expect(throws: KeystowError.keysRecordUnreadable) { try testStore.open().protectionRecord() }
      #expect(KeystowError.keysRecordUnreadable.exitCode == 7)
      // Writing a record of this version takes its place.
      let record = try record()
      try testStore.open().setProtectionRecord(record)
      #expect(try testStore.open().protectionRecord() == record)
    }
  }

  private func replacement() throws -> RecoveryReplacement {
    RecoveryReplacement(recovery: try RecoveryKey().recipient)
  }

  /// Puts `bytes` where the store keeps its note of a replacement, which it must have.
  private func overwriteNote(_ bytes: [UInt8], in store: Store) throws {
    let keychain = try #require(try store.keychain())
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Store.protectionService,
      kSecAttrAccount as String: Store.replacementAccount, kSecMatchSearchList as String: [keychain],
    ]
    let changes: [String: Any] = [kSecValueData as String: Data(bytes)]
    #expect(SecItemUpdate(query as CFDictionary, changes as CFDictionary) == errSecSuccess)
  }

  @Test func writesAReplacementAsItsFormatAndThePublicHalfOfTheNewKey() throws {
    let replacement = try replacement()
    let encoded = String(decoding: replacement.encoded(), as: UTF8.self)
    #expect(encoded == #"{"recovery":"\#(replacement.recovery.text)","v":1}"#)
    #expect(RecoveryReplacement(decoding: replacement.encoded()) == replacement)
  }

  @Test func doesNotReadAReplacementThatThisVersionDoesNotKnow() throws {
    let replacement = try replacement()
    let good: [String: Any] = ["v": 1, "recovery": replacement.recovery.text]
    let edits: [(inout [String: Any]) -> Void] = [
      { $0["v"] = 2 },
      { $0["v"] = "1" },
      { $0["v"] = 1.5 },
      { $0["v"] = true },
      { $0["v"] = nil },
      { $0["more"] = "x" },
      { $0["recovery"] = "age1pq1qqqq" },
      { $0["recovery"] = 7 },
      { $0["recovery"] = nil },
    ]
    for edit in edits {
      var changed = good
      edit(&changed)
      #expect(RecoveryReplacement(decoding: try bytes(changed)) == nil)
    }
    #expect(RecoveryReplacement(decoding: []) == nil)
    #expect(RecoveryReplacement(decoding: Array("[]".utf8)) == nil)
    #expect(RecoveryReplacement(decoding: try bytes(good)) == replacement)
  }

  @Test func keepsTheNoteOfAReplacementUntilItIsEnded() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      // A store that does not exist has no note, and neither reading nor ending one makes the store.
      #expect(try store.recoveryReplacement() == nil && store.unfinishedReplacement() == nil)
      try store.endRecoveryReplacement()
      #expect(!store.exists)

      let first = try replacement()
      try store.beginRecoveryReplacement(first)
      #expect(try testStore.open().recoveryReplacement() == first)
      let second = try replacement()
      try store.beginRecoveryReplacement(second)
      testStore.lock()
      #expect(try testStore.open().recoveryReplacement() == second)
      try store.endRecoveryReplacement()
      #expect(try testStore.open().recoveryReplacement() == nil)
      try store.endRecoveryReplacement()
      #expect(try store.recoveryReplacement() == nil)
    }
  }

  @Test func keepsTheNoteBesideTheRecordAndTheItemsAndInNoListing() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      let record = try record()
      try store.setProtectionRecord(record)
      let name = try ItemName("replacement")
      let value = try SecretValue(Array("not-a-real-value".utf8))
      try store.add(name, value: value, document: ItemDocument(exposure: .inject))

      try store.beginRecoveryReplacement(try replacement())
      #expect(try store.items().map(\.name) == [name])
      #expect(try store.protectionRecord() == record)
      #expect(try store.value(of: name) == value)
      try store.endRecoveryReplacement()
      #expect(try store.protectionRecord() == record)
      #expect(try store.value(of: name) == value)
    }
  }

  @Test func refusesANoteThatThisVersionCannotReadAndReplacesOrEndsIt() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      try store.beginRecoveryReplacement(try replacement())
      try overwriteNote(Array(#"{"v":2}"#.utf8), in: store)
      #expect(throws: KeystowError.keysRecordUnreadable) { try testStore.open().recoveryReplacement() }
      #expect(throws: KeystowError.keysRecordUnreadable) { try testStore.open().unfinishedReplacement() }
      let next = try replacement()
      try store.beginRecoveryReplacement(next)
      #expect(try store.recoveryReplacement() == next)
      try overwriteNote(Array("not a note".utf8), in: store)
      try store.endRecoveryReplacement()
      #expect(try store.recoveryReplacement() == nil)
    }
  }

  @Test func countsAReplacementAsUnfinishedUntilTheRecordNamesItsKey() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      let replacement = try replacement()
      try store.beginRecoveryReplacement(replacement)
      #expect(try store.unfinishedReplacement() == replacement)
      var record = try record()
      try store.setProtectionRecord(record)
      #expect(try store.unfinishedReplacement() == replacement)
      record.recovery = replacement.recovery
      try store.setProtectionRecord(record)
      #expect(try store.unfinishedReplacement() == nil)
      #expect(try store.recoveryReplacement() == replacement)

      // What a record that cannot be read names is unknown, which matters only where there is a note.
      try testStore.writeKeysRecord(Array(#"{"v":2}"#.utf8))
      #expect(throws: KeystowError.keysRecordUnreadable) { try testStore.open().unfinishedReplacement() }
      try store.endRecoveryReplacement()
      #expect(try testStore.open().unfinishedReplacement() == nil)
    }
  }
}
