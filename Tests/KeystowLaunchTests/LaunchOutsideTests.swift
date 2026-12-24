import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowLaunch

/// What a command that stands outside repositories does, and what a launch inside it does (decision 0004). Every
/// store and every sandbox here is a throwaway one.
@Suite struct LaunchOutsideTests {
  private let variant = KeystowVariable.variant
  private let launch = KeystowVariable.launch
  private let passed = KeystowVariable.passed
  private let noReveal = KeystowVariable.noReveal
  private let secondValue = "not-a-real-value-2"
  private let handValue = "not-a-real-value-hand"

  /// The entry of `gh`, a command outside repositories, that passes a secret and two settings and has a variant.
  private let outsideEntry = """
    [commands.gh]
    repository = false
    [commands.gh.secrets]
    TOKEN = "acme/token"
    [commands.gh.settings]
    ZED = "z"
    ALPHA = "a"
    [commands.gh.variants.production.settings]
    ZED = "production"

    """

  /// The entry of `tool`, a command that takes the repository's declaration, with a setting of its own.
  private let insideEntry = "[commands.tool.settings]\nOWN = \"own\"\n"

  /// The declaration of the repository: a secret, a setting, a folder and a variant.
  private let repositoryDeclaration = """
    folders = ["acme/web/"]
    [secrets]
    TOKEN = "acme/repo"
    [settings]
    MODE = "repository"
    [variants.production.settings]
    MODE = "production"

    """

  /// What a command outside repositories left in the environment of what it started: the three variables that the
  /// repository maps and the one that only `tool`'s own declaration maps, and the record of them.
  private var passedEnvironment: [String: String] {
    [
      "TOKEN": "not-a-real-value-passed", "MODE": "passed", "FROM_FOLDER": "not-a-real-value-passed",
      "OWN": "outer", passed: "FROM_FOLDER:MODE:OWN:TOKEN",
    ]
  }

  private func decide(
    _ name: String, _ sandbox: LaunchSandbox, _ store: TestStore, _ environment: [String: String] = [:]
  ) -> LaunchDecision {
    Launch.decide(sandbox.context(name, environment: environment, keeper: store.keeper))
  }

  /// Runs `body` with a sandbox that wraps `gh` and `tool`, whose store holds the items that the declarations map.
  private func outside(_ body: (LaunchSandbox, TestStore) throws -> Void) throws {
    try withGhSandbox { sandbox, store in
      try sandbox.install("tool")
      try store.addItem("acme/token")
      try store.addItem("acme/repo")
      try store.addItem("acme/web/FROM_FOLDER", secondValue)
      try body(sandbox, store)
    }
  }

  /// Configures `tool` and declares the repository's declaration, for a launch inside a command outside repositories.
  private func inside(_ sandbox: LaunchSandbox, _ store: TestStore, _ repository: String? = nil) throws {
    try sandbox.configure(insideEntry, store: store)
    try sandbox.declare(repository ?? repositoryDeclaration)
  }

  @Test func setsNoLaunchMarkAndRecordsTheNamesItPassed() throws {
    try outside { sandbox, store in
      try sandbox.configure(outsideEntry, store: store)
      try sandbox.declare("[settings]\nTHEIRS = \"theirs\"\n")
      let decision = decide("gh", sandbox, store)
      #expect(decision.allAdditions == ["ALPHA": "a", "TOKEN": fakeValue, "ZED": "z", passed: "ALPHA:TOKEN:ZED"])
      #expect(decision.allAdditionNames == ["ALPHA", passed, "TOKEN", "ZED"])
      #expect(decision.messages.isEmpty)
    }
  }

  @Test func extendsTheListThatTheEnvironmentHoldsAndDropsWhatIsNoName() throws {
    try outside { sandbox, store in
      try sandbox.configure(outsideEntry, store: store)
      let environment = [passed: "ZED:1ST:KEYSTOW_X:MODE:has space", "ZED": "mine"]
      let decision = decide("gh", sandbox, store, environment)
      #expect(decision.allAdditions == ["ALPHA": "a", "TOKEN": fakeValue, passed: "ALPHA:MODE:TOKEN:ZED"])
    }
  }

