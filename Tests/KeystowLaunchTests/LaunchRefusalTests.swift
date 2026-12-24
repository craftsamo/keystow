import Foundation
import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowLaunch

/// What stops a launch, and what it says. Every store and every sandbox here is a throwaway one.
@Suite struct LaunchRefusalTests {
  private func launch(_ body: (LaunchSandbox, TestStore) throws -> Void) throws {
    try withGhSandbox(body)
  }

  private func decide(
    _ sandbox: LaunchSandbox, _ store: TestStore, environment: [String: String] = [:], in directory: String? = nil,
    keeper: (any StorePasswordKeeper)? = nil
  ) -> LaunchDecision {
    Launch.decide(
      sandbox.context(
        "gh", environment: environment, workingDirectory: directory, keeper: keeper ?? store.keeper))
  }

  /// The entry of `gh` that names a folder, a secret and a setting, and requires `required`.
  private func entry(required: String = "[]") -> String {
    "[commands.gh]\nfolders = [\"acme/web/\"]\nrequired = \(required)\n"
      + "[commands.gh.secrets]\nTOKEN = \"acme/token\"\n[commands.gh.settings]\nMODE = \"dev\"\n"
  }

  /// Checks that no message holds a fake value.
  private func expectNoValue(_ decision: LaunchDecision) {
    #expect(!decision.messages.contains { $0.contains(fakeValue) })
  }

  /// Checks that the launch of `gh`, which has no entry, runs it with nothing added and says nothing.
  private func expectSilentRun(
    _ sandbox: LaunchSandbox, _ store: TestStore, environment: [String: String]
  ) {
    let decision = decide(sandbox, store, environment: environment)
    #expect(decision.command == sandbox.bin + "/gh")
    #expect(decision.allAdditionNames.isEmpty && decision.messages.isEmpty)
  }

  /// The environment of a launch that a link in `directory` started: its directory comes first in the path.
  private func startedThrough(_ directory: String, _ sandbox: LaunchSandbox) -> [String: String] {
    ["PATH": "\(directory):\(sandbox.bin)"]
  }

  @Test func refusesWithNotFoundWhenNoRealCommandIsInPath() throws {
    try launch { sandbox, store in
      try sandbox.configure("[commands.gh]\n", store: store)
      let decision = decide(sandbox, store, environment: ["PATH": sandbox.shims])
      #expect(decision == .refuse(code: 127, messages: ["keystow: gh: command not found"]))
    }
  }

