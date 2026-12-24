import Foundation
import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowLaunch

/// What a launch does with a variant, and inside another launch. Every store and every sandbox here is a throwaway
/// one.
@Suite struct LaunchVariantTests {
  private let variant = KeystowVariable.variant
  private let launch = KeystowVariable.launch
  private let secondValue = "not-a-real-value-2"

  /// The entry of `gh` that has a base and a variant `production`, each with a secret and a setting.
  private let variantEntry = """
    [commands.gh.secrets]
    TOKEN = "acme/base"
    [commands.gh.settings]
    WHERE = "base"
    [commands.gh.variants.production.secrets]
    TOKEN = "acme/production"
    [commands.gh.variants.production.settings]
    WHERE = "production"

    """

  private func decide(
    _ sandbox: LaunchSandbox, _ store: TestStore, _ environment: [String: String] = [:]
  ) -> LaunchDecision {
    Launch.decide(sandbox.context("gh", environment: environment, keeper: store.keeper))
  }

  /// A store with the items of ``variantEntry``, and a sandbox configured with `commands`, or with it.
  private func configured(_ sandbox: LaunchSandbox, _ store: TestStore, _ commands: String? = nil) throws {
    try store.addItem("acme/base")
    try store.addItem("acme/production", secondValue)
    try sandbox.configure(commands ?? variantEntry, store: store)
  }

  @Test func laysAVariantOverTheBaseAndAnnouncesItFirst() throws {
    try withGhSandbox { sandbox, store in
      try configured(sandbox, store)
      let decision = decide(sandbox, store, [variant: "production"])
      #expect(decision.allAdditions == [launch: "production", "TOKEN": secondValue, "WHERE": "production"])
      #expect(decision.allAdditionNames == [launch, "TOKEN", "WHERE"])
      #expect(decision.messages == ["keystow: variant production"])
    }
  }

  @Test func appliesTheBaseAndMarksTheLaunchWithNothingWhenNoVariantIsAsked() throws {
    try withGhSandbox { sandbox, store in
      try configured(sandbox, store)
      let decision = decide(sandbox, store)
      #expect(decision.allAdditions == [launch: "", "TOKEN": fakeValue, "WHERE": "base"])
      #expect(decision.messages.isEmpty)
      let empty = decide(sandbox, store, [variant: ""])
      #expect(empty.allAdditions == decision.allAdditions)
    }
  }

  @Test func addsNothingWhenThereIsNothingToAddAndNoVariant() throws {
    try withGhSandbox { sandbox, store in
      try sandbox.configure("[commands.gh]\n", store: store)
      let decision = decide(sandbox, store)
      #expect(decision.command == sandbox.bin + "/gh")
      #expect(decision.allAdditionNames.isEmpty && decision.messages.isEmpty)
    }
  }

  @Test func appliesTheBaseOfADeclarationWithoutTheVariantWhileAnotherAppliesIt() throws {
    try withGhSandbox { sandbox, store in
      try sandbox.configure("[commands.gh.settings]\nOWN = \"own\"\nWHERE = \"own\"\n", store: store)
      try sandbox.declare(
        "[settings]\nWHERE = \"base\"\n[variants.production.settings]\nWHERE = \"production\"\n")
      let decision = decide(sandbox, store, [variant: "production"])
      #expect(decision.allAdditions == [launch: "production", "OWN": "own", "WHERE": "production"])
      #expect(decision.messages == ["keystow: variant production"])
    }
  }

