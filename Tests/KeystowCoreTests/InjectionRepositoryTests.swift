import Foundation
import KeystowTestSupport
import Testing

@testable import KeystowCore

/// The repository's declaration over a variable that was passed by a command outside repositories, and so gives way
/// to it. Every store here lives in a throwaway directory, with its password in a throwaway keychain.
@Suite struct InjectionRepositoryTests {
  private typealias Fixture = InjectionFixture

  private let passedValue = "not-a-real-value-passed"
  private let repositoryValue = "not-a-real-value-repository"

  @Test func laysTheRepositorysDeclarationOverTheOnesBeforeIt() throws {
    try withTestStore { testStore in
      try Fixture.add(testStore.open(), "acme/KEY", repositoryValue)
      let result = Fixture.inject(
        [declaration(secrets: ["V": "acme/missing"], settings: ["MODE": "own", "OWN": "own"])],
        repository: declaration(secrets: ["V": "acme/KEY"], settings: ["MODE": "repository"]), on: testStore)
      #expect(Fixture.values(result) == ["MODE": "repository", "OWN": "own", "V": repositoryValue])
    }
  }

  @Test func replacesASetVariableThatGivesWayWithASecretOfTheRepository() throws {
    try withTestStore { testStore in
      try Fixture.add(testStore.open(), "acme/KEY", repositoryValue)
      let result = Fixture.inject(
        [], repository: declaration(secrets: ["TOKEN": "acme/KEY"]), alreadySet: ["TOKEN"], givingWay: ["TOKEN"],
        on: testStore)
      #expect(Fixture.values(result) == ["TOKEN": repositoryValue])
      #expect(result.unsupplied.isEmpty && result.missingRequired.isEmpty)
    }
  }

  @Test func replacesASetVariableThatGivesWayWithASettingOfTheRepositoryWithoutOpeningTheStore() throws {
    try withTestStore { testStore in
      let openings = Openings()
      let result = Fixture.inject(
        [], repository: declaration(settings: ["MODE": "repository"]), alreadySet: ["MODE"], givingWay: ["MODE"],
        on: testStore, openings: openings)
      #expect(Fixture.values(result) == ["MODE": "repository"])
      #expect(openings.count == 0)
    }
  }

  @Test func replacesASetVariableThatGivesWayWithAnItemOfAFolderOfTheRepository() throws {
    try withTestStore { testStore in
      try Fixture.add(testStore.open(), "acme/web/TOKEN", repositoryValue)
      let result = Fixture.inject(
        [], repository: declaration(folders: ["acme/web/"]), alreadySet: ["TOKEN"], givingWay: ["TOKEN"],
        on: testStore)
      #expect(Fixture.values(result) == ["TOKEN": repositoryValue])
    }
  }

  @Test func replacesNothingWhereOnlyTheCommandsOwnDeclarationMapsTheVariable() throws {
    try withTestStore { testStore in
      try Fixture.add(testStore.open(), "acme/KEY", repositoryValue)
      let openings = Openings()
      let result = Fixture.inject(
        [declaration(secrets: ["TOKEN": "acme/KEY"], settings: ["MODE": "own"])],
        repository: declaration(settings: ["OTHER": "repository"]), alreadySet: ["TOKEN", "MODE"],
        givingWay: ["TOKEN", "MODE"], on: testStore, openings: openings)
      #expect(Fixture.values(result) == ["OTHER": "repository"])
      #expect(result.unsupplied.isEmpty)
      #expect(openings.count == 0)
    }
  }

  @Test func replacesTheCommandsOwnMappingWhereTheRepositoryMapsTheVariableAgain() throws {
    try withTestStore { testStore in
      try Fixture.add(testStore.open(), "acme/OWN", passedValue)
      try Fixture.add(testStore.open(), "acme/REPO", repositoryValue)
      let result = Fixture.inject(
        [declaration(secrets: ["TOKEN": "acme/OWN"])], repository: declaration(secrets: ["TOKEN": "acme/REPO"]),
        alreadySet: ["TOKEN"], givingWay: ["TOKEN"], on: testStore)
      #expect(Fixture.values(result) == ["TOKEN": repositoryValue])
    }
  }

