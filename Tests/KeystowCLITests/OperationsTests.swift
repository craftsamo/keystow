import Foundation
import KeystowCore
import KeystowTestSupport
import Synchronization
import Testing

@testable import KeystowCLI

/// The operations behind `check`, `show`, `open`, `set` and `edit`, which write to no stream. Every store is a throwaway one.
@Suite struct OperationsTests {
  private let token = "not-a-real-token"

  private func stored(_ name: String, _ arguments: [String] = [], in store: TestStore) {
    #expect(run(["set", name] + arguments, store: store, input: FakeInput(standardInput: Array(token.utf8))).code == 0)
  }

  @Test func snapshotOfAStoreThatDoesNotExistYetIsAbsent() throws {
    try withTestStore { store throws in
      let snapshot = try StoreSnapshot.read(in: testContext(store: store), today: { "2026-01-01" })
      #expect(snapshot.path == store.path)
      #expect(snapshot.state == .absent)
      #expect(snapshot.items.isEmpty)
      #expect(snapshot.problems.isEmpty)
    }
  }

  @Test func snapshotOfAStoreHoldsItsItemsAndProblems() throws {
    try withTestStore { store throws in
      stored("b", ["expires=2000-01-01"], in: store)
      stored("a", ["--ref", "account=me/email"], in: store)
      let snapshot = try StoreSnapshot.read(in: testContext(store: store), today: { "2026-01-01" })
      #expect(snapshot.state == .unlocked)
      #expect(snapshot.items.map(\.name.rawValue) == ["a", "b"])
      #expect(
        snapshot.problems.map(\.line) == [
          "problem: a: field account refers to me/email, which does not exist",
          "problem: b: expired on 2000-01-01",
        ])
    }
  }

  @Test func snapshotOfAStoreThatDoesNotUnlockIsUnavailable() throws {
    try withTestStore { store throws in
      stored("a", ["url=https://example.com/tokens"], in: store)
      store.lock()
      try withThrowawayKeychain { empty throws in
        let otherKeeper = try SecurityToolPasswordKeeper(keychainPath: empty.path)
        let context = testContext(store: store, keeper: otherKeeper)
        let snapshot = try StoreSnapshot.read(in: context, today: { "2026-01-01" })
        #expect(snapshot.state == .unavailable)
        #expect(snapshot.items.isEmpty)
        #expect(snapshot.problems.count == 1)
        guard case .storeUnavailable? = snapshot.problems.first else {
          Issue.record("expected the store-unavailable problem")
          return
        }
      }
    }
  }

  @Test func snapshotAsksForTheDateOnlyOnceTheItemsAreListedOfAnUnlockedStore() throws {
    let asked = Mutex(0)
    let today = { () -> String in
      asked.withLock { $0 += 1 }
      return "2026-01-01"
    }
    try withTestStore { store throws in
      _ = try StoreSnapshot.read(in: testContext(store: store), today: today)
      #expect(asked.withLock { $0 } == 0)
      stored("a", in: store)
      _ = try StoreSnapshot.read(in: testContext(store: store), today: today)
      #expect(asked.withLock { $0 } == 1)
      store.lock()
      try withThrowawayKeychain { empty throws in
        let otherKeeper = try SecurityToolPasswordKeeper(keychainPath: empty.path)
        _ = try StoreSnapshot.read(in: testContext(store: store, keeper: otherKeeper), today: today)
      }
      #expect(asked.withLock { $0 } == 1)
    }
  }

  @Test func detailsListTheReferringItemsAndEveryName() throws {
    try withTestStore { store throws in
      stored("me/email", in: store)
      stored("z", ["--ref", "account=me/email"], in: store)
      stored("a", ["--ref", "account=me/email"], in: store)
      let items = try store.open().items()
      let details = try ItemDetails.of(try ItemName("me/email"), among: items)
      #expect(details.item.name.rawValue == "me/email")
      #expect(details.referredBy.map(\.rawValue) == ["a", "z"])
      #expect(details.existing == Set(items.map(\.name)))
      #expect(throws: KeystowError.self) { try ItemDetails.of(try ItemName("missing"), among: items) }
    }
  }

  @Test func urlToOpenIsTheItemsURL() throws {
    try withTestStore { store throws in
      stored("a", ["url=https://example.com/tokens"], in: store)
      stored("b", in: store)
      let opened = try store.open()
      #expect(try urlToOpen(try ItemName("a"), in: opened) == "https://example.com/tokens")
      #expect(throws: KeystowError.self) { try urlToOpen(try ItemName("b"), in: opened) }
    }
  }

  private func changes(
    _ assignments: [String] = [], references: [String] = [], exposure: String? = nil
  ) throws -> FieldChanges {
    try FieldChanges(assignments: assignments, references: references, exposure: exposure)
  }

  private func value(_ text: String) throws -> SecretValue { try SecretValue(Array(text.utf8)) }

  @Test func noticeSaysWhatSetAndEditAlwaysWroteAfterKeystow() throws {
    let notice = Notice.missingReference(
      item: try ItemName("a"), field: try FieldKey("account"), target: try ItemName("me/email"))
    #expect(notice.message == "warning: a: field account refers to me/email, which does not exist")
    let streams = CapturedStreams()
    report([notice, notice], to: streams)
    #expect(streams.output.isEmpty)
    #expect(
      streams.error
        == String(repeating: "keystow: warning: a: field account refers to me/email, which does not exist\n", count: 2))
  }

  @Test func preparedSetRefusesAnExistingNameWithoutReplaceAndWritesNothing() throws {
    try withTestStore { store throws in
      stored("a", in: store)
      let name = try ItemName("a")
      #expect(throws: KeystowError.alreadyExists(name)) {
        try PreparedSet.prepare(name, changes: try changes(["note=x"]), replace: false, in: testContext(store: store))
      }
      let opened = try store.open()
      #expect(try opened.value(of: name) == value(token))
      #expect(try opened.reveal(name).document.fields.isEmpty)
    }
  }

  @Test func preparedSetForAProtectedItemRefusesBeforeAValueWhereTheStoreCannotSeal() throws {
    try withTestStore { store throws in
      #expect(throws: KeystowError.self) {
        try PreparedSet.prepare(
          try ItemName("a"), changes: try changes(exposure: "protected"), replace: false,
          in: testContext(store: store))
      }
      #expect(!FileManager.default.fileExists(atPath: store.path))
    }
  }

  @Test func preparedSetWritesTheValueAndWarnsOfAReferenceToAMissingItem() throws {
    try withTestStore { store throws in
      stored("me/email", in: store)
      let context = testContext(store: store)
      let name = try ItemName("a")
      let missing = try PreparedSet.prepare(
        name, changes: try changes(references: ["account=me/email", "backup=me/gone"]), replace: false, in: context
      ).write(try value("made-up"))
      #expect(
        missing == [.missingReference(item: name, field: try FieldKey("backup"), target: try ItemName("me/gone"))])
      #expect(try store.open().value(of: name) == value("made-up"))
      let none = try PreparedSet.prepare(
        try ItemName("b"), changes: try changes(references: ["account=me/email"]), replace: false, in: context
      ).write(try value("made-up"))
      #expect(none.isEmpty)
    }
  }

  @Test func preparedSetWithReplaceReplacesTheValueAndKeepsTheFields() throws {
    try withTestStore { store throws in
      stored("a", ["note=kept"], in: store)
      let name = try ItemName("a")
      let notices = try PreparedSet.prepare(name, changes: try changes(), replace: true, in: testContext(store: store))
        .write(try value("rotated"))
      #expect(notices.isEmpty)
      let (document, held) = try store.open().reveal(name)
      #expect(held == (try value("rotated")))
      #expect(document.fields == [try FieldKey("note"): .text("kept")])
    }
  }

  @Test func preparedSetSealsTheValueOfAProtectedItem() throws {
    try withTestStore { store throws in
      let keys = SoftwareMacKeys()
      try setUpTier(of: store, keys: keys)
      let name = try ItemName("a")
      let prepared = try PreparedSet.prepare(
        name, changes: try changes(exposure: "protected"), replace: false, in: testContext(store: store, keys: keys))
      #expect(throws: KeystowError.notFound(name)) { try store.open().item(name) }
      #expect(try prepared.write(try value("made-up")).isEmpty)
      let (document, held) = try store.open().reveal(name)
      #expect(document.exposure == .protected)
      #expect(held != (try value("made-up")))
      #expect(keys.reasons.isEmpty)
    }
  }

  @Test func editReturnsANoticeForAReferenceToAMissingItem() throws {
    try withTestStore { store throws in
      stored("a", in: store)
      let name = try ItemName("a")
      let notices = try edit(
        name, changes: try changes(references: ["account=me/email"]), in: testContext(store: store))
      #expect(
        notices == [.missingReference(item: name, field: try FieldKey("account"), target: try ItemName("me/email"))])
      stored("me/email", in: store)
      #expect(
        try edit(name, changes: try changes(references: ["account=me/email"]), in: testContext(store: store)).isEmpty)
    }
  }

  @Test func editWithNothingToChangeThrowsBeforeTheStoreOpens() throws {
    try withTestStore { store throws in
      let openings = StoreOpenings()
      let usage = KeystowError.invalidUsage(reason: "edit needs a field, a --ref or an --exposure to change")
      #expect(throws: usage) {
        try edit(try ItemName("a"), changes: try changes(), in: testContext(store: store, openings: openings))
      }
      #expect(openings.value == 0)
      #expect(!FileManager.default.fileExists(atPath: store.path))
    }
  }

  @Test func editProtectsAndUnprotectsAnItemAndReturnsNoNotice() throws {
    try withTestStore { store throws in
      let keys = SoftwareMacKeys()
      try setUpTier(of: store, keys: keys)
      stored("a", in: store)
      let name = try ItemName("a")
      let context = testContext(store: store, keys: keys)
      #expect(try edit(name, changes: try changes(exposure: "protected"), in: context).isEmpty)
      #expect(try store.open().reveal(name).document.exposure == .protected)
      #expect(try store.open().value(of: name) != value(token))
      #expect(keys.reasons.isEmpty)
      #expect(try edit(name, changes: try changes(exposure: "explicit"), in: context).isEmpty)
      let (document, held) = try store.open().reveal(name)
      #expect(document.exposure == .explicit)
      #expect(held == (try value(token)))
      #expect(keys.reasons == [Protection.reasonToUnprotect(name)])
    }
  }

  @Test func editThrowsWhenTheApprovalIsRefusedAndLeavesTheItemSealed() throws {
    try withTestStore { store throws in
      let keys = SoftwareMacKeys()
      try setUpTier(of: store, keys: keys)
      stored("a", in: store)
      let name = try ItemName("a")
      let context = testContext(store: store, keys: keys)
      _ = try edit(name, changes: try changes(exposure: "protected"), in: context)
      let (before, sealed) = try store.open().reveal(name)
      keys.answer = .notApproved(.cancelled)
      #expect(throws: KeystowError.self) {
        try edit(name, changes: try changes(["note=x"], exposure: "inject"), in: context)
      }
      let (after, still) = try store.open().reveal(name)
      #expect(after == before && still == sealed)
    }
  }

  @Test func moveTargetIsTwoItemsOrTwoFoldersAndNeverAFolderInsideItself() throws {
    let items = try MoveTarget.parse(old: "a", new: "b/c")
    guard let (from, to) = items.item, items.folder == nil else {
      Issue.record("expected an item target")
      return
    }
    #expect(from.rawValue == "a" && to.rawValue == "b/c")
    let folders = try MoveTarget.parse(old: "a/", new: "b/")
    guard let (oldFolder, newFolder) = folders.folder, folders.item == nil else {
      Issue.record("expected a folder target")
      return
    }
    #expect(oldFolder == (try Folder("a/")))
    #expect(newFolder == (try Folder("b/")))
    let mixed = KeystowError.invalidUsage(
      reason: "mv renames an item to an item, or a folder to a folder ending in /")
    #expect(throws: mixed) { try MoveTarget.parse(old: "a", new: "b/") }
    #expect(throws: mixed) { try MoveTarget.parse(old: "a/", new: "b") }
    let inside = KeystowError.invalidUsage(reason: "a folder cannot move into itself or a folder inside it")
    #expect(throws: inside) { try MoveTarget.parse(old: "a/", new: "a/b/") }
    #expect(throws: inside) { try MoveTarget.parse(old: "a/", new: "a/") }
  }

  @Test func moveRenamesAnItemAndRewritesTheReferencesToItWithoutANotice() throws {
    try withTestStore { store throws in
      stored("me/email", in: store)
      stored("a", ["--ref", "account=me/email"], in: store)
      let target = try MoveTarget.parse(old: "me/email", new: "people/me/email")
      #expect(try move(target, in: testContext(store: store)).isEmpty)
      let opened = try store.open()
      #expect(try opened.items().map(\.name.rawValue) == ["a", "people/me/email"])
      #expect(try opened.value(of: ItemName("people/me/email")) == value(token))
      #expect(
        try opened.item(ItemName("a")).document?.fields[FieldKey("account")]
          == .reference(try ItemName("people/me/email")))
    }
  }

  @Test func moveRenamesEveryItemUnderAFolder() throws {
    try withTestStore { store throws in
      stored("acme/web/TOKEN", in: store)
      stored("acme/db/URL", in: store)
      stored("acme", in: store)
      let target = try MoveTarget.parse(old: "acme/", new: "corp/")
      #expect(try move(target, in: testContext(store: store)).isEmpty)
      #expect(try store.open().items().map(\.name.rawValue) == ["acme", "corp/db/URL", "corp/web/TOKEN"])
    }
  }

  @Test func moveToANameThatIsTakenThrowsAndChangesNothing() throws {
    try withTestStore { store throws in
      stored("a", in: store)
      stored("b", in: store)
      let target = try MoveTarget.parse(old: "a", new: "b")
      #expect(throws: KeystowError.alreadyExists(try ItemName("b"))) { try move(target, in: testContext(store: store)) }
      #expect(try store.open().items().map(\.name.rawValue) == ["a", "b"])
    }
  }

  @Test func moveNoticesTheItemsThatThisVersionCannotRead() throws {
    try withTestStore { store throws in
      stored("a", in: store)
      try store.addItemOfALaterFormat("later")
      let target = try MoveTarget.parse(old: "a", new: "b")
      #expect(try move(target, in: testContext(store: store)) == [.unreadableItemsMayReferToOldNames(count: 1)])
      #expect(try store.open().items().map(\.name.rawValue) == ["b", "later"])
    }
  }

  @Test func removeOfAMissingNameThrowsAndRemovesNothing() throws {
    try withTestStore { store throws in
      stored("a", in: store)
      let missing = try ItemName("missing")
      #expect(throws: KeystowError.notFound(missing)) {
        try remove([try ItemName("a"), missing], in: testContext(store: store))
      }
      #expect(try store.open().items().map(\.name.rawValue) == ["a"])
    }
  }

  @Test func removeNoticesAnItemThatReferredToWhatWasRemoved() throws {
    try withTestStore { store throws in
      stored("me/email", in: store)
      stored("a", ["--ref", "account=me/email"], in: store)
      stored("b", in: store)
      let notices = try remove([try ItemName("me/email")], in: testContext(store: store))
      #expect(
        notices == [
          .removedReference(
            item: try ItemName("a"), field: try FieldKey("account"), target: try ItemName("me/email"))
        ])
      #expect(try store.open().items().map(\.name.rawValue) == ["a", "b"])
      #expect(try remove([try ItemName("b")], in: testContext(store: store)).isEmpty)
    }
  }

  @Test func removeTakesANameGivenTwiceOnceInTheOrderOfItsFirstMention() throws {
    try withTestStore { store throws in
      stored("a", in: store)
      stored("b", in: store)
      stored("c", in: store)
      let names = try ["b", "a", "b", "a"].map { try ItemName($0) }
      #expect(try remove(names, in: testContext(store: store)).isEmpty)
      #expect(try store.open().items().map(\.name.rawValue) == ["c"])
    }
  }

  @Test func theNoticesAndChangesOfMoveAndRemoveSayWhatTheyAlwaysSaid() throws {
    let a = try ItemName("a")
    let b = try ItemName("b")
    let field = try FieldKey("account")
    #expect(
      Notice.removedReference(item: a, field: field, target: b).message
        == "warning: a: field account refers to b, which was removed")
    #expect(
      Notice.unreadableItemsMayReferToOldNames(count: 2).message
        == "warning: 2 item(s) this version cannot read may still refer to the old names")
    #expect(CompletedChange.renamed(from: a, to: b).description == "a was renamed to b")
    #expect(CompletedChange.referencesRewritten(in: a).description == "the references in a were rewritten")
    #expect(CompletedChange.removed(a).description == "a was removed")
  }

  // A failure part way cannot be made against a real keychain without a seam in the store, so a `PartialFailure` is
  // tested through its reporting only.
  @Test func aPartialFailureIsReportedAsTheStringFormIs() throws {
    let a = try ItemName("a")
    let b = try ItemName("b")
    let cause = KeystowError.storeUnavailable(reason: "the test made it fail")
    let changes: [CompletedChange] = [.renamed(from: a, to: b), .referencesRewritten(in: b), .removed(a)]
    let streams = CapturedStreams()
    reportPartialFailure(PartialFailure(cause: cause, changes: changes), to: streams)
    let expected = CapturedStreams()
    reportPartialFailure(cause, changes: changes.map(\.description), to: expected)
    #expect(streams.output.isEmpty)
    #expect(streams.error == expected.error)
    #expect(
      streams.error.hasSuffix(
        "keystow: before the failure, a was renamed to b\n"
          + "keystow: before the failure, the references in b were rewritten\n"
          + "keystow: before the failure, a was removed\n"))
    #expect(streams.error.hasPrefix("keystow: \(cause.message)\n"))
  }
}