  @Test func addsAVariantsRequiredToTheBasesAndAnnouncesTheVariantWhenRefusing() throws {
    try withGhSandbox { sandbox, store in
      try sandbox.configure(
        "[commands.gh]\nrequired = [\"A\"]\n[commands.gh.settings]\nA = \"a\"\n"
          + "[commands.gh.variants.production]\nrequired = [\"B\"]\n", store: store)
      #expect(decide(sandbox, store).command == sandbox.bin + "/gh")
      let decision = decide(sandbox, store, [variant: "production"])
      #expect(
        decision
          == .refuse(
            code: 125,
            messages: [
              "keystow: variant production", "keystow: gh is not started: required and not supplied: B",
            ]))
      #expect(decide(sandbox, store, [variant: "production", "B": ""]).command == sandbox.bin + "/gh")
    }
  }

  @Test func refusesAVariantThatNoDeclarationHasWhenSomethingIsDeclared() throws {
    try withGhSandbox { sandbox, store in
      try configured(sandbox, store)
      #expect(
        decide(sandbox, store, [variant: "staging"])
          == .refuse(
            code: 125, messages: ["keystow: gh is not started: no declaration here has the variant staging"]))
    }
  }

  @Test func appliesNoVariantWhenNothingIsDeclaredAtAll() throws {
    try withGhSandbox { sandbox, store in
      try sandbox.configure("[commands.gh]\n", store: store)
      let decision = decide(sandbox, store, [variant: "staging"])
      #expect(decision.command == sandbox.bin + "/gh")
      #expect(decision.allAdditionNames.isEmpty && decision.messages.isEmpty)
    }
  }

  @Test func refusesAVariantThatIsNoNameWithoutRepeatingIt() throws {
    try withGhSandbox { sandbox, store in
      try configured(sandbox, store)
      let decision = decide(sandbox, store, [variant: "not a real token"])
      #expect(
        decision
          == .refuse(
            code: 125, messages: ["keystow: gh is not started: KEYSTOW_VARIANT does not hold a variant's name"]))
      #expect(!decision.messages.contains { $0.contains("not a real token") })
    }
  }

  @Test func runsWithItsOneLineForANameWithNoEntryWhateverVariantIsAsked() throws {
    try withGhSandbox { sandbox, store in
      try sandbox.configure("[commands.other]\n", store: store)
      for asked in ["production", "not a name"] {
        let decision = decide(sandbox, store, [variant: asked])
        #expect(decision.command == sandbox.bin + "/gh")
        #expect(decision.allAdditionNames.isEmpty)
        #expect(decision.messages == ["keystow: gh \(notInConfiguration)"])
      }
    }
  }

  @Test func keepsToTheVariantOfTheLaunchItRunsInsideAndAnnouncesNothing() throws {
    try withGhSandbox { sandbox, store in
      try configured(sandbox, store)
      for environment in [[launch: "production"], [launch: "production", variant: "production"]] {
        let decision = decide(sandbox, store, environment)
        #expect(decision.allAdditions == ["TOKEN": secondValue, "WHERE": "production"])
        #expect(decision.messages.isEmpty)
      }
    }
  }

  @Test func appliesTheBaseInsideALaunchThatHasNoVariant() throws {
    try withGhSandbox { sandbox, store in
      try configured(sandbox, store)
      let decision = decide(sandbox, store, [launch: ""])
      #expect(decision.allAdditions == ["TOKEN": fakeValue, "WHERE": "base"])
      #expect(decision.messages.isEmpty)
    }
  }

  @Test func addsOnlyWhatTheOuterLaunchDidNotPass() throws {
    try withGhSandbox { sandbox, store in
      let commands = variantEntry.replacingOccurrences(
        of: "TOKEN = \"acme/base\"\n", with: "TOKEN = \"acme/base\"\nGONE = \"acme/gone\"\n")
      try configured(sandbox, store, commands)
      let decision = decide(sandbox, store, [launch: "production", "WHERE": "outer", "GONE": ""])
      #expect(decision.allAdditions == ["TOKEN": secondValue])
      #expect(decision.messages.isEmpty)
      #expect(sandbox.keeperMakes == 0)
    }
  }

  @Test func stillRefusesWhenTheInnerLaunchRequiresWhatIsMissing() throws {
    try withGhSandbox { sandbox, store in
      try sandbox.configure("[commands.gh]\nrequired = [\"NEEDED\"]\n", store: store)
      #expect(
        decide(sandbox, store, [launch: ""])
          == .refuse(
            code: 125, messages: ["keystow: gh is not started: required and not supplied: NEEDED"]))
      #expect(decide(sandbox, store, [launch: "", "NEEDED": "x"]).command == sandbox.bin + "/gh")
    }
  }

  @Test func refusesAnotherVariantInsideALaunch() throws {
    try withGhSandbox { sandbox, store in
      try configured(sandbox, store)
      let refusal = LaunchDecision.refuse(
        code: 125,
        messages: [
          "keystow: gh is not started: it runs inside another launch, and KEYSTOW_VARIANT asks for another variant"
        ])
      #expect(decide(sandbox, store, [launch: "production", variant: "test"]) == refusal)
      #expect(decide(sandbox, store, [launch: "", variant: "production"]) == refusal)
    }
  }
}
