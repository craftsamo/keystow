import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowCLI

/// The work that an effect asks for, which the loop runs on a thread of its own: the code of the commands, over a
/// throwaway store.
@Suite struct InterfaceChangesTests {
  private let name = try! ItemName("acme/TOKEN")
  private let value = "not-a-real-token"

  private func set(_ arguments: [String], in store: TestStore, keys: SoftwareMacKeys = SoftwareMacKeys()) {
    let input = FakeInput(standardInput: Array(value.utf8))
    #expect(run(["set", name.rawValue] + arguments, store: store, input: input, keys: keys).code == 0)
  }

  /// Whether the item `name` holds the made-up value, which is compared here, so that a failure says only that it does
  /// not.
  private func holdsValue(in store: TestStore, of name: ItemName) -> Bool {
    (try? store.open().value(of: name)).map { sameBytes($0, value) } ?? false
  }

  private func changes(_ assignments: [String] = [], references: [String] = [], exposure: String? = nil) throws
    -> FieldChanges
  {
    try FieldChanges(assignments: assignments, references: references, exposure: exposure)
  }

  @Test func noChangeComesFromAnEffectThatIsNone() {
    for effect in [InterfaceEffect.quit, .suspend, .reload, .openURL(name)] { #expect(effect.change == nil) }
  }

  @Test func aStoreEffectStoresTheItemAndTakesTheBufferOfItsValue() throws {
    try withTestStore { store in
      let buffer = SecretBytes(copying: Array(value.utf8))
      let effect = InterfaceEffect.store(
        name: name, changes: try changes(["url=https://example.com"]), replace: false, value: buffer)
      let change = try #require(effect.change)
      #expect(change.secret === buffer)
      let outcome = try change.work(testContext(store: store))
      #expect(outcome.select == .item(name) && outcome.notices.isEmpty && outcome.done == "stored acme/TOKEN")
      #expect(holdsValue(in: store, of: name))
      let again = InterfaceEffect.store(name: name, changes: try changes(), replace: true, value: buffer)
      #expect(try again.change?.work(testContext(store: store)).done == "gave acme/TOKEN a new value")
    }
  }

  @Test func aStoreEffectThatReplacesMakesNoItemWhereNoneHasTheName() throws {
    try withTestStore { store in
      let buffer = SecretBytes(copying: Array(value.utf8))
      let effect = InterfaceEffect.store(name: name, changes: try changes(), replace: true, value: buffer)
      let change = try #require(effect.change)
      #expect(throws: KeystowError.notFound(name)) { try change.work(testContext(store: store)) }
      #expect(try store.open().items().isEmpty)
    }
  }

  @Test func anEditEffectChangesTheFieldsAndWarnsOfAReferenceToAMissingItem() throws {
    try withTestStore { store in
      set([], in: store)
      let edit = try changes(["description=a note"], references: ["account=me/nowhere"])
      let change = try #require(InterfaceEffect.edit(name: name, changes: edit).change)
      #expect(change.secret == nil)
      let outcome = try change.work(testContext(store: store))
      #expect(outcome.select == .item(name) && outcome.done == "edited acme/TOKEN")
      #expect(
        outcome.notices == [
          .missingReference(item: name, field: FieldKey(.account), target: try ItemName("me/nowhere"))
        ])
      let fields = try store.open().item(name).document?.fields
      #expect(fields?[FieldKey(.description)] == .text("a note") && fields?[FieldKey(.account)] != nil)
      #expect(holdsValue(in: store, of: name))
    }
  }

