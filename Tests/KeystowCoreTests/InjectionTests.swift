import Foundation
import KeystowTestSupport
import Testing

@testable import KeystowCore

/// How often a request opened its store.
final class Openings {
  var count = 0
}

/// What the injection tests share: names, items, and a request on a throwaway store.
enum InjectionFixture {
  static let fakeValue = "not-a-real-value-1"

  static func name(_ raw: String) -> ItemName { try! ItemName(raw) }

  static func folder(_ raw: String) -> Folder { try! Folder(raw) }

  /// Adds the item `raw`, holding `text`, to `store`.
  static func add(_ store: Store, _ raw: String, _ text: String = fakeValue, exposure: Exposure = .inject) throws {
    try store.add(name(raw), value: SecretValue(Array(text.utf8)), document: ItemDocument(exposure: exposure))
  }

  /// The injection that `declarations` and the `repository`'s come to on `testStore`, counting the openings of its
  /// store. Of the variables in `alreadySet`, those in `givingWay` were passed by a command outside repositories.
  static func inject(
    _ declarations: [Declaration], repository: Declaration? = nil, variant: String? = nil,
    alreadySet: Set<String> = [], givingWay: Set<String> = [], withholdsSecrets: Bool = false,
    on testStore: TestStore, keeper: (any StorePasswordKeeper)? = nil, openings: Openings = Openings()
  ) -> Injection {
    Injection.resolve(
      InjectionRequest(
        declarations: declarations, repository: repository, variant: variant, isSet: { alreadySet.contains($0) },
        givesWay: { givingWay.contains($0) }, withholdsSecrets: withholdsSecrets,
        openStore: {
          openings.count += 1
          return try testStore.open(keeper: keeper)
        }))
  }

  /// Each variable's value as text, by name.
  static func values(_ injection: Injection) -> [String: String] {
    Dictionary(uniqueKeysWithValues: injection.variables.map { ($0.name, String(decoding: $0.value, as: UTF8.self)) })
  }
}

/// A declaration whose folders and items are given by their names.
func declaration(
  folders: [String] = [], secrets: [String: String] = [:], settings: [String: String] = [:],
  required: [String] = [], variants: [String: Mappings] = [:]
) -> Declaration {
  Declaration(
    base: mappings(folders: folders, secrets: secrets, settings: settings, required: required), variants: variants)
}

/// Mappings whose folders and items are given by their names.
func mappings(
  folders: [String] = [], secrets: [String: String] = [:], settings: [String: String] = [:],
  required: [String] = []
) -> Mappings {
  Mappings(
    folders: folders.map(InjectionFixture.folder), secrets: secrets.mapValues(InjectionFixture.name),
    settings: settings, required: required)
}

/// Every store here lives in a throwaway directory, with its password in a throwaway keychain.
@Suite struct InjectionTests {
  private typealias Fixture = InjectionFixture

  @Test func suppliesTheItemAVariableIsMappedTo() throws {
    try withTestStore { testStore in
      try Fixture.add(testStore.open(), "acme/KEY", "not-a-real-value-2")
      let openings = Openings()
      let result = Fixture.inject(
        [declaration(secrets: ["API_KEY": "acme/KEY"])], on: testStore, openings: openings)
      #expect(Fixture.values(result) == ["API_KEY": "not-a-real-value-2"])
      #expect(result.unsupplied.isEmpty && result.unlistedFolders.isEmpty && result.unusableItems.isEmpty)
      #expect(openings.count == 1)
    }
  }