  @Test func searchesTheDefaultPathWhenTheEnvironmentHasNone() throws {
    try launch { sandbox, store in
      var context = sandbox.context("keystow-no-such-command", keeper: store.keeper)
      context.environment = Environment(["HOME": sandbox.home])
      #expect(
        Launch.decide(context)
          == .refuse(code: 127, messages: ["keystow: keystow-no-such-command: command not found"]))
    }
  }

  @Test func refusesWhenItCannotFindItsOwnExecutable() throws {
    try launch { sandbox, store in
      try sandbox.configure("[commands.gh]\n", store: store)
      let decision = Launch.decide(sandbox.context("gh", knowsItself: false, keeper: store.keeper))
      #expect(
        decision
          == .refuse(code: 125, messages: ["keystow: gh is not started: keystow cannot find its own executable"]))
    }
  }

  @Test func refusesWhenTheConfigurationCannotBeRead() throws {
    try launch { sandbox, store in
      try sandbox.configure("[commands.gh]\nbogus = \"x\"\n", store: nil)
      let file = sandbox.home + "/.config/keystow/config.toml"
      #expect(
        decide(sandbox, store)
          == .refuse(code: 125, messages: ["keystow: \(file): line 2: a key that is not known here"]))
    }
  }

  @Test func runsWithNothingAddedForANameThatHasNoEntry() throws {
    try launch { sandbox, store in
      try sandbox.configure("[commands.other]\n", store: store)
      try sandbox.declare("[settings]\nTHEIRS = \"theirs\"\n")
      let decision = decide(sandbox, store)
      #expect(decision.command == sandbox.bin + "/gh")
      #expect(decision.allAdditionNames.isEmpty)
      #expect(decision.messages == ["keystow: gh \(notInConfiguration)"])
    }
  }

  @Test(arguments: [false, true])
  func namesTheLinkThatIsLeftWhenNoConfigurationIsFound(inAnotherDirectory: Bool) throws {
    try launch { sandbox, store in
      // The sandbox has no configuration file until a test writes one. With `XDG_CONFIG_HOME` alone pointed
      // elsewhere, the directory of links is still the sandbox's own.
      let other = sandbox.directory + "/other"
      try FileManager.default.createDirectory(atPath: other, withIntermediateDirectories: true)
      let environment = inAnotherDirectory ? ["XDG_CONFIG_HOME": other] : [:]
      let decision = decide(sandbox, store, environment: environment)
      #expect(decision.command == sandbox.bin + "/gh")
      #expect(decision.allAdditionNames.isEmpty)
      #expect(decision.messages == ["keystow: gh \(notInConfiguration)"])
    }
  }

  @Test func saysNothingForANameWithNoEntryWhoseLinkLiesInAnotherDirectory() throws {
    try launch { sandbox, store in
      try sandbox.configure("[commands.other]\n", store: store)
      try FileManager.default.removeItem(atPath: sandbox.shims + "/gh")
      let elsewhere = sandbox.directory + "/elsewhere"
      try sandbox.link("gh", in: elsewhere)
      expectSilentRun(sandbox, store, environment: startedThrough(elsewhere, sandbox))
    }
  }

  @Test func saysNothingForANameWithNoEntryWhenItsOwnDirectoryOfLinksIsGone() throws {
    try launch { sandbox, store in
      try sandbox.configure("[commands.other]\n", store: store)
      try FileManager.default.removeItem(atPath: sandbox.shims)
      let elsewhere = sandbox.directory + "/elsewhere"
      try sandbox.link("gh", in: elsewhere)
      expectSilentRun(sandbox, store, environment: startedThrough(elsewhere, sandbox))
    }
  }

  @Test func saysNothingForANameWithNoEntryWhenWhatHasItsNameThereIsNoLink() throws {
    try launch { sandbox, store in
      try sandbox.configure("[commands.other]\n", store: store)
      try FileManager.default.removeItem(atPath: sandbox.shims + "/gh")
      try sandbox.write("", to: sandbox.shims + "/gh")
      let elsewhere = sandbox.directory + "/elsewhere"
      try sandbox.link("gh", in: elsewhere)
      expectSilentRun(sandbox, store, environment: startedThrough(elsewhere, sandbox))
    }
  }

  @Test(arguments: ["HOME", "XDG_DATA_HOME"])
  func saysNothingForANameWithNoEntryUnderAnotherHomeOrDataDirectory(variable: String) throws {
    try launch { sandbox, store in
      try sandbox.configure("[commands.other]\n", store: store)
      let other = sandbox.directory + "/other"
      try FileManager.default.createDirectory(atPath: other, withIntermediateDirectories: true)
      expectSilentRun(sandbox, store, environment: [variable: other])
    }
  }

  @Test(arguments: [false, true])
  func leavesOutADeclarationThatIsNotAllowedOrChangedSinceItWas(_ changed: Bool) throws {
    try launch { sandbox, store in
      try sandbox.configure("[commands.gh.settings]\nOWN = \"own\"\n", store: store)
      let file = try sandbox.declare("[settings]\nTHEIRS = \"theirs\"\n", allowed: changed)
      if changed { try sandbox.write("[settings]\nTHEIRS = \"changed\"\n", to: file) }
      let decision = decide(sandbox, store)
      #expect(decision.additions == ["OWN": "own"])
      #expect(
        decision.messages == ["keystow: \(file) is not allowed, so it is left out; run keystow allow to allow it"])
    }
  }

  @Test func allowsADeclarationAgainOnceItIsAllowedAsItIs() throws {
    try launch { sandbox, store in
      try sandbox.configure("[commands.gh.settings]\nOWN = \"own\"\n", store: store)
      let file = try sandbox.declare("[settings]\nTHEIRS = \"theirs\"\n", allowed: false)
      #expect(decide(sandbox, store).additions == ["OWN": "own"])
      try sandbox.allow(file)
      let decision = decide(sandbox, store)
      #expect(decision.additions == ["OWN": "own", "THEIRS": "theirs"])
      #expect(decision.messages.isEmpty)
    }
  }

  @Test func leavesOutADeclarationThatCannotBeRead() throws {
    try launch { sandbox, store in
      try sandbox.configure("[commands.gh.settings]\nOWN = \"own\"\n", store: store)
      try FileManager.default.createDirectory(
        atPath: sandbox.repo + "/keystow.toml", withIntermediateDirectories: false)
      let decision = decide(sandbox, store)
      #expect(decision.additions == ["OWN": "own"])
      #expect(decision.messages == ["keystow: \(sandbox.repo)/keystow.toml cannot be read, so it is left out"])
    }
  }

  @Test func refusesWhenAnAllowedDeclarationBreaksARule() throws {
    try launch { sandbox, store in
      try sandbox.configure("[commands.gh]\n", store: store)
      let file = try sandbox.declare("[settings]\nA = true\n")
      #expect(
        decide(sandbox, store)
          == .refuse(code: 125, messages: ["keystow: \(file): line 2: a setting is a value written as a string"]))
    }
  }

  @Test func namesTheItemsThatCannotBeSuppliedAndRunsTheCommand() throws {
    try launch { sandbox, store in
      try store.addItem("acme/explicit", exposure: .explicit)
      try store.addItem("acme/protected", exposure: .protected)
      try sandbox.configure(
        "[commands.gh.secrets]\nMISSING = \"acme/missing\"\nEXPLICIT = \"acme/explicit\"\n"
          + "PROTECTED = \"acme/protected\"\n[commands.gh.settings]\nMODE = \"dev\"\n", store: store)
      let decision = decide(sandbox, store)
      #expect(decision.command == sandbox.bin + "/gh")
      #expect(decision.additions == ["MODE": "dev"])
      #expect(decision.messages == ["keystow: not supplied: EXPLICIT, MISSING, PROTECTED"])
      expectNoValue(decision)
    }
  }

  @Test func refusesWhenARequiredVariableIsNotSupplied() throws {
    try launch { sandbox, store in
      try store.addItem("acme/explicit", exposure: .explicit)
      try sandbox.configure(
        "[commands.gh]\nrequired = [\"EXPLICIT\", \"NOWHERE\"]\n[commands.gh.secrets]\nEXPLICIT = \"acme/explicit\"\n",
        store: store)
      let decision = decide(sandbox, store)
      #expect(
        decision
          == .refuse(
            code: 125,
            messages: [
              "keystow: not supplied: EXPLICIT",
              "keystow: gh is not started: required and not supplied: EXPLICIT, NOWHERE",
            ]))
      expectNoValue(decision)
    }
  }

  @Test func passesWhatItCanWhenTheStoreCannotBeRead() throws {
    try launch { sandbox, store in
      try store.addItem("acme/web/IN_FOLDER")
      try store.addItem("acme/token")
      try sandbox.configure(entry(), store: store)
      store.lock()
      try withThrowawayKeychain { empty in
        let keeper = try SecurityToolPasswordKeeper(keychainPath: empty.path)
        let decision = decide(sandbox, store, keeper: keeper)
        #expect(decision.command == sandbox.bin + "/gh")
        #expect(decision.additions == ["MODE": "dev"])
        #expect(
          decision.messages == [
            "keystow: folders that could not be listed: acme/web/", "keystow: not supplied: TOKEN",
          ])
        expectNoValue(decision)
      }
    }
  }

  @Test func refusesARequiredVariableWhenTheStoreCannotBeRead() throws {
    try launch { sandbox, store in
      try store.addItem("acme/token")
      try sandbox.configure(entry(required: "[\"TOKEN\"]"), store: store)
      store.lock()
      try withThrowawayKeychain { empty in
        let keeper = try SecurityToolPasswordKeeper(keychainPath: empty.path)
        #expect(decide(sandbox, store, keeper: keeper).code == 125)
      }
    }
  }

  @Test func passesOnlySettingsWhileNoRevealIsSet() throws {
    try launch { sandbox, store in
      try store.addItem("acme/web/IN_FOLDER")
      try store.addItem("acme/token")
      try sandbox.configure(entry(), store: store)
      let decision = decide(sandbox, store, environment: [KeystowVariable.noReveal: "1"])
      #expect(decision.command == sandbox.bin + "/gh")
      #expect(decision.additions == ["MODE": "dev"])
      #expect(
        decision.messages == [
          "keystow: folders not listed while KEYSTOW_NO_REVEAL is set: acme/web/",
          "keystow: withheld while KEYSTOW_NO_REVEAL is set: TOKEN",
        ])
      #expect(sandbox.keeperMakes == 0)
      expectNoValue(decision)
    }
  }

  @Test func refusesARequiredVariableThatIsWithheld() throws {
    try launch { sandbox, store in
      try store.addItem("acme/token")
      try sandbox.configure(entry(required: "[\"TOKEN\"]"), store: store)
      let decision = decide(sandbox, store, environment: [KeystowVariable.noReveal: "1"])
      #expect(decision.code == 125)
      #expect(decision.messages.last == "keystow: gh is not started: required and not supplied: TOKEN")
      #expect(sandbox.keeperMakes == 0)
    }
  }

  @Test func readsSecretsAgainWhenNoRevealIsEmpty() throws {
    try launch { sandbox, store in
      try store.addItem("acme/token")
      try sandbox.configure("[commands.gh.secrets]\nTOKEN = \"acme/token\"\n", store: store)
      #expect(decide(sandbox, store, environment: [KeystowVariable.noReveal: ""]).additions == ["TOKEN": fakeValue])
    }
  }

  @Test func readsSecretsUnderANameThatOnlyLooksLikeKeystowNoReveal() throws {
    try launch { sandbox, store in
      try store.addItem("acme/token")
      try sandbox.configure("[commands.gh.secrets]\nTOKEN = \"acme/token\"\n", store: store)
      let decision = decide(sandbox, store, environment: [lookalike(of: KeystowVariable.noReveal): "1"])
      #expect(decision.additions == ["TOKEN": fakeValue])
      #expect(decision.messages.isEmpty)
    }
  }

  @Test func namesTheItemsLeftOutBecauseTheirLastPartCannotBeAVariable() throws {
    try launch { sandbox, store in
      for name in ["acme/web/not.a.variable", "acme/web/KEYSTOW_X", "acme/web/FINE"] { try store.addItem(name) }
      try sandbox.configure("[commands.gh]\nfolders = [\"acme/web/\"]\n", store: store)
      let decision = decide(sandbox, store)
      #expect(decision.additions == ["FINE": fakeValue])
      #expect(
        decision.messages == [
          "keystow: left out, since the last part of each name cannot be a variable: "
            + "acme/web/KEYSTOW_X, acme/web/not.a.variable"
        ])
      expectNoValue(decision)
    }
  }

  @Test func showsTheNameOfALinkAndTheDirectoryOfARepositoryEscaped() throws {
    try launch { sandbox, store in
      let name = "g\u{1B}h"
      try sandbox.install(name)
      let unconfigured = Launch.decide(sandbox.context(name, keeper: store.keeper))
      #expect(unconfigured.messages == ["keystow: g\\u{1B}h \(notInConfiguration)"])

      try sandbox.configure("[commands.gh]\n", store: store)
      let repository = sandbox.directory + "/r\u{1B}epo"
      try FileManager.default.createDirectory(atPath: repository + "/.git", withIntermediateDirectories: true)
      try sandbox.declare("[settings]\nA = \"a\"\n", in: repository, allowed: false)
      let decision = decide(sandbox, store, in: repository)
      let escaped = sandbox.directory + "/r\\u{1B}epo/keystow.toml"
      #expect(
        decision.messages == ["keystow: \(escaped) is not allowed, so it is left out; run keystow allow to allow it"])
      #expect(!decision.messages.contains { $0.unicodeScalars.contains("\u{1B}") })
    }
  }
}
