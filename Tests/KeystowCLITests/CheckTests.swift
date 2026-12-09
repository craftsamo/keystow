import Foundation
import KeystowCore
import KeystowTestSupport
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
