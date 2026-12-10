import Foundation
import KeystowTestSupport
import Testing

@testable import KeystowCore

/// The injection on stores that cannot be read, and on a launch that reads no secret. Every store here lives in a
/// throwaway directory, with its password in a throwaway keychain.
@Suite struct InjectionStoreTests {
  private typealias Fixture = InjectionFixture

  /// Counts the keepers a store asked for.
  private final class Makes {
    var count = 0
  }

  private let declarations = [
    Declaration(
      base: Mappings(
        folders: [Fixture.folder("acme/web/"), Fixture.folder("acme/api/"), Fixture.folder("acme/web/")],
        secrets: ["ONE": Fixture.name("acme/one"), "TWO": Fixture.name("acme/two")],
        settings: ["MODE": "text"], required: ["ONE", "MODE", "ABSENT"]))
  ]

  private func addItems(_ testStore: TestStore) throws {
    let store = try testStore.open()
    for raw in ["acme/one", "acme/two", "acme/web/IN_WEB", "acme/api/IN_API"] { try Fixture.add(store, raw) }
  }

  /// Checks what a store that cannot be read comes to.
  private func expectUnreadable(_ result: Injection) {
    #expect(Fixture.values(result) == ["MODE": "text"])
    #expect(result.unsupplied == ["ONE", "TWO"])
    #expect(result.unlistedFolders == [Fixture.folder("acme/web/"), Fixture.folder("acme/api/")])
    #expect(result.unusableItems.isEmpty)
    #expect(result.missingRequired == ["ABSENT", "ONE"])
  }

  @Test func reportsAnItemThatCannotBeSuppliedAsUnsupplied() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      try Fixture.add(store, "acme/ok")
      try Fixture.add(store, "acme/explicit", exposure: .explicit)
      try Fixture.add(store, "acme/protected", exposure: .protected)
      try testStore.addItemOfALaterFormat("acme/later")
      let result = Fixture.inject(
        [
          declaration(secrets: [
            "OK": "acme/ok", "MISSING": "acme/missing", "EXPLICIT": "acme/explicit", "PROTECTED": "acme/protected",
            "LATER": "acme/later",
          ])
        ], on: testStore)
      #expect(Fixture.values(result) == ["OK": Fixture.fakeValue])
      #expect(result.unsupplied == ["EXPLICIT", "LATER", "MISSING", "PROTECTED"])
    }
  }

  @Test func leavesOutSilentlyTheFolderItemsThatNoLaunchMayReceive() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      try Fixture.add(store, "acme/web/OK")
      try Fixture.add(store, "acme/web/EXPLICIT", exposure: .explicit)
      try Fixture.add(store, "acme/web/PROTECTED", exposure: .protected)
      try testStore.addItemOfALaterFormat("acme/web/LATER")
      let result = Fixture.inject([declaration(folders: ["acme/web/"])], on: testStore)
      #expect(Fixture.values(result) == ["OK": Fixture.fakeValue])
      #expect(result.unsupplied == ["LATER"])
      #expect(result.unusableItems.isEmpty && result.unlistedFolders.isEmpty)
    }
  }

  @Test func reportsTheFolderItemsWhoseLastPartCannotBeAVariable() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      for raw in ["acme/web/not.a.variable", "acme/web/KEYSTOW_X", "acme/web/FINE", "acme/api/1ST"] {
        try Fixture.add(store, raw)
      }
      let result = Fixture.inject([declaration(folders: ["acme/web/", "acme/api/", "acme/web/"])], on: testStore)
      #expect(result.variables.map(\.name) == ["FINE"])
      #expect(
        result.unusableItems.map(\.rawValue) == ["acme/api/1ST", "acme/web/KEYSTOW_X", "acme/web/not.a.variable"])
    }
  }

  @Test func readsAFolderNamedTwiceOnce() throws {
    try withTestStore { testStore in
      try Fixture.add(testStore.open(), "acme/web/V")
      let once = Fixture.inject([declaration(folders: ["acme/web/"])], on: testStore)
      let twice = Fixture.inject(
        [declaration(folders: ["acme/web/", "acme/web/"], variants: ["prod": mappings(folders: ["acme/web/"])])],
        variant: "prod", on: testStore)
      #expect(twice == once)
    }
  }

  @Test func listsNothingAndSuppliesNothingFromAStoreThatDoesNotExistYet() throws {
    try withTestStore { testStore in
      let openings = Openings()
      let result = Fixture.inject(
        [declaration(folders: ["acme/web/"], secrets: ["V": "acme/KEY"], settings: ["S": "text"])], on: testStore,
        openings: openings)
      #expect(Fixture.values(result) == ["S": "text"])
      #expect(result.unsupplied == ["V"])
      #expect(result.unlistedFolders.isEmpty && result.unusableItems.isEmpty)
      #expect(openings.count == 1)
      let store = try testStore.open()
      #expect(!store.exists)
    }
  }

  @Test func countsAStoreWhoseKeeperHasNoPasswordAsUnreadableAndAsksItOnce() throws {
    try withTestStore { testStore in
      try addItems(testStore)
      testStore.lock()
      try withThrowawayKeychain { empty in
        let makes = Makes()
        let keeper = DeferredPasswordKeeper {
          makes.count += 1
          return try SecurityToolPasswordKeeper(keychainPath: empty.path)
        }
        let openings = Openings()
        let result = Fixture.inject(declarations, on: testStore, keeper: keeper, openings: openings)
        expectUnreadable(result)
        #expect(openings.count == 1)
        #expect(makes.count == 1)
      }
    }
  }

  @Test func countsAStoreThatCannotBeOpenedAsUnreadable() throws {
    var opened = 0
    let result = Injection.resolve(
      InjectionRequest(
        declarations: declarations, isSet: { _ in false },
        openStore: {
          opened += 1
          throw KeystowError.storeUnavailable(reason: "no store here")
        }))
    expectUnreadable(result)
    #expect(opened == 1)
  }

  @Test func countsAnyErrorWhileOpeningAsUnreadable() throws {
    var opened = 0
    let result = Injection.resolve(
      InjectionRequest(
        declarations: declarations, isSet: { _ in false },
        openStore: {
          opened += 1
          throw KeystowError.invalidUsage(reason: "not about the store")
        }))
    expectUnreadable(result)
    #expect(opened == 1)
  }

  @Test func readsNoSecretAndNoFolderWhenWithholdingSecrets() throws {
    try withTestStore { testStore in
      try addItems(testStore)
      let openings = Openings()
      let result = Fixture.inject(declarations, withholdsSecrets: true, on: testStore, openings: openings)
      expectUnreadable(result)
      #expect(openings.count == 0)
    }
  }

  @Test func stillPassesTheVariablesThatAreSetOrNeedNoStoreWhenWithholdingSecrets() throws {
    try withTestStore { testStore in
      let result = Fixture.inject(
        declarations, alreadySet: ["ONE", "ABSENT"], withholdsSecrets: true, on: testStore)
      #expect(Fixture.values(result) == ["MODE": "text"])
      #expect(result.unsupplied == ["TWO"])
      #expect(result.missingRequired.isEmpty)
    }
  }

  @Test func listsAFolderNamedTwiceOnceWhenItCannotBeListed() throws {
    var opened = 0
    let result = Injection.resolve(
      InjectionRequest(
        declarations: declarations + declarations, isSet: { _ in false },
        openStore: {
          opened += 1
          throw KeystowError.storeUnavailable(reason: "no store here")
        }))
    #expect(result.unlistedFolders == [Fixture.folder("acme/web/"), Fixture.folder("acme/api/")])
    #expect(opened == 1)
  }
}