  @Test func suppliesTheDirectItemsOfAFolderSortedByName() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      for raw in ["acme/web/ZED", "acme/web/API_KEY", "acme/web/deep/KEY", "acme/webapp/KEY", "acme/web"] {
        try Fixture.add(store, raw)
      }
      let result = Fixture.inject([declaration(folders: ["acme/web/"])], on: testStore)
      #expect(result.variables.map(\.name) == ["API_KEY", "ZED"])
      #expect(result.unsupplied.isEmpty)
    }
  }

  @Test func passesASettingAndNeverOpensTheStoreForIt() throws {
    try withTestStore { testStore in
      let openings = Openings()
      let result = Fixture.inject(
        [declaration(settings: ["MODE": "dev mode", "EMPTY": ""])], on: testStore, openings: openings)
      #expect(Fixture.values(result) == ["MODE": "dev mode", "EMPTY": ""])
      #expect(openings.count == 0)
    }
  }

  @Test func laysFoldersUnderSecretsUnderSettings() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      try Fixture.add(store, "acme/web/V1", "not-a-real-value-folder")
      try Fixture.add(store, "acme/web/V2", "not-a-real-value-folder")
      try Fixture.add(store, "acme/other", "not-a-real-value-secret")
      let result = Fixture.inject(
        [
          declaration(
            folders: ["acme/web/"], secrets: ["V1": "acme/other", "V2": "acme/other"], settings: ["V2": "setting"])
        ], on: testStore)
      #expect(Fixture.values(result) == ["V1": "not-a-real-value-secret", "V2": "setting"])
    }
  }

  @Test func letsALaterFolderWinOverAnEarlierOne() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      try Fixture.add(store, "one/V", "not-a-real-value-one")
      try Fixture.add(store, "one/ONLY_ONE", "not-a-real-value-one")
      try Fixture.add(store, "two/V", "not-a-real-value-two")
      let result = Fixture.inject([declaration(folders: ["one/", "two/"])], on: testStore)
      #expect(Fixture.values(result) == ["V": "not-a-real-value-two", "ONLY_ONE": "not-a-real-value-one"])
      let reversed = Fixture.inject([declaration(folders: ["two/", "one/"])], on: testStore)
      #expect(Fixture.values(reversed)["V"] == "not-a-real-value-one")
    }
  }

  @Test func letsALaterDeclarationWinOverAnEarlierOne() throws {
    try withTestStore { testStore in
      try Fixture.add(testStore.open(), "acme/KEY", "not-a-real-value-item")
      let result = Fixture.inject(
        [
          declaration(secrets: ["V": "acme/KEY"], settings: ["W": "early"]),
          declaration(settings: ["V": "late"]),
          declaration(secrets: ["W": "acme/KEY"]),
        ], on: testStore)
      #expect(Fixture.values(result) == ["V": "late", "W": "not-a-real-value-item"])
    }
  }

  @Test func laysAVariantOverItsBaseWithItsFoldersToo() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      try Fixture.add(store, "base/V", "not-a-real-value-base")
      try Fixture.add(store, "prod/V", "not-a-real-value-prod")
      try Fixture.add(store, "prod/EXTRA", "not-a-real-value-prod")
      let declarations = [
        declaration(
          folders: ["base/"], settings: ["MODE": "base"],
          variants: ["prod": mappings(folders: ["prod/"], settings: ["MODE": "prod"])])
      ]
      #expect(
        Fixture.values(Fixture.inject(declarations, variant: "prod", on: testStore))
          == ["V": "not-a-real-value-prod", "EXTRA": "not-a-real-value-prod", "MODE": "prod"])
      #expect(
        Fixture.values(Fixture.inject(declarations, variant: "other", on: testStore))
          == ["V": "not-a-real-value-base", "MODE": "base"])
      #expect(
        Fixture.values(Fixture.inject(declarations, on: testStore))
          == ["V": "not-a-real-value-base", "MODE": "base"])
    }
  }

  @Test func appliesTheBaseAloneToADeclarationWithoutTheVariant() throws {
    try withTestStore { testStore in
      let result = Fixture.inject(
        [
          declaration(settings: ["A": "base-a"], variants: ["prod": mappings(settings: ["A": "prod-a"])]),
          declaration(settings: ["B": "base-b"], variants: ["test": mappings(settings: ["B": "test-b"])]),
        ], variant: "prod", on: testStore)
      #expect(Fixture.values(result) == ["A": "prod-a", "B": "base-b"])
    }
  }

  @Test func leavesAVariableThatIsSetAloneAndNeverReadsItsItem() throws {
    try withTestStore { testStore in
      let openings = Openings()
      let result = Fixture.inject(
        [declaration(secrets: ["V": "acme/missing"], settings: ["W": "text"], required: ["V"])],
        alreadySet: ["V", "W"], on: testStore, openings: openings)
      #expect(
        result == Injection(variables: [], unsupplied: [], unlistedFolders: [], unusableItems: [], missingRequired: []))
      #expect(openings.count == 0)
    }
  }

  @Test func opensTheStoreForAFolderEvenWhenEveryVariableIsSet() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      try Fixture.add(store, "acme/web/V")
      let openings = Openings()
      let result = Fixture.inject(
        [declaration(folders: ["acme/web/"])], alreadySet: ["V"], on: testStore, openings: openings)
      #expect(result.variables.isEmpty && result.unsupplied.isEmpty)
      #expect(openings.count == 1)
    }
  }

  @Test func reportsTheRequiredVariablesThatAreNeitherSuppliedNorSet() throws {
    try withTestStore { testStore in
      try Fixture.add(testStore.open(), "acme/KEY")
      let result = Fixture.inject(
        [
          declaration(
            secrets: ["SUPPLIED": "acme/KEY", "GONE": "acme/missing"],
            required: ["SUPPLIED", "SET", "GONE", "NOWHERE"],
            variants: ["prod": mappings(required: ["ADDED", "GONE"])])
        ], variant: "prod", alreadySet: ["SET", "ADDED"], on: testStore)
      #expect(result.missingRequired == ["GONE", "NOWHERE"])
      #expect(result.unsupplied == ["GONE"])
      let base = Fixture.inject(
        [declaration(required: ["B"], variants: ["prod": mappings(required: ["A"])])], on: testStore)
      #expect(base.missingRequired == ["B"])
      let variant = Fixture.inject(
        [declaration(required: ["B"], variants: ["prod": mappings(required: ["A"])])], variant: "prod", on: testStore)
      #expect(variant.missingRequired == ["A", "B"])
    }
  }

  @Test func saysNothingWhenEverythingWasPassed() {
    let injection = Injection(
      variables: [], unsupplied: [], unlistedFolders: [], unusableItems: [], missingRequired: ["A"])
    #expect(injection.notices(withheld: false).isEmpty)
    #expect(injection.notices(withheld: true).isEmpty)
  }

  @Test func saysWhatCouldNotBePassedInOrder() {
    let injection = Injection(
      variables: [], unsupplied: ["A", "B"], unlistedFolders: [Fixture.folder("x/"), Fixture.folder("y/z/")],
      unusableItems: [Fixture.name("x/not.a.variable"), Fixture.name("x/KEYSTOW_X")], missingRequired: [])
    #expect(
      injection.notices(withheld: false) == [
        "left out, since the last part of each name cannot be a variable: x/not.a.variable, x/KEYSTOW_X",
        "folders that could not be listed: x/, y/z/", "not supplied: A, B",
      ])
    #expect(
      injection.notices(withheld: true) == [
        "left out, since the last part of each name cannot be a variable: x/not.a.variable, x/KEYSTOW_X",
        "folders not listed while KEYSTOW_NO_REVEAL is set: x/, y/z/", "withheld while KEYSTOW_NO_REVEAL is set: A, B",
      ])
  }

  @Test func saysOnlyWhatThereIsToSay() {
    let injection = Injection(
      variables: [], unsupplied: ["A"], unlistedFolders: [], unusableItems: [], missingRequired: [])
    #expect(injection.notices(withheld: false) == ["not supplied: A"])
  }

  @Test func neverShowsAVariablesValue() {
    let variable = Injection.Variable(name: "API_KEY", value: Array(Fixture.fakeValue.utf8))
    #expect(variable.description == "API_KEY=<value>")
    #expect(variable.debugDescription == "API_KEY=<value>")
    #expect(Mirror(reflecting: variable).children.isEmpty)
    #expect(!String(reflecting: variable).contains(Fixture.fakeValue))
    #expect(
      !String(
        describing: Injection(
          variables: [variable], unsupplied: [], unlistedFolders: [], unusableItems: [], missingRequired: [])
      ).contains(Fixture.fakeValue))
    var dumped = ""
    dump(variable, to: &dumped)
    #expect(!dumped.contains(Fixture.fakeValue))
  }
}
