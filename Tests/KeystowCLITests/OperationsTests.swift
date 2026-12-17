import KeystowCore
import KeystowTestSupport
import Synchronization
import Testing

@testable import KeystowCLI

/// The operations behind `check`, `show` and `open`, which write to no stream. Every store is a throwaway one.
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
}