  @Test func setsNeitherMarkWhenItPassesNothing() throws {
    try outside { sandbox, store in
      try sandbox.configure(outsideEntry, store: store)
      let held = ["ALPHA": "", "TOKEN": "", "ZED": "", passed: "OLD"]
      let decision = decide("gh", sandbox, store, held)
      #expect(decision.command == sandbox.bin + "/gh")
      #expect(decision.allAdditionNames.isEmpty && decision.messages.isEmpty)
      try sandbox.configure("[commands.gh]\nrepository = false\n", store: store)
      #expect(decide("gh", sandbox, store).allAdditionNames.isEmpty)
    }
  }

  @Test func announcesAVariantAndStillSetsNoLaunchMark() throws {
    try outside { sandbox, store in
      try sandbox.configure(outsideEntry, store: store)
      let decision = decide("gh", sandbox, store, [variant: "production"])
      #expect(
        decision.allAdditions == ["ALPHA": "a", "TOKEN": fakeValue, "ZED": "production", passed: "ALPHA:TOKEN:ZED"])
      #expect(decision.messages == ["keystow: variant production"])
      let held = decide("gh", sandbox, store, [variant: "production", "ALPHA": "", "TOKEN": "", "ZED": ""])
      #expect(held.allAdditionNames.isEmpty)
      #expect(held.messages == ["keystow: variant production"])
    }
  }

  @Test func setsNeitherMarkInsideALaunchAndAddsOnlyWhatIsMissing() throws {
    try outside { sandbox, store in
      try sandbox.configure(outsideEntry, store: store)
      let decision = decide("gh", sandbox, store, [launch: "", "ALPHA": "mine", passed: "OLD"])
      #expect(decision.allAdditions == ["TOKEN": fakeValue, "ZED": "z"])
      #expect(decision.messages.isEmpty)
    }
  }

  @Test func replacesASecretASettingAndAFoldersItemOfTheRepositoryAndMarksTheLaunch() throws {
    try outside { sandbox, store in
      try inside(sandbox, store)
      let decision = decide("tool", sandbox, store, passedEnvironment)
      #expect(
        decision.allAdditions == [
          launch: "", "TOKEN": fakeValue, "MODE": "repository", "FROM_FOLDER": secondValue,
        ])
      #expect(decision.allAdditionNames == ["FROM_FOLDER", launch, "MODE", "TOKEN"])
      #expect(decision.messages.isEmpty)
    }
  }

  @Test func letsNothingGiveWayUnderANameThatOnlyLooksLikeKeystowPassed() throws {
    try outside { sandbox, store in
      try inside(sandbox, store)
      var environment = passedEnvironment
      let record = environment.removeValue(forKey: passed)
      environment[lookalike(of: passed)] = record
      let decision = decide("tool", sandbox, store, environment)
      #expect(decision.allAdditionNames.isEmpty && decision.messages.isEmpty)
    }
  }

  @Test func leavesWhatOnlyTheCommandsOwnDeclarationMaps() throws {
    try outside { sandbox, store in
      try inside(sandbox, store)
      let decision = decide("tool", sandbox, store, passedEnvironment)
      #expect(decision.allAdditions["OWN"] == nil)
      let other = decide("tool", sandbox, store, [passed: "OWN", "OWN": "outer"])
      #expect(other.allAdditions["OWN"] == nil)
    }
  }

  @Test func leavesAVariableSetByHandThatKeystowPassedNamesNot() throws {
    try outside { sandbox, store in
      try inside(sandbox, store, "[settings]\nHAND = \"repository\"\nMODE = \"repository\"\n")
      var environment = passedEnvironment
      environment["HAND"] = handValue
      let decision = decide("tool", sandbox, store, environment)
      #expect(decision.allAdditions == [launch: "", "MODE": "repository"])
    }
  }

  @Test func leavesAVariableThatADotenvFileNames() throws {
    try outside { sandbox, store in
      try inside(sandbox, store)
      try sandbox.write("export TOKEN=1\n", to: sandbox.repo + "/.env")
      try sandbox.write("MODE: 2\n", to: sandbox.repo + "/.env.local")
      let decision = decide("tool", sandbox, store, passedEnvironment)
      #expect(decision.allAdditions == [launch: "", "FROM_FOLDER": secondValue])
    }
  }

  @Test func refusesWhenARequiredVariableThatGivesWayCannotBeSupplied() throws {
    try outside { sandbox, store in
      try inside(sandbox, store, "required = [\"TOKEN\"]\n[secrets]\nTOKEN = \"acme/missing\"\n")
      let decision = decide("tool", sandbox, store, passedEnvironment)
      #expect(
        decision
          == .refuse(
            code: 125,
            messages: [
              "keystow: not supplied: TOKEN", "keystow: tool is not started: required and not supplied: TOKEN",
            ]))
    }
  }

  @Test func leavesTheValueOfAVariableThatCannotBeSupplied() throws {
    try outside { sandbox, store in
      try inside(sandbox, store, "[secrets]\nTOKEN = \"acme/missing\"\n[settings]\nMODE = \"repository\"\n")
      let decision = decide("tool", sandbox, store, passedEnvironment)
      #expect(decision.allAdditions == [launch: "", "MODE": "repository"])
      #expect(decision.messages == ["keystow: not supplied: TOKEN"])
    }
  }

  @Test func appliesAndAnnouncesTheVariantThatIsAskedFor() throws {
    try outside { sandbox, store in
      try inside(sandbox, store)
      let decision = decide("tool", sandbox, store, passedEnvironment.merging([variant: "production"]) { $1 })
      #expect(
        decision.allAdditions == [
          launch: "production", "TOKEN": fakeValue, "MODE": "production", "FROM_FOLDER": secondValue,
        ])
      #expect(decision.messages == ["keystow: variant production"])
    }
  }

  @Test func refusesAVariantThatNoDeclarationHas() throws {
    try outside { sandbox, store in
      try inside(sandbox, store)
      let decision = decide("tool", sandbox, store, passedEnvironment.merging([variant: "staging"]) { $1 })
      #expect(
        decision
          == .refuse(
            code: 125, messages: ["keystow: tool is not started: no declaration here has the variant staging"]))
    }
  }

  @Test func withholdsTheSecretsAndStillReplacesWithASettingUnderNoReveal() throws {
    try outside { sandbox, store in
      try inside(sandbox, store)
      let decision = decide("tool", sandbox, store, passedEnvironment.merging([noReveal: "1"]) { $1 })
      #expect(decision.allAdditions == [launch: "", "MODE": "repository"])
      #expect(
        decision.messages == [
          "keystow: folders not listed while KEYSTOW_NO_REVEAL is set: acme/web/",
          "keystow: withheld while KEYSTOW_NO_REVEAL is set: TOKEN",
        ])
      #expect(sandbox.keeperMakes == 0)
    }
  }

  @Test func runsWhenAFolderThatCannotBeListedWouldHaveGivenARequiredVariable() throws {
    try outside { sandbox, store in
      try inside(sandbox, store, "folders = [\"acme/web/\"]\nrequired = [\"FROM_FOLDER\"]\n")
      let decision = decide("tool", sandbox, store, passedEnvironment.merging([noReveal: "1"]) { $1 })
      #expect(decision.command == sandbox.bin + "/tool")
      #expect(decision.allAdditions["FROM_FOLDER"] == nil)
      #expect(decision.messages == ["keystow: folders not listed while KEYSTOW_NO_REVEAL is set: acme/web/"])
    }
  }

  @Test func replacesNothingInsideALaunch() throws {
    try outside { sandbox, store in
      try inside(sandbox, store)
      let decision = decide("tool", sandbox, store, passedEnvironment.merging([launch: ""]) { $1 })
      #expect(decision.command == sandbox.bin + "/tool")
      #expect(decision.allAdditionNames.isEmpty && decision.messages.isEmpty)
    }
  }

  @Test func marksTheLaunchAsAnyOutermostOneWhenNothingIsSetAndPassedNamesAnotherVariable() throws {
    try outside { sandbox, store in
      try inside(sandbox, store)
      let decision = decide("tool", sandbox, store, [passed: "OTHER"])
      #expect(
        decision.allAdditions == [
          launch: "", "OWN": "own", "TOKEN": fakeValue, "MODE": "repository", "FROM_FOLDER": secondValue,
        ])
    }
  }
}
