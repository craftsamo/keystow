import Foundation
import KeystowTestSupport
import Security
import Testing

@testable import KeystowCore

/// Every store here lives in a throwaway directory, with its password in a throwaway keychain.
@Suite struct StoreTests {
  private let name = try! ItemName("acme/web/TOKEN")
  private let value = try! SecretValue(Array("not-a-real-token".utf8))
  private let document = ItemDocument(exposure: .inject, fields: [FieldKey(.type): .text("token")])

  @Test func isEmptyBeforeItsFirstWrite() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      #expect(!store.exists)
      #expect(try store.items().isEmpty)
      #expect(throws: KeystowError.notFound(name)) { try store.item(name) }
      #expect(throws: KeystowError.notFound(name)) { try store.value(of: name) }
      #expect(!store.exists)
    }
  }

  @Test func createsItselfOnItsFirstWriteAndKeepsItsPassword() throws {
    try withTestStore { testStore in
      try testStore.open().add(name, value: value, document: document)
      #expect(FileManager.default.fileExists(atPath: testStore.path))
      let password = try #require(try testStore.keeper.password(for: testStore.path))
      #expect(password.count == 64)
      let searchList = searchListPaths()
      #expect(!searchList.contains(resolved(testStore.path)))
      #expect(!searchList.contains(resolved(testStore.keeperKeychain.path)))
    }
  }

  @Test func refusesToCreateItselfAgainWhileItsPasswordIsKept() throws {
    try withTestStore { testStore in
      try testStore.open().add(name, value: value, document: document)
      let kept = try testStore.keeper.password(for: testStore.path)
      testStore.removeFile()
      expectExitCode(7) { try testStore.open().add(name, value: value, document: document) }
      #expect(!FileManager.default.fileExists(atPath: testStore.path))
      #expect(try testStore.keeper.password(for: testStore.path) == kept)
    }
  }

  @Test func tellsAStoreThatLostItsFileFromOneNotMadeYet() throws {
    try withTestStore { testStore in
      try testStore.open().checkItsFileIsNotLost()
      try testStore.open().add(name, value: value, document: document)
      try testStore.open().checkItsFileIsNotLost()
      testStore.removeFile()
      expectExitCode(7) { try testStore.open().checkItsFileIsNotLost() }
    }
  }

  @Test func readsBackAnItemItStored() throws {
    try withTestStore { testStore in
      try testStore.open().add(name, value: value, document: document)
      let store = try testStore.open()
      let item = try store.item(name)
      #expect(item.document == document)
      #expect(item.created != nil && item.modified != nil)
      #expect(try store.value(of: name) == value)
    }
  }

  @Test func refusesAnExistingName() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      try store.add(name, value: value, document: document)
      let other = try SecretValue(Array("another".utf8))
      #expect(throws: KeystowError.alreadyExists(name)) { try store.add(name, value: other, document: document) }
      #expect(try store.value(of: name) == value)
    }
  }

  @Test func listsEveryItemSortedByName() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      for raw in ["b/one", "a/two", "B/three"] {
        try store.add(try ItemName(raw), value: value, document: document)
      }
      let items = try testStore.open().items()
      #expect(items.map(\.name.rawValue) == ["B/three", "a/two", "b/one"])
      #expect(items.allSatisfy { $0.document == document })
    }
  }

  @Test func unlocksALockedStoreWithItsKeptPassword() throws {
    try withTestStore { testStore in
      try testStore.open().add(name, value: value, document: document)
      testStore.lock()
      #expect(try testStore.open().value(of: name) == value)
    }
  }

  @Test func isUnavailableWhenItsPasswordIsMissing() throws {
    try withTestStore { testStore in
      try testStore.open().add(name, value: value, document: document)
      testStore.lock()
      try withThrowawayKeychain { empty in
        let store = try testStore.open(keeper: try SecurityToolPasswordKeeper(keychainPath: empty.path))
        expectExitCode(7) { try store.value(of: name) }
        expectExitCode(7) { try store.items() }
      }
    }
  }

  @Test func hasLostNoPasswordBeforeItIsMade() throws {
    try withTestStore { testStore in
      let keeper = CountingKeeper(testStore.keeper)
      let store = try testStore.open(keeper: keeper)
      #expect(try !store.hasLostItsPassword())
      try store.checkItsPasswordIsNotLost()
      #expect(keeper.timesAsked == 0 && !store.exists)
    }
  }

  @Test func asksNothingMoreOfItsKeeperOnceItSawThePasswordItself() throws {
    try withTestStore { testStore in
      let making = CountingKeeper(testStore.keeper)
      let made = try testStore.open(keeper: making)
      try made.add(name, value: value, document: document)
      let askedToMakeIt = making.timesAsked
      #expect(try !made.hasLostItsPassword())
      #expect(making.timesAsked == askedToMakeIt)

      testStore.lock()
      let unlocking = CountingKeeper(testStore.keeper)
      let unlocked = try testStore.open(keeper: unlocking)
      #expect(try unlocked.value(of: name) == value)
      #expect(try !unlocked.hasLostItsPassword())
      #expect(unlocking.timesAsked == 1)
    }
  }

  @Test func asksItsKeeperOfAStoreThatItFoundUnlocked() throws {
    try withTestStore { testStore in
      try testStore.open().add(name, value: value, document: document)
      let keeper = CountingKeeper(testStore.keeper)
      let store = try testStore.open(keeper: keeper)
      #expect(try !store.hasLostItsPassword())
      try store.checkItsPasswordIsNotLost()
      #expect(keeper.timesAsked == 2)
    }
  }

  @Test func hasLostItsPasswordWhenItIsOpenAndNoneIsKept() throws {
    try withTestStore { testStore in
      try testStore.open().add(name, value: value, document: document)
      try withThrowawayKeychain { empty in
        let store = try testStore.open(keeper: try SecurityToolPasswordKeeper(keychainPath: empty.path))
        #expect(try store.hasLostItsPassword())
        #expect(throws: KeystowError.passwordLost(path: testStore.path)) { try store.checkItsPasswordIsNotLost() }
        expectExitCode(7) { try store.checkItsPasswordIsNotLost() }
        #expect(try store.value(of: name) == value)
      }
    }
  }

  @Test func takesAKeeperThatThrowsForNoProofThatItsPasswordIsLost() throws {
    try withTestStore { testStore in
      try testStore.open().add(name, value: value, document: document)
      let unavailable = KeystowError.storeUnavailable(reason: "no keeper here")
      let store = try testStore.open(keeper: DeferredPasswordKeeper { throw unavailable })
      #expect(try !store.hasLostItsPassword())
      try store.checkItsPasswordIsNotLost()
    }
  }

  @Test func isUnavailableRatherThanAskedAboutWhenItIsLockedAndNoPasswordIsKept() throws {
    try withTestStore { testStore in
      try testStore.open().add(name, value: value, document: document)
      testStore.lock()
      try withThrowawayKeychain { empty in
        let store = try testStore.open(keeper: try SecurityToolPasswordKeeper(keychainPath: empty.path))
        #expect(
          throws: KeystowError.storeUnavailable(reason: "its password is missing from the keychain that keeps it")
        ) {
          try store.hasLostItsPassword()
        }
      }
    }
  }

  @Test(arguments: [
    "/Users/someone/Library/Keychains/k.keychain-db", "relative/k.keychain-db", "/tmp/somewhere/login.keychain-db",
  ])
  func refusesAPathItCannotUse(_ path: String) throws {
    try withThrowawayKeychain { keychain in
      let keeper = try SecurityToolPasswordKeeper(keychainPath: keychain.path)
      #expect(throws: KeystowError.self) { try Store(path: path, keeper: keeper) }
    }
  }

  @Test func letsAnyProgramDecryptAnItem() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      try store.add(name, value: value, document: document)
      let keychain = try #require(try store.keychain())
      var query = store.itemQuery(name, keychain)
      query[kSecReturnRef as String] = true
      var result: CFTypeRef?
      #expect(SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess)
      var access: SecAccess?
      #expect(SecKeychainItemCopyAccess(result as! SecKeychainItem, &access) == errSecSuccess)
      let entries = SecAccessCopyMatchingACLList(try #require(access), kSecACLAuthorizationDecrypt) as? [SecACL] ?? []
      #expect(!entries.isEmpty)
      for entry in entries {
        var applications: CFArray?
        var description: CFString?
        var prompt = SecKeychainPromptSelector()
        #expect(SecACLCopyContents(entry, &applications, &description, &prompt) == errSecSuccess)
        #expect(applications == nil)
      }
    }
  }

  @Test func changesAnItemThatIsStillWhatWasExpected() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      try store.add(name, value: value, document: document)
      let changed = ItemDocument(exposure: .explicit, fields: document.fields)
      let rotated = try SecretValue(Array("rotated".utf8))
      try store.update(name, document: changed, expecting: document)
      try store.update(name, value: rotated, expecting: changed, holding: value)
      let held = try testStore.open().reveal(name)
      #expect(held.document == changed && held.value == rotated)
    }
  }

  @Test(arguments: [false, true])
  func leavesAnItemWhoseDocumentIsNotTheExpectedOne(withValue: Bool) throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      try store.add(name, value: value, document: document)
      let other = ItemDocument(exposure: .explicit)
      let rotated = try SecretValue(Array("rotated".utf8))
      let held: SecretValue? = withValue ? value : nil
      #expect(throws: KeystowError.itemChanged(name)) {
        try store.update(name, value: rotated, document: other, expecting: other, holding: held)
      }
      let now = try testStore.open().reveal(name)
      #expect(now.document == document && now.value == value)
    }
  }

  @Test func leavesAnItemThatHoldsAnotherValueThanTheExpectedOne() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      try store.add(name, value: value, document: document)
      let other = try SecretValue(Array("another".utf8))
      let changed = ItemDocument(exposure: .explicit)
      #expect(throws: KeystowError.itemChanged(name)) {
        try store.update(name, value: other, document: changed, expecting: document, holding: other)
      }
      let now = try testStore.open().reveal(name)
      #expect(now.document == document && now.value == value)
    }
  }

  @Test func leavesAnItemThatHoldsWhatNoValueCanBe() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      try store.add(name, value: value, document: document)
      let keychain = try #require(try store.keychain())
      let written: [String: Any] = [kSecValueData as String: Data([0])]
      #expect(SecItemUpdate(store.itemQuery(name, keychain) as CFDictionary, written as CFDictionary) == errSecSuccess)
      let before = try rawItem(of: name, in: testStore)
      #expect(throws: KeystowError.itemChanged(name)) {
        try store.update(name, value: value, expecting: document, holding: value)
      }
      #expect(try rawItem(of: name, in: testStore) == before)
    }
  }

  @Test(arguments: [false, true])
  func makesNothingOfAnItemThatIsGone(withValue: Bool) throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      try store.add(name, value: value, document: document)
      try testStore.open().remove(name)
      let held: SecretValue? = withValue ? value : nil
      #expect(throws: KeystowError.itemChanged(name)) {
        try store.update(name, value: value, expecting: document, holding: held)
      }
      #expect(try testStore.open().items().isEmpty)
    }
  }

  @Test func makesNothingOfAnItemWhoseStoreLostItsFile() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      try store.add(name, value: value, document: document)
      testStore.removeFile()
      #expect(throws: KeystowError.itemChanged(name)) {
        try store.update(name, value: value, expecting: document)
      }
      #expect(!FileManager.default.fileExists(atPath: testStore.path))
    }
  }

  @Test(arguments: [false, true])
  func leavesAnItemThatBecameOneOfALaterFormat(withValue: Bool) throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      try store.add(name, value: value, document: document)
      try store.remove(name)
      try testStore.addItemOfALaterFormat(name.rawValue)
      let before = try rawItem(of: name, in: testStore)
      let held: SecretValue? = withValue ? value : nil
      let rotated = try SecretValue(Array("rotated".utf8))
      #expect(throws: KeystowError.itemChanged(name)) {
        try store.update(name, value: rotated, document: document, expecting: document, holding: held)
      }
      #expect(try rawItem(of: name, in: testStore) == before)
    }
  }

  /// The document and the data of the item `name` as the keychain holds them, whether this version reads them or not.
  private func rawItem(of name: ItemName, in testStore: TestStore) throws -> [Data] {
    let store = try testStore.open()
    let keychain = try #require(try store.keychain())
    var query = store.itemQuery(name, keychain)
    query[kSecReturnAttributes as String] = true
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: CFTypeRef?
    #expect(SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess)
    let found = try #require(result as? [String: Any])
    let document = try #require(found[kSecAttrGeneric as String] as? Data)
    return [document, try #require(found[kSecValueData as String] as? Data)]
  }

  @Test func listsAnItemOfALaterFormatButRefusesToReadItsValue() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      try store.add(name, value: value, document: document)
      let later = try ItemName("acme/later")
      try testStore.addItemOfALaterFormat(later.rawValue)
      let items = try testStore.open().items()
      #expect(items.map(\.name) == [later, name])
      #expect(items.first?.document == nil)
      #expect(try store.item(later).document == nil)
      expectExitCode(7) { try store.value(of: later) }
    }
  }
}