  @Test func leavesASetVariableThatDoesNotGiveWayAlone() throws {
    try withTestStore { testStore in
      let openings = Openings()
      let result = Fixture.inject(
        [],
        repository: declaration(
          secrets: ["TOKEN": "acme/missing"], settings: ["MODE": "repository"], required: ["TOKEN"]),
        alreadySet: ["TOKEN", "MODE"], givingWay: ["OTHER"], on: testStore, openings: openings)
      #expect(
        result == Injection(variables: [], unsupplied: [], unlistedFolders: [], unusableItems: [], missingRequired: []))
      #expect(openings.count == 0)
    }
  }

  @Test func leavesAVariableThatGivesWayAloneWhenItIsNotSet() throws {
    try withTestStore { testStore in
      let result = Fixture.inject(
        [], repository: declaration(settings: ["MODE": "repository"]), givingWay: ["MODE"], on: testStore)
      #expect(Fixture.values(result) == ["MODE": "repository"])
    }
  }

  @Test func laysAVariantOfTheRepositoryAsItsBaseReplaces() throws {
    try withTestStore { testStore in
      try Fixture.add(testStore.open(), "acme/BASE", repositoryValue)
      try Fixture.add(testStore.open(), "acme/PROD", "not-a-real-value-prod")
      let repository = declaration(
        secrets: ["TOKEN": "acme/BASE"], settings: ["MODE": "base"],
        variants: ["prod": mappings(secrets: ["TOKEN": "acme/PROD"], settings: ["MODE": "prod"])])
      let result = Fixture.inject(
        [], repository: repository, variant: "prod", alreadySet: ["TOKEN", "MODE"], givingWay: ["TOKEN", "MODE"],
        on: testStore)
      #expect(Fixture.values(result) == ["TOKEN": "not-a-real-value-prod", "MODE": "prod"])
      let base = Fixture.inject(
        [], repository: repository, alreadySet: ["TOKEN", "MODE"], givingWay: ["TOKEN", "MODE"], on: testStore)
      #expect(Fixture.values(base) == ["TOKEN": repositoryValue, "MODE": "base"])
    }
  }

  @Test func replacesWithTheBaseWhereTheRepositoryHasNoSuchVariant() throws {
    try withTestStore { testStore in
      let result = Fixture.inject(
        [], repository: declaration(settings: ["MODE": "base"]), variant: "prod", alreadySet: ["MODE"],
        givingWay: ["MODE"], on: testStore)
      #expect(Fixture.values(result) == ["MODE": "base"])
    }
  }

  @Test func countsARequiredVariableThatGivesWayAsMissingWhenItCannotBeSupplied() throws {
    try withTestStore { testStore in
      let result = Fixture.inject(
        [], repository: declaration(secrets: ["TOKEN": "acme/missing"], required: ["TOKEN"]),
        alreadySet: ["TOKEN"], givingWay: ["TOKEN"], on: testStore)
      #expect(result.variables.isEmpty)
      #expect(result.unsupplied == ["TOKEN"])
      #expect(result.missingRequired == ["TOKEN"])
    }
  }

  @Test func countsARequiredVariableThatGivesWayAsMetWhenItIsSupplied() throws {
    try withTestStore { testStore in
      try Fixture.add(testStore.open(), "acme/KEY", repositoryValue)
      let result = Fixture.inject(
        [], repository: declaration(secrets: ["TOKEN": "acme/KEY"], required: ["TOKEN"]),
        alreadySet: ["TOKEN"], givingWay: ["TOKEN"], on: testStore)
      #expect(result.missingRequired.isEmpty)
    }
  }

  @Test func countsARequiredVariableAsMetWhereTheRepositoryDoesNotMapIt() throws {
    try withTestStore { testStore in
      let result = Fixture.inject(
        [declaration(secrets: ["TOKEN": "acme/missing"], required: ["TOKEN"])],
        repository: declaration(settings: ["OTHER": "x"]), alreadySet: ["TOKEN"], givingWay: ["TOKEN"],
        on: testStore)
      #expect(result.missingRequired.isEmpty)
    }
  }

  @Test func keepsASetVariableThatAFolderWhichCannotBeListedWouldHaveGiven() throws {
    try withTestStore { testStore in
      let openings = Openings()
      let result = Fixture.inject(
        [], repository: declaration(folders: ["acme/web/"], required: ["TOKEN"]), alreadySet: ["TOKEN"],
        givingWay: ["TOKEN"], withholdsSecrets: true, on: testStore, openings: openings)
      #expect(result.variables.isEmpty && result.unsupplied.isEmpty)
      #expect(result.unlistedFolders == [Fixture.folder("acme/web/")])
      #expect(result.missingRequired.isEmpty)
      #expect(openings.count == 0)
    }
  }

  @Test func namesTheSecretThatGivesWayAsWithheldAndStillReplacesWithASetting() throws {
    try withTestStore { testStore in
      let openings = Openings()
      let result = Fixture.inject(
        [], repository: declaration(secrets: ["TOKEN": "acme/KEY"], settings: ["MODE": "repository"]),
        alreadySet: ["TOKEN", "MODE"], givingWay: ["TOKEN", "MODE"], withholdsSecrets: true, on: testStore,
        openings: openings)
      #expect(Fixture.values(result) == ["MODE": "repository"])
      #expect(result.unsupplied == ["TOKEN"])
      #expect(openings.count == 0)
    }
  }
}
