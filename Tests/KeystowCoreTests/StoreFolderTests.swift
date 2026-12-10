import Foundation
import KeystowTestSupport
import Testing

@testable import KeystowCore

/// Every store here lives in a throwaway directory, with its password in a throwaway keychain.
@Suite struct StoreFolderTests {
  private let value = try! SecretValue(Array("not-a-real-value-1".utf8))
  private let document = ItemDocument(exposure: .inject)

  private func names(_ items: [StoredItem]) -> [String] { items.map(\.name.rawValue) }

  @Test func listsTheDirectItemsOfAFolderSorted() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      for raw in [
        "acme/web/ZED", "acme/web/API_KEY", "acme/web/deep/KEY", "acme/webapp/KEY", "acme/web", "acme/other/KEY", "top",
      ] {
        try store.add(try ItemName(raw), value: value, document: document)
      }
      let folder = try Folder("acme/web/")
      #expect(names(try testStore.open().items(directlyIn: folder)) == ["acme/web/API_KEY", "acme/web/ZED"])
    }
  }

  @Test func listsTheTopLevelItemsForTheFolderOfEveryItem() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      for raw in ["b", "a", "c/d"] { try store.add(try ItemName(raw), value: value, document: document) }
      #expect(names(try store.items(directlyIn: .all)) == ["a", "b"])
    }
  }

  @Test func listsNothingForAFolderThatHoldsNothing() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      try store.add(try ItemName("a/b"), value: value, document: document)
      #expect(try store.items(directlyIn: try Folder("c/")).isEmpty)
    }
  }

  @Test func listsNothingForAStoreThatDoesNotExist() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      #expect(try store.items(directlyIn: try Folder("acme/")).isEmpty)
      #expect(!store.exists)
    }
  }

  @Test func givesAnItemOfALaterFormatWithoutADocument() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      try store.add(try ItemName("acme/KNOWN"), value: value, document: document)
      try testStore.addItemOfALaterFormat("acme/LATER")
      let items = try store.items(directlyIn: try Folder("acme/"))
      #expect(names(items) == ["acme/KNOWN", "acme/LATER"])
      #expect(items[0].document == document)
      #expect(items[1].document == nil)
    }
  }
}

/// A keeper that is made only when it is asked for something.
@Suite struct DeferredPasswordKeeperTests {
  private final class Makes {
    var count = 0
  }

  private let storePath = "/tmp/a store path with spaces/keystow.keychain-db"
  private let password = "abc123"

  @Test func makesNothingUntilItIsAsked() throws {
    try withThrowawayKeychain { keychain in
      let makes = Makes()
      _ = DeferredPasswordKeeper {
        makes.count += 1
        return try SecurityToolPasswordKeeper(keychainPath: keychain.path)
      }
      #expect(makes.count == 0)
    }
  }

  @Test func makesTheKeeperForEachCallAndPassesItOn() throws {
    try withThrowawayKeychain { keychain in
      let makes = Makes()
      let keeper = DeferredPasswordKeeper {
        makes.count += 1
        return try SecurityToolPasswordKeeper(keychainPath: keychain.path)
      }
      #expect(try keeper.password(for: storePath) == nil)
      #expect(makes.count == 1)
      try keeper.keep(password, for: storePath)
      #expect(makes.count == 2)
      #expect(try keeper.password(for: storePath) == password)
      #expect(makes.count == 3)
      try keeper.forget(for: storePath)
      #expect(makes.count == 4)
      #expect(try SecurityToolPasswordKeeper(keychainPath: keychain.path).password(for: storePath) == nil)
    }
  }

  @Test func neverMakesTheKeeperForAnUnlockedStore() throws {
    try withTestStore { testStore in
      let name = try ItemName("a")
      let value = try SecretValue(Array("not-a-real-value-1".utf8))
      try testStore.open().add(name, value: value, document: ItemDocument(exposure: .inject))
      let unavailable = KeystowError.storeUnavailable(reason: "no keeper here")
      let store = try testStore.open(keeper: DeferredPasswordKeeper { throw unavailable })
      #expect(try store.value(of: name) == value)
    }
  }

  @Test func makesTheKeeperForALockedStore() throws {
    try withTestStore { testStore in
      let name = try ItemName("a")
      let value = try SecretValue(Array("not-a-real-value-1".utf8))
      try testStore.open().add(name, value: value, document: ItemDocument(exposure: .inject))
      testStore.lock()
      let unavailable = KeystowError.storeUnavailable(reason: "no keeper here")
      let store = try testStore.open(keeper: DeferredPasswordKeeper { throw unavailable })
      #expect(throws: unavailable) { try store.value(of: name) }
    }
  }
}
