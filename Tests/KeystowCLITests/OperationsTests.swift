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
}
