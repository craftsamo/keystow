import Foundation
import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowCLI

/// `keystow run` (decision 0006), up to where it would replace itself with the command: no program is started here,
/// and `Replacements` records the one that would have been.
@Suite struct RunTests: TierSuite {
  private let token = "not-a-real-token"

  /// Runs `body` with a store whose tier is set up, the keys that stand for its Mac's, and an environment whose
  /// `PATH` finds one command: `tool`, an empty executable file in a throwaway directory, whose path comes last.
  private func sandbox(_ body: (TestStore, SoftwareMacKeys, [String: String], String) throws -> Void) throws {
    try withTestStore { store throws in
      try withTemporaryDirectory { directory throws in
        let tool = directory.appendingPathComponent("tool").path
        FileManager.default.createFile(atPath: tool, contents: Data(), attributes: [.posixPermissions: 0o755])
        let keys = SoftwareMacKeys()
        try setUpTier(of: store, keys: keys)
        try body(store, keys, ["PATH": directory.path], tool)
      }
    }
  }

  private func set(_ name: String, _ arguments: [String] = [], in store: TestStore) {
    #expect(run(["set", name] + arguments, store: store, input: piped(token)).code == 0)
  }

  private func variable(_ name: String, _ value: String) -> Injection.Variable {
    Injection.Variable(name: name, value: Array(value.utf8))
  }

