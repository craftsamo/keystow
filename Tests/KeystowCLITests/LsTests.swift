import Foundation
import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowCLI

/// Every command here runs against a store in a throwaway directory, its password in a throwaway keychain.
@Suite struct LsTests {
  private let token = "not-a-real-token"

  private func stored(_ name: String, _ arguments: [String] = [], in store: TestStore) {
    #expect(run(["set", name] + arguments, store: store, input: FakeInput(standardInput: Array(token.utf8))).code == 0)
  }

  /// A store with items of several types, fields and references, and one item this version cannot read.
  private func populated(_ store: TestStore) throws {
    stored("acme/web/TOKEN", ["type=token", "expires=2027-01-31", "--ref", "account=me/email"], in: store)
    stored("acme/web/KEY", ["type=private-key", "region=eu"], in: store)
    stored("acme", ["type=api-key", "region=EU"], in: store)
    stored("Zeta", in: store)
    try store.addItemOfALaterFormat("acme/later")
  }

  private func names(_ arguments: [String], in store: TestStore) -> [String] {
    let result = run(["ls"] + arguments, store: store)
    #expect(result.code == 0)
    #expect(result.error.isEmpty)
    return result.output.split(separator: "\n").map(String.init)
  }

  @Test func listsEveryNameSortedByItsBytes() throws {
    try withTestStore { store throws in
      try populated(store)
      #expect(names([], in: store) == ["Zeta", "acme", "acme/later", "acme/web/KEY", "acme/web/TOKEN"])
    }
  }

  @Test func listsAFolderAtAnyDepthWithOrWithoutItsSlash() throws {
    try withTestStore { store throws in
      try populated(store)
      #expect(names(["acme/"], in: store) == ["acme/later", "acme/web/KEY", "acme/web/TOKEN"])
      #expect(names(["acme"], in: store) == ["acme/later", "acme/web/KEY", "acme/web/TOKEN"])
      #expect(names(["acme/web"], in: store) == ["acme/web/KEY", "acme/web/TOKEN"])
      #expect(names(["nothing/"], in: store).isEmpty)
    }
  }

  @Test func keepsTheItemsThatPassEveryOption() throws {
    try withTestStore { store throws in
      try populated(store)
      #expect(names(["--type", "private-key"], in: store) == ["acme/web/KEY"])
      #expect(names(["--exposure", "explicit"], in: store) == ["acme/web/KEY"])
      #expect(names(["--field", "region"], in: store) == ["acme", "acme/web/KEY"])
      #expect(names(["--field", "region=eu"], in: store) == ["acme/web/KEY"])
      #expect(names(["--field", "account"], in: store) == ["acme/web/TOKEN"])
      #expect(names(["--field", "account=me/email"], in: store).isEmpty)
      #expect(names(["--refers-to", "me/email"], in: store) == ["acme/web/TOKEN"])
      #expect(names(["--expires-before", "2027-02-01"], in: store) == ["acme/web/TOKEN"])
      #expect(names(["--expires-before", "2027-01-31"], in: store).isEmpty)
      #expect(names(["acme/", "--field", "region", "--type", "api-key"], in: store).isEmpty)
    }
  }

  @Test func listsNothingFromAStoreThatDoesNotExistYet() throws {
    try withTestStore { store throws in
      let result = run(["ls"], store: store)
      #expect(result.code == 0)
      #expect(result.output.isEmpty)
      #expect(run(["ls", "--json"], store: store).output == #"{"format":1,"items":[]}"# + "\n")
    }
  }

  @Test(arguments: [
    ["--field", "region="], ["--type", "secret"], ["--exposure", "everyone"], ["--expires-before", "2027-13-01"],
    ["--field", "VALUE"], ["/"], ["a b/"], ["--refers-to", "a b"],
  ])
  func refusesAnOptionItCannotUseBeforeOpeningTheStore(_ arguments: [String]) throws {
    try withTestStore { store throws in
      let openings = StoreOpenings()
      let result = run(["ls"] + arguments, store: store, openings: openings)
      #expect(result.code == 2)
      #expect(result.output.isEmpty)
      #expect(openings.value == 0)
    }
  }

  @Test func comparesFieldTextByteForByte() throws {
    try withTestStore { store throws in
      stored("composed", ["city=caf\u{E9}", "pair=a=b"], in: store)
      #expect(names(["--field", "city=caf\u{E9}"], in: store) == ["composed"])
      #expect(names(["--field", "city=cafe\u{301}"], in: store).isEmpty)
      #expect(names(["--field", "pair=a=b"], in: store) == ["composed"])
    }
  }

  @Test func printsFormatOneAsJSON() throws {
    try withTestStore { store throws in
      try populated(store)
      let result = run(["ls", "acme/", "--json"], store: store)
      #expect(result.code == 0)
      let document = try #require(
        try JSONSerialization.jsonObject(with: Data(result.output.utf8)) as? [String: Any])
      #expect(document["format"] as? Int == 1)
      let items = try #require(document["items"] as? [[String: Any]])
      #expect(items.map { $0["name"] as? String } == ["acme/later", "acme/web/KEY", "acme/web/TOKEN"])
      #expect(items[0].keys.sorted() == ["name", "readable"])
      #expect(result.output.contains(#"{"name":"acme/later","readable":false}"#))
      let token = items[2]
      #expect(token["exposure"] as? String == "inject")
      let fields = try #require(token["fields"] as? [String: Any])
      #expect(fields["type"] as? String == "token")
      #expect(fields["expires"] as? String == "2027-01-31")
      #expect((fields["account"] as? [String: String]) == ["ref": "me/email"])
      for key in ["created", "modified"] {
        let stamp = try #require(token[key] as? String)
        #expect(ISO8601DateFormatter().date(from: stamp) != nil)
        #expect(stamp.hasSuffix("Z"))
      }
    }
  }

  @Test func neverPrintsAValue() throws {
    try withTestStore { store throws in
      try populated(store)
      #expect(!run(["ls"], store: store).output.contains(token))
      #expect(!run(["ls", "--json"], store: store).output.contains(token))
    }
  }
}
