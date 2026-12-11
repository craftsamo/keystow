import Foundation
import KeystowTestSupport
import Testing

@testable import KeystowCore

/// `ProtectionRecord` as bytes, and where the store keeps it. Every store lives in a throwaway directory, and what
/// stands for keys of the Secure Enclave is made-up bytes: a record only carries them.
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
}