  @Test func startsTheCommandWithEachVariableSetToTheValueOfItsItem() throws {
    try sandbox { store, keys, environment, tool in
      set("acme/TOKEN", in: store)
      set("acme/KEY", ["--exposure", "explicit"], in: store)
      protect("keys/PHRASE", in: store, keys: keys)
      let replacements = Replacements()
      let arguments = ["run", "TOKEN=acme/TOKEN", "PHRASE=keys/PHRASE", "KEY=acme/KEY", "--", "tool", "--flag", "a b"]
      let result = run(arguments, store: store, environment: environment, keys: keys, replacements: replacements)
      #expect(result.code == 0 && result.output.isEmpty && result.error.isEmpty)
      // The command's file, its arguments with its name first, and the variables in the order they were written.
      #expect(
        replacements.value == [
          Replacements.Replacement(
            command: tool, arguments: ["tool", "--flag", "a b"],
            variables: [variable("TOKEN", token), variable("PHRASE", phrase), variable("KEY", token)])
        ])
      // One dialog, which names the item and the command.
      #expect(keys.reasons == ["read the protected item keys/PHRASE for tool"])
    }
  }

  @Test func handsOnKeystowPassedWithoutTheNamesItSets() throws {
    try sandbox { store, keys, environment, _ in
      set("acme/TOKEN", in: store)
      set("acme/KEY", in: store)
      let replacements = Replacements()
      let passed = environment.merging([KeystowVariable.passed: "KEY:OTHER:TOKEN"]) { $1 }
      let result = run(
        ["run", "TOKEN=acme/TOKEN", "KEY=acme/KEY", "--", "tool"], store: store, environment: passed, keys: keys,
        replacements: replacements)
      #expect(result.code == 0)
      #expect(
        replacements.value.first?.variables == [
          variable("TOKEN", token), variable("KEY", token), variable(KeystowVariable.passed, "OTHER"),
        ])
    }
  }

  @Test func setsKeystowPassedToNothingWhenNoNameIsLeft() throws {
    try sandbox { store, keys, environment, _ in
      set("acme/TOKEN", in: store)
      let replacements = Replacements()
      let passed = environment.merging([KeystowVariable.passed: "TOKEN"]) { $1 }
      let result = run(
        ["run", "TOKEN=acme/TOKEN", "--", "tool"], store: store, environment: passed, keys: keys,
        replacements: replacements)
      #expect(result.code == 0)
      #expect(replacements.value.first?.variables == [variable("TOKEN", token), variable(KeystowVariable.passed, "")])
    }
  }

  @Test(arguments: [nil, "", "OTHER:ELSE", "1ST:KEYSTOW_X"])
  func addsNoKeystowPassedWhenTheEnvironmentHasNoneOrItNamesNoneOfTheVariables(held: String?) throws {
    try sandbox { store, keys, environment, _ in
      set("acme/TOKEN", in: store)
      let replacements = Replacements()
      let held = held.map { environment.merging([KeystowVariable.passed: $0]) { $1 } } ?? environment
      let result = run(
        ["run", "TOKEN=acme/TOKEN", "--", "tool"], store: store, environment: held, keys: keys,
        replacements: replacements)
      #expect(result.code == 0)
      #expect(replacements.value.first?.variables == [variable("TOKEN", token)])
    }
  }

  @Test func asksOnceHoweverManyProtectedItemsItNames() throws {
    try sandbox { store, keys, environment, _ in
      protect("keys/PHRASE", in: store, keys: keys)
      protect("keys/SEED", in: store, keys: keys)
      let replacements = Replacements()
      // One of the items is named for two variables, and is read once.
      let arguments = ["run", "A=keys/PHRASE", "B=keys/SEED", "C=keys/PHRASE", "--", "tool"]
      let result = run(arguments, store: store, environment: environment, keys: keys, replacements: replacements)
      #expect(result.code == 0)
      #expect(keys.reasons == ["read 2 protected items for tool"])
      #expect(
        replacements.value.first?.variables == [variable("A", phrase), variable("B", phrase), variable("C", phrase)])
    }
  }

  @Test func asksForNothingWhenNoItemIsProtected() throws {
    try sandbox { store, keys, environment, _ in
      set("acme/TOKEN", in: store)
      // Touch ID is not needed where nothing is opened.
      keys.unavailable = .notInReach
      let replacements = Replacements()
      let result = run(
        ["run", "TOKEN=acme/TOKEN", "--", "tool"], store: store, environment: environment, keys: keys,
        replacements: replacements)
      #expect(result.code == 0 && keys.reasons.isEmpty && replacements.value.count == 1)
    }
  }

  @Test func findsACommandThatIsWrittenAsAPathWhereItLies() throws {
    try sandbox { store, keys, _, tool in
      protect("keys/PHRASE", in: store, keys: keys)
      let directory = URL(fileURLWithPath: tool).deletingLastPathComponent().path
      for command in ["./tool", tool] {
        let replacements = Replacements()
        // No `PATH` finds the command: its path does.
        let result = run(
          ["run", "A=keys/PHRASE", "--", command], store: store, environment: ["PATH": "/nonexistent"],
          workingDirectory: directory, keys: keys, replacements: replacements)
        #expect(result.code == 0)
        #expect(replacements.value.first?.arguments == [command])
        #expect(replacements.value.first?.command.hasSuffix("/tool") == true)
      }
      // The dialog names the command by the last part of its path.
      #expect(keys.reasons == Array(repeating: "read the protected item keys/PHRASE for tool", count: 2))
    }
  }

  @Test(arguments: [
    ["run"], ["run", "--", "tool"], ["run", "A=acme/TOKEN"], ["run", "A=acme/TOKEN", "tool"],
    ["run", "acme/TOKEN", "--", "tool"], ["run", "1A=acme/TOKEN", "--", "tool"],
    ["run", "A-B=acme/TOKEN", "--", "tool"], ["run", "=acme/TOKEN", "--", "tool"],
    ["run", "KEYSTOW_NO_REVEAL=acme/TOKEN", "--", "tool"], ["run", "A=", "--", "tool"],
    ["run", "A=not a real token", "--", "tool"], ["run", "A=acme/TOKEN", "A=acme/KEY", "--", "tool"],
    ["run", "--unknown", "A=acme/TOKEN", "--", "tool"],
  ])
  func exitsWithTwoForACommandLineThatIsNotValidAndOpensNoStore(arguments: [String]) throws {
    try sandbox { store, keys, environment, _ in
      let openings = StoreOpenings()
      let replacements = Replacements()
      let result = run(
        arguments, store: store, environment: environment, openings: openings, keys: keys, replacements: replacements)
      #expect(result.code == 2 && result.output.isEmpty)
      // An argument may be a value passed by mistake, so no message repeats one.
      #expect(!result.error.contains("not a real token") && !result.error.contains("acme/"))
      #expect(openings.value == 0 && replacements.value.isEmpty && keys.reasons.isEmpty)
    }
  }

  @Test func refusesWith125WhileValuesAreNotRevealed() throws {
    try sandbox { store, keys, environment, _ in
      protect("keys/PHRASE", in: store, keys: keys)
      let openings = StoreOpenings()
      let replacements = Replacements()
      var withheld = environment
      withheld["KEYSTOW_NO_REVEAL"] = "1"
      let result = run(
        ["run", "A=keys/PHRASE", "--", "tool"], store: store, environment: withheld, openings: openings, keys: keys,
        replacements: replacements)
      #expect(result.code == 125 && result.output.isEmpty)
      #expect(result.error == "keystow: values are not revealed while KEYSTOW_NO_REVEAL is set\n")
      #expect(openings.value == 0 && replacements.value.isEmpty && keys.reasons.isEmpty)
      // The command line is still read first, and the usage is still shown.
      #expect(run(["run", "A", "--", "tool"], environment: withheld).code == 2)
      #expect(run(["run", "--help"], environment: withheld).code == 0)
    }
  }

  @Test func showsItsUsageAndLeavesTheCommandsOwnOptionsToTheCommand() throws {
    try sandbox { store, keys, environment, _ in
      set("acme/TOKEN", in: store)
      for flag in ["--help", "-h"] {
        let help = run(["run", flag])
        #expect(help.code == 0 && help.error.isEmpty)
        #expect(help.output.contains("keystow run <VAR=NAME> ... -- <command> [<argument> ...]"))
      }
      #expect(run(["help", "run"]).output.contains("keystow run <VAR=NAME>"))
      // After the `--`, an option is the command's.
      let replacements = Replacements()
      let arguments = ["run", "A=acme/TOKEN", "--", "tool", "--help", "--", "-h"]
      #expect(run(arguments, store: store, environment: environment, keys: keys, replacements: replacements).code == 0)
      #expect(replacements.value.first?.arguments == ["tool", "--help", "--", "-h"])
    }
  }

  @Test func refusesWith125AnItemThatIsNotThereOrCannotBeRead() throws {
    try sandbox { store, keys, environment, _ in
      set("acme/TOKEN", in: store)
      try store.addItemOfALaterFormat("later")
      let replacements = Replacements()
      let missing = run(
        ["run", "A=acme/TOKEN", "B=acme/MISSING", "--", "tool"], store: store, environment: environment, keys: keys,
        replacements: replacements)
      #expect(missing.code == 125 && missing.error == "keystow: acme/MISSING: no such item\n")
      let later = run(
        ["run", "A=later", "--", "tool"], store: store, environment: environment, keys: keys,
        replacements: replacements)
      #expect(later.code == 125 && later.error.hasPrefix("keystow: later: "))
      #expect(replacements.value.isEmpty && !missing.error.contains(token))
    }
  }

  @Test(arguments: [NotApproved.cancelled, .unanswered, .takenAway, .noMatch])
  func startsNothingWhenTheDialogIsNotApproved(_ why: NotApproved) throws {
    try sandbox { store, keys, environment, _ in
      set("acme/TOKEN", in: store)
      protect("keys/PHRASE", in: store, keys: keys)
      keys.answer = .notApproved(why)
      let replacements = Replacements()
      let result = run(
        ["run", "A=acme/TOKEN", "B=keys/PHRASE", "--", "tool"], store: store, environment: environment, keys: keys,
        replacements: replacements)
      #expect(result.code == 125 && result.output.isEmpty)
      #expect(result.error.hasPrefix("keystow: not approved: "))
      #expect(replacements.value.isEmpty)
    }
  }

  @Test func refusesWith125BeforeADialogWhatItCanTellWithoutOne() throws {
    try sandbox { store, keys, environment, _ in
      protect("keys/PHRASE", in: store, keys: keys)
      let replacements = Replacements()
      let arguments = ["run", "A=keys/PHRASE", "--", "tool"]

      keys.unavailable = .lockedOut
      let locked = run(arguments, store: store, environment: environment, keys: keys, replacements: replacements)
      #expect(locked.code == 125 && locked.error.hasPrefix("keystow: Touch ID cannot be asked for: "))
      keys.unavailable = nil

      let other = SoftwareMacKeys(mac: 2)
      let elsewhere = run(arguments, store: store, environment: environment, keys: other, replacements: replacements)
      #expect(elsewhere.code == 125 && elsewhere.error.contains("keystow recover"))

      #expect(replacements.value.isEmpty && keys.reasons.isEmpty && other.reasons.isEmpty)
    }
  }

  @Test func exitsWith127ForACommandThatIsNotThereBeforeItReadsAnything() throws {
    try sandbox { store, keys, environment, _ in
      protect("keys/PHRASE", in: store, keys: keys)
      for command in ["nope", "./nope", "/nonexistent/nope"] {
        let openings = StoreOpenings()
        let replacements = Replacements()
        let result = run(
          ["run", "A=keys/PHRASE", "--", command], store: store, environment: environment, openings: openings,
          keys: keys, replacements: replacements)
        #expect(result.code == 127 && result.output.isEmpty)
        #expect(result.error == "keystow: \(command): command not found\n")
        #expect(openings.value == 0 && replacements.value.isEmpty)
      }
      #expect(keys.reasons.isEmpty)
    }
  }

  @Test func exitsWith126ForACommandThatCannotBeRun() throws {
    try sandbox { store, keys, environment, tool in
      set("acme/TOKEN", in: store)
      let replacements = Replacements()
      replacements.cannotRun = true
      let result = run(
        ["run", "A=acme/TOKEN", "--", "tool"], store: store, environment: environment, keys: keys,
        replacements: replacements)
      #expect(result.code == 126 && result.output.isEmpty)
      #expect(result.error == "keystow: \(tool): cannot be run\n")
    }
  }
}
