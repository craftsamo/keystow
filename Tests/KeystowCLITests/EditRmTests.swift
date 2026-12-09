import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowCLI

/// Every command here runs against a store in a throwaway directory, its password in a throwaway keychain.
@Suite struct EditRmTests {
  private let token = "not-a-real-token"

  private func stored(_ name: String, _ arguments: [String] = [], in store: TestStore) {
    #expect(run(["set", name] + arguments, store: store, input: FakeInput(standardInput: Array(token.utf8))).code == 0)
  }

  private func document(_ name: String, in store: TestStore) throws -> ItemDocument? {
    try store.open().item(try ItemName(name)).document
  }

  @Test func changesFieldsAndExposureButNeverTheValue() throws {
    try withTestStore { store in
      stored("a", ["type=token", "note=old"], in: store)
      let edit = run(["edit", "a", "note=", "region=eu", "--exposure", "explicit"], store: store)
      #expect(edit.code == 0)
      #expect(edit.output.isEmpty)
      let changed = try document("a", in: store)
      #expect(changed?.fields == [FieldKey(.type): .text("token"), try FieldKey("region"): .text("eu")])
      #expect(changed?.exposure == .explicit)
      #expect(run(["get", "a"], store: store).output == token)
    }
  }

  @Test func succeedsWhenTheChangeChangesNothing() throws {
    try withTestStore { store in
      stored("a", in: store)
      #expect(run(["edit", "a", "note="], store: store).code == 0)
    }
  }

  @Test func refusesAnEditWithNothingToChangeOrThatItCannotMake() throws {
    try withTestStore { store in
      stored("a", in: store)
      #expect(run(["edit", "a"], store: store).code == 2)
      #expect(run(["edit", "a", "--exposure", "protected"], store: store).code == 2)
      #expect(run(["edit", "missing", "note=x"], store: store).code == 4)
      try store.addItemOfALaterFormat("later")
      #expect(run(["edit", "later", "note=x"], store: store).code == 7)
    }
  }

  @Test func leavesAProtectedItemAlone() throws {
    try withTestStore { store throws in
      try store.open().add(
        try ItemName("guarded"), value: try SecretValue(Array(token.utf8)), document: ItemDocument(exposure: .protected)
      )
      #expect(run(["edit", "guarded", "--exposure", "explicit"], store: store).code == 7)
      #expect(run(["edit", "guarded", "note=x"], store: store).code == 7)
      #expect(try document("guarded", in: store)?.exposure == .protected)
    }
  }

  @Test func findsNothingInAStoreThatDoesNotExistYet() throws {
    try withTestStore { store throws in
      #expect(run(["edit", "a", "note=x"], store: store).code == 4)
      #expect(run(["rm", "a"], store: store).code == 4)
      let opened = try store.open()
      #expect(!opened.exists)
    }
  }

  @Test func removesItems() throws {
    try withTestStore { store in
      stored("a", in: store)
      stored("b", in: store)
      let rm = run(["rm", "a", "b", "a"], store: store)
      #expect(rm.code == 0)
      #expect(rm.output.isEmpty && rm.error.isEmpty)
      let remaining = try store.open().items()
      #expect(remaining.isEmpty)
    }
  }

  @Test func removesNothingWhenOneNameIsMissing() throws {
    try withTestStore { store in
      stored("a", in: store)
      #expect(run(["rm", "a", "missing"], store: store).code == 4)
      #expect(run(["get", "a"], store: store).code == 0)
    }
  }

  @Test func takesNoFolder() throws {
    try withTestStore { store in
      stored("acme/a", in: store)
      #expect(run(["rm", "acme/"], store: store).code == 2)
      #expect(run(["get", "acme/a"], store: store).code == 0)
    }
  }

  @Test func warnsOnlyAboutTheReferencesItWrites() throws {
    try withTestStore { store in
      stored("a", ["--ref", "account=me/email"], in: store)
      let edit = run(["edit", "a", "region=eu"], store: store)
      #expect(edit.code == 0)
      #expect(edit.error.isEmpty)
      let reference = run(["edit", "a", "--ref", "owner=team/lead"], store: store)
      #expect(reference.error.contains("field owner refers to team/lead, which does not exist"))
      #expect(!reference.error.contains("me/email"))
    }
  }

  @Test func warnsAboutTheReferencesItLeavesBehind() throws {
    try withTestStore { store in
      stored("me/email", in: store)
      stored("a", ["--ref", "account=me/email"], in: store)
      let rm = run(["rm", "me/email"], store: store)
      #expect(rm.code == 0)
      #expect(rm.error.contains("a: field account refers to me/email, which was removed"))
    }
  }

  @Test func removesAnItemItCannotRead() throws {
    try withTestStore { store in
      stored("a", in: store)
      try store.addItemOfALaterFormat("later")
      #expect(run(["rm", "later"], store: store).code == 0)
      #expect(try store.open().items().map(\.name.rawValue) == ["a"])
    }
  }
}