/// A keeper that passes every call on to another one, and counts how often it was asked for a password.
private final class CountingKeeper: StorePasswordKeeper {
  private let keeper: any StorePasswordKeeper
  private(set) var timesAsked = 0

  init(_ keeper: any StorePasswordKeeper) {
    self.keeper = keeper
  }

  func password(for storePath: String) throws -> String? {
    timesAsked += 1
    return try keeper.password(for: storePath)
  }

  func keep(_ password: String, for storePath: String) throws {
    try keeper.keep(password, for: storePath)
  }

  func forget(for storePath: String) throws {
    try keeper.forget(for: storePath)
  }
}

/// Expects `body` to fail with a ``KeystowError`` of exit code `code`.
func expectExitCode(_ code: Int32, sourceLocation: SourceLocation = #_sourceLocation, _ body: () throws -> some Any) {
  do {
    _ = try body()
    Issue.record("expected exit code \(code), but nothing failed", sourceLocation: sourceLocation)
  } catch let error as KeystowError {
    #expect(error.exitCode == code, "\(error.message)", sourceLocation: sourceLocation)
  } catch {
    Issue.record("expected a KeystowError, got \(error)", sourceLocation: sourceLocation)
  }
}

/// `path` with its symbolic links resolved, as the search list holds paths.
func resolved(_ path: String) -> String {
  URL(fileURLWithPath: path).resolvingSymlinksInPath().path
}

/// The paths of the keychains in the user's search list.
func searchListPaths() -> [String] {
  var list: CFArray?
  guard SecKeychainCopySearchList(&list) == errSecSuccess, let keychains = list as? [SecKeychain] else { return [] }
  return keychains.compactMap { keychain in
    var length = UInt32(PATH_MAX)
    var buffer = [CChar](repeating: 0, count: Int(length))
    guard SecKeychainGetPath(keychain, &length, &buffer) == errSecSuccess else { return nil }
    return resolved(String(cString: buffer))
  }
}
