import Foundation
import KeystowCore
import KeystowTestSupport
import Security
import Testing

@testable import KeystowCLI

/// Every command here runs against a store in a throwaway directory, its password in a throwaway keychain.
@Suite struct CheckTests {
  private let token = "not-a-real-token"

  private func stored(_ name: String, _ arguments: [String] = [], in store: TestStore) {
    #expect(run(["set", name] + arguments, store: store, input: FakeInput(standardInput: Array(token.utf8))).code == 0)
  }

  private func document(_ output: String) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any])
  }

  @Test func findsNoProblemInAStoreThatDoesNotExistYet() throws {
    try withTestStore { store throws in
      let check = run(["check"], store: store)
      #expect(check.code == 0)
      #expect(check.output == "store: \(store.path) (absent)\nno problems found\n")
      let json = try document(run(["check", "--json"], store: store).output)
      #expect(json["store"] as? [String: String] == ["path": store.path, "state": "absent"])
      #expect((json["problems"] as? [Any])?.isEmpty == true)
    }
  }

  @Test func findsNoProblemInAStoreWithoutOne() throws {
    try withTestStore { store throws in
      stored("me/email", in: store)
      stored("a", ["expires=2999-12-31", "--ref", "account=me/email"], in: store)
      let check = run(["check"], store: store)
      #expect(check.code == 0)
      #expect(check.output == "store: \(store.path) (unlocked)\nno problems found\n")
    }
  }

  @Test func reportsEveryProblemAndExitsWithNine() throws {
    try withTestStore { store throws in
      stored("a", ["--ref", "account=me/email"], in: store)
      stored("b", ["expires=2000-01-01"], in: store)
      try store.addItemOfALaterFormat("c")
      let check = run(["check"], store: store)
      #expect(check.code == 9)
      #expect(
        check.output.split(separator: "\n").map(String.init) == [
          "store: \(store.path) (unlocked)",
          "problem: a: field account refers to me/email, which does not exist",
          "problem: b: expired on 2000-01-01",
          "problem: c: this version of keystow cannot read it",
        ])
      let json = run(["check", "--json"], store: store)
      #expect(json.code == 9)
      let problems = try #require(try document(json.output)["problems"] as? [[String: String]])
      #expect(
        problems == [
          ["kind": "missing-reference", "item": "a", "field": "account", "target": "me/email"],
          ["kind": "expired", "item": "b", "expires": "2000-01-01"],
          ["kind": "unreadable", "item": "c"],
        ])
      #expect(!check.output.contains(token) && !json.output.contains(token))
    }
  }

  @Test func reportsEachProtectedItemThatThisMacsKeysDoNotOpenAndAsksForNothing() throws {
    try withTestStore { store throws in
      let keys = SoftwareMacKeys()
      try setUpTier(of: store, keys: keys)
      let phrase = FakeInput(standardInput: Array("not a real phrase".utf8))
      #expect(
        run(["set", "keys/PHRASE", "--exposure", "protected"], store: store, input: phrase, keys: keys).code == 0)
      stored("acme/TOKEN", in: store)
      // Sealed to the keys that the store names, which are this Mac's own: nothing to report.
      #expect(run(["check"], store: store, keys: keys).output == "store: \(store.path) (unlocked)\nno problems found\n")

      // The keys of another Mac.
      let elsewhere = run(["check"], store: store, keys: SoftwareMacKeys(mac: 2))
      #expect(elsewhere.code == 9)
      #expect(
        elsewhere.output == """
          store: \(store.path) (unlocked)
          problem: keys/PHRASE: this Mac's keys do not open it: the store's keys are another Mac's, or were changed

          """)
      let json = run(["check", "--json"], store: store, keys: SoftwareMacKeys(mac: 2))
      #expect(json.code == 9)
      let problems = try #require(try document(json.output)["problems"] as? [[String: String]])
      #expect(problems == [["kind": "unopenable", "item": "keys/PHRASE"]])

      // Other keys than the ones that the store names now.
      let record = try #require(try store.open().protectionRecord())
      try store.open().setProtectionRecord(ProtectionRecord(keys: try keys.make(), recovery: record.recovery))
      let other = run(["check"], store: store, keys: keys)
      #expect(other.code == 9)
      #expect(other.output.contains("problem: keys/PHRASE: this Mac's keys do not open it: it is sealed to other keys"))

      // A record of the keys that this version cannot read.
      try store.writeKeysRecord(Array(#"{"v":2}"#.utf8))
      let later = run(["check"], store: store, keys: keys)
      #expect(
        later.code == 9 && later.output.contains("keys/PHRASE: this Mac's keys do not open it: the store's record"))

      #expect(keys.reasons.isEmpty)
    }
  }

  @Test func reportsAProtectedItemWithNoKeysOnRecordAndOneThatHoldsNoSealedValue() throws {
    try withTestStore { store throws in
      let keys = SoftwareMacKeys()
      let value = try SecretValue(Array("not a real phrase".utf8))
      let sealed = try SealedValue.seal(
        value, to: try keys.publicKeys(of: try keys.make()), recovery: try RecoveryKey().recipient)
      try store.open().add(try ItemName("a"), value: sealed.itemData, document: ItemDocument(exposure: .protected))
      try store.open().add(try ItemName("b"), value: value, document: ItemDocument(exposure: .protected))
      let check = run(["check"], store: store, keys: keys)
      #expect(check.code == 9)
      #expect(
        check.output.split(separator: "\n").map(String.init) == [
          "store: \(store.path) (unlocked)",
          "problem: a: this Mac's keys do not open it: the store has no record of keys",
          "problem: b: this Mac's keys do not open it: what it holds is no sealed value",
        ])
      #expect(!check.output.contains("not a real phrase") && keys.reasons.isEmpty)
    }
  }

  @Test func reportsAProtectedItemThatHoldsBytesNoValueCanBeAsOneThatHoldsNoSealedValue() throws {
    try withTestStore { store throws in
      let keys = SoftwareMacKeys()
      try setUpTier(of: store, keys: keys)
      let value = try SecretValue(Array("not a real phrase".utf8))
      try store.open().add(try ItemName("a"), value: value, document: ItemDocument(exposure: .protected))
      overwrite("a", of: Store.service, with: [0], in: store)
      let check = run(["check"], store: store, keys: keys)
      #expect(check.code == 9 && check.error.isEmpty)
      #expect(
        check.output == """
          store: \(store.path) (unlocked)
          problem: a: this Mac's keys do not open it: what it holds is no sealed value

          """)
      let json = run(["check", "--json"], store: store, keys: keys)
      #expect(json.code == 9)
      let problems = try document(json.output)["problems"] as? [[String: String]]
      #expect(problems == [["kind": "unopenable", "item": "a"]])
    }
  }

  @Test func reportsAStoreThatDoesNotUnlock() throws {
    try withTestStore { store throws in
      stored("a", in: store)
      store.lock()
      try withThrowawayKeychain { empty throws in
        let otherKeeper = try SecurityToolPasswordKeeper(keychainPath: empty.path)
        let check = run(["check"], store: store, keeper: otherKeeper)
        #expect(check.code == 9)
        #expect(
          check.output == """
            store: \(store.path) (unavailable)
            problem: the store is unavailable: its password is missing from the keychain that keeps it

            """)
        let json = run(["check", "--json"], store: store, keeper: otherKeeper)
        #expect(json.code == 9)
        let parsed = try document(json.output)
        #expect((parsed["store"] as? [String: String])?["state"] == "unavailable")
        #expect(parsed["problems"] as? [[String: String]] == [["kind": "store-unavailable"]])
      }
    }
  }

  @Test func reportsFirstThatAnOpenStoresPasswordIsNoLongerKept() throws {
    try withTestStore { store throws in
      stored("a", ["expires=2000-01-01"], in: store)
      try withThrowawayKeychain { empty throws in
        let otherKeeper = try SecurityToolPasswordKeeper(keychainPath: empty.path)
        let check = run(["check"], store: store, keeper: otherKeeper)
        #expect(check.code == 9)
        #expect(
          check.output.split(separator: "\n").map(String.init) == [
            "store: \(store.path) (unlocked)",
            "problem: run keystow backup now: the login keychain no longer keeps the store's password, so nothing opens "
              + "the store once it is locked, as logging out does; then move \(store.path) away and run keystow restore, "
              + "which makes a new store",
            "problem: a: expired on 2000-01-01",
          ])
        let json = run(["check", "--json"], store: store, keeper: otherKeeper)
        #expect(json.code == 9)
        let parsed = try document(json.output)
        #expect((parsed["store"] as? [String: String])?["state"] == "unlocked")
        #expect(
          parsed["problems"] as? [[String: String]] == [
            ["kind": "password-lost"], ["kind": "expired", "item": "a", "expires": "2000-01-01"],
          ])
      }
    }
  }

  private let cutShort =
    "problem: a replacement of the recovery key was cut short, so some protected items may need the new key and others "
    + "the one before: keystow rekey --existing finishes it with the new key, or keystow recover with both; keep both "
    + "until then"

  /// Puts `bytes` in place of the data that the store holds for `account` of `service`, which it must have, as
  /// another program could.
  private func overwrite(_ account: String, of service: String, with bytes: [UInt8], in store: TestStore) {
    var keychain: SecKeychain?
    #expect(SecKeychainOpen(store.path, &keychain) == errSecSuccess)
    guard let keychain else { return }
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
      kSecAttrAccount as String: account, kSecMatchSearchList as String: [keychain],
    ]
    let changes: [String: Any] = [kSecValueData as String: Data(bytes)]
    #expect(SecItemUpdate(query as CFDictionary, changes as CFDictionary) == errSecSuccess)
  }

  @Test func reportsAReplacementOfTheRecoveryKeyThatWasCutShort() throws {
    try withTestStore { store throws in
      let keys = SoftwareMacKeys()
      let recovery = try setUpTier(of: store, keys: keys)
      stored("a", ["expires=2000-01-01"], in: store)
      try store.open().beginRecoveryReplacement(RecoveryReplacement(recovery: try RecoveryKey().recipient))
      try withThrowawayKeychain { empty throws in
        // It is about the store: after a lost password, and before the problems of the items.
        let otherKeeper = try SecurityToolPasswordKeeper(keychainPath: empty.path)
        let check = run(["check"], store: store, keeper: otherKeeper, keys: keys)
        #expect(check.code == 9)
        let lines = check.output.split(separator: "\n").map(String.init)
        #expect(lines.count == 4 && lines[1].hasPrefix("problem: run keystow backup now: "))
        #expect(lines.suffix(2) == [cutShort, "problem: a: expired on 2000-01-01"])
      }
      let json = run(["check", "--json"], store: store, keys: keys)
      #expect(json.code == 9)
      #expect(
        try document(json.output)["problems"] as? [[String: String]] == [
          ["kind": "rekey-unfinished"], ["kind": "expired", "item": "a", "expires": "2000-01-01"],
        ])
      #expect(run(["rm", "a"], store: store, keys: keys).code == 0)

      // A note that this version cannot read is reported too.
      let unknown = Array(#"{"v":2}"#.utf8)
      overwrite(Store.replacementAccount, of: Store.protectionService, with: unknown, in: store)
      let later = run(["check"], store: store, keys: keys)
      #expect(later.code == 9 && later.output == "store: \(store.path) (unlocked)\n\(cutShort)\n")

      // A note of the key that the record names is one of a replacement that was done.
      try store.open().beginRecoveryReplacement(RecoveryReplacement(recovery: recovery.recipient))
      let done = run(["check"], store: store, keys: keys)
      #expect(done.code == 0 && done.output == "store: \(store.path) (unlocked)\nno problems found\n")
      #expect(keys.reasons.isEmpty)
    }
  }

  @Test func takesAKeeperThatCannotBeAskedForNoProofThatThePasswordIsLost() throws {
    try withTestStore { store throws in
      stored("a", in: store)
      try withThrowawayKeychain { locked throws in
        let otherKeeper = try SecurityToolPasswordKeeper(keychainPath: locked.path)
        #expect(SecKeychainLock(locked.keychain) == errSecSuccess)
        let check = run(["check"], store: store, keeper: otherKeeper)
        #expect(check.code == 0)
        #expect(check.output == "store: \(store.path) (unlocked)\nno problems found\n")
      }
    }
  }

  @Test func reportsAStoreThatLostItsFileWhileItsPasswordIsKept() throws {
    try withTestStore { store throws in
      stored("a", in: store)
      store.removeFile()
      let check = run(["check"], store: store)
      #expect(check.code == 9)
      #expect(
        check.output == """
          store: \(store.path) (unavailable)
          problem: the store is unavailable: its file is missing while its password is kept; \
          restore the file, or forget the password to start anew

          """)
      let json = try document(run(["check", "--json"], store: store).output)
      #expect((json["store"] as? [String: String])?["state"] == "unavailable")
    }
  }

  @Test func reportsAnItemExpiredOnlyOnceItsDateHasPassed() throws {
    let item = StoredItem(
      name: try ItemName("a"),
      document: ItemDocument(exposure: .inject, fields: [FieldKey(.expires): .text("2027-01-31")]),
      created: nil, modified: nil)
    #expect(CheckCommand.problems(in: [item], today: "2027-01-30").isEmpty)
    #expect(CheckCommand.problems(in: [item], today: "2027-01-31").isEmpty)
    #expect(CheckCommand.problems(in: [item], today: "2027-02-01").map(\.line) == ["problem: a: expired on 2027-01-31"])
  }

  @Test func countsTodayInTheGregorianCalendarWhereTheUserIs() throws {
    let now = try #require(ISO8601DateFormatter().date(from: "2026-12-08T20:00:00Z"))
    var japanese = Calendar(identifier: .japanese)
    japanese.timeZone = try #require(TimeZone(identifier: "Asia/Tokyo"))
    #expect(CheckCommand.today(now, calendar: japanese) == "2026-12-09")
    var buddhist = Calendar(identifier: .buddhist)
    buddhist.timeZone = try #require(TimeZone(identifier: "UTC"))
    #expect(CheckCommand.today(now, calendar: buddhist) == "2026-12-08")
  }
}
