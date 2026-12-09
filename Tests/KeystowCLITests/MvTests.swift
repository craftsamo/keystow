import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowCLI

/// Every command here runs against a store in a throwaway directory, its password in a throwaway keychain.
@Suite struct MvTests {
  private let token = "not-a-real-token"

  private func stored(_ name: String, _ arguments: [String] = [], in store: TestStore) {
    #expect(run(["set", name] + arguments, store: store, input: FakeInput(standardInput: Array(token.utf8))).code == 0)
  }

  private func names(in store: TestStore) throws -> [String] {
    try store.open().items().map(\.name.rawValue)
  }

  private func reference(_ field: String, of name: String, in store: TestStore) throws -> FieldValue? {
    try store.open().item(try ItemName(name)).document?.fields[try FieldKey(field)]
  }

  @Test func renamesAnItemAndTheReferencesToIt() throws {
    try withTestStore { store throws in
      stored("me/email", ["type=identifier"], in: store)
      stored("a", ["--ref", "account=me/email"], in: store)
      let mv = run(["mv", "me/email", "people/me/email"], store: store)
      #expect(mv.code == 0)
      #expect(mv.output.isEmpty && mv.error.isEmpty)
      #expect(try names(in: store) == ["a", "people/me/email"])
      #expect(run(["get", "people/me/email"], store: store).output == token)
      #expect(try reference("account", of: "a", in: store) == .reference(try ItemName("people/me/email")))
    }
  }

  @Test func renamesEveryItemInAFolderAtAnyDepth() throws {
    try withTestStore { store throws in
      stored("acme", in: store)
      stored("acme/web/TOKEN", in: store)
      stored("acme/db/URL", ["--ref", "owner=acme/web/TOKEN"], in: store)
      stored("other", ["--ref", "account=acme/db/URL"], in: store)
      #expect(run(["mv", "acme/", "corp/apps/"], store: store).code == 0)
      #expect(try names(in: store) == ["acme", "corp/apps/db/URL", "corp/apps/web/TOKEN", "other"])
      #expect(
        try reference("owner", of: "corp/apps/db/URL", in: store) == .reference(try ItemName("corp/apps/web/TOKEN")))
      #expect(try reference("account", of: "other", in: store) == .reference(try ItemName("corp/apps/db/URL")))
    }
  }

  @Test func movesAFolderUpIntoTheFolderThatHoldsIt() throws {
    try withTestStore { store throws in
      stored("a/b/a", in: store)
      stored("a/b/b/x", in: store)
      stored("a/b/x", in: store)
      stored("other", ["--ref", "account=a/b/b/x"], in: store)
      let mv = run(["mv", "a/b/", "a/"], store: store)
      #expect(mv.code == 0)
      #expect(mv.error.isEmpty)
      #expect(try names(in: store) == ["a/a", "a/b/x", "a/x", "other"])
      #expect(try reference("account", of: "other", in: store) == .reference(try ItemName("a/b/x")))
    }
  }

  @Test func checksTheCommandLineBeforeTheStore() throws {
    for arguments in [["mv", "a/", "b"], ["mv", "a/", "a/b/"], ["mv", "a b", "c"]] {
      #expect(run(arguments).code == 2)
    }
    let extra = run(["mv", "a", "b", "not-a-real-token"])
    #expect(extra.code == 2)
    #expect(!extra.error.contains("not-a-real-token"))
    try withTestStore { store throws in
      #expect(run(["mv", "a", "b"], store: store).code == 4)
      let opened = try store.open()
      #expect(!opened.exists)
    }
  }

  @Test func refusesBeforeChangingAnything() throws {
    try withTestStore { store throws in
      stored("a", in: store)
      stored("b", in: store)
      stored("acme/x", in: store)
      stored("corp/x", in: store)
      #expect(run(["mv", "a", "b"], store: store).code == 5)
      #expect(run(["mv", "missing", "c"], store: store).code == 4)
      #expect(run(["mv", "acme/", "corp/"], store: store).code == 5)
      #expect(run(["mv", "empty/", "other/"], store: store).code == 4)
      #expect(run(["mv", "acme/", "acme/inner/"], store: store).code == 2)
      #expect(run(["mv", "acme/", "corp"], store: store).code == 2)
      #expect(try names(in: store) == ["a", "acme/x", "b", "corp/x"])
    }
  }

  @Test func refusesAnItemItCannotReadAndWarnsAboutOthers() throws {
    try withTestStore { store throws in
      stored("a", in: store)
      try store.addItemOfALaterFormat("later")
      #expect(run(["mv", "later", "elsewhere"], store: store).code == 7)
      let mv = run(["mv", "a", "b"], store: store)
      #expect(mv.code == 0)
      #expect(mv.error.contains("1 item(s) this version cannot read may still refer to the old names"))
    }
  }
}