  @Test func anEditOutOfProtectedOpensTheValueUnderTheDialogAndAnAnswerOfNoLeavesItSealed() throws {
    try withTestStore { store in
      let keys = SoftwareMacKeys()
      try setUpTier(of: store, keys: keys)
      set(["--exposure", "protected"], in: store, keys: keys)
      let change = try #require(InterfaceEffect.edit(name: name, changes: try changes(exposure: "inject")).change)
      keys.answer = .notApproved(.cancelled)
      #expect(throws: KeystowError.notApproved(.cancelled)) { try change.work(testContext(store: store, keys: keys)) }
      #expect(try store.open().item(name).document?.exposure == .protected)
      keys.answer = .approved
      _ = try change.work(testContext(store: store, keys: keys))
      #expect(try store.open().item(name).document?.exposure == .inject)
      #expect(holdsValue(in: store, of: name))
      #expect(keys.reasons == [Protection.reasonToUnprotect(name), Protection.reasonToUnprotect(name)])
    }
  }

  @Test func aMoveEffectRenamesTheItemOrTheFolderAndRewritesTheReferencesAndWarnsOfWhatItCannotRead() throws {
    try withTestStore { store in
      set([], in: store)
      let input = FakeInput(standardInput: Array(value.utf8))
      #expect(run(["set", "acme/OTHER", "--ref", "account=acme/TOKEN"], store: store, input: input).code == 0)
      try store.addItemOfALaterFormat("later/ITEM")
      let context = testContext(store: store)
      let item = try MoveTarget.parse(old: "acme/TOKEN", new: "acme/NEW")
      let renamed = try #require(InterfaceEffect.move(item).change).work(context)
      #expect(renamed.select == .item(try ItemName("acme/NEW")) && renamed.done == "moved acme/TOKEN to acme/NEW")
      #expect(renamed.notices == [.unreadableItemsMayReferToOldNames(count: 1)])
      let other = try store.open().item(ItemName("acme/OTHER")).document
      #expect(other?.fields[FieldKey(.account)] == .reference(try ItemName("acme/NEW")))
      let folder = try MoveTarget.parse(old: "acme/", new: "site/")
      let moved = try #require(InterfaceEffect.move(folder).change).work(context)
      #expect(moved.select == .folder(try Folder("site/")) && moved.done == "moved acme/ to site/")
      let names = try store.open().items().map(\.name.rawValue)
      #expect(names == ["later/ITEM", "site/NEW", "site/OTHER"])
      #expect(holdsValue(in: store, of: try ItemName("site/NEW")))
      let taken = try MoveTarget.parse(old: "site/NEW", new: "site/OTHER")
      #expect(throws: KeystowError.alreadyExists(try ItemName("site/OTHER"))) {
        try InterfaceEffect.move(taken).change?.work(context)
      }
    }
  }

  @Test func aRemoveEffectRemovesTheItemAndWarnsOfTheReferencesThatItLeavesPointingAtNothing() throws {
    try withTestStore { store in
      set([], in: store)
      let input = FakeInput(standardInput: Array(value.utf8))
      #expect(run(["set", "acme/OTHER", "--ref", "source=acme/TOKEN"], store: store, input: input).code == 0)
      let context = testContext(store: store)
      let outcome = try #require(InterfaceEffect.remove(name).change).work(context)
      #expect(outcome.select == nil && outcome.done == "removed acme/TOKEN")
      let notice = Notice.removedReference(
        item: try ItemName("acme/OTHER"), field: try FieldKey("source"), target: name)
      #expect(outcome.notices == [notice])
      let names = try store.open().items().map(\.name.rawValue)
      #expect(names == ["acme/OTHER"])
      #expect(throws: KeystowError.notFound(name)) { try InterfaceEffect.remove(name).change?.work(context) }
    }
  }

  @Test func aFailureThatStoppedPartWayIsReportedAsTheCommandWritesIt() {
    let lines = partialFailureLines(
      KeystowError.notFound(name), changes: ["acme/A was renamed to acme/B", "the references in acme/C were rewritten"])
    #expect(
      lines == [
        "acme/TOKEN: no such item", "before the failure, acme/A was renamed to acme/B",
        "before the failure, the references in acme/C were rewritten",
      ])
    #expect(partialFailureLines(CancellationError(), changes: []) == ["an unexpected error"])
  }
}
