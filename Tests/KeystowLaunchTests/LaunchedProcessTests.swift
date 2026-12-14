import Foundation
import KeystowCore
import KeystowTestSupport
import Testing

/// Launches through the built `keystow`, started only through `LaunchSandbox.start`. Every store and every sandbox
/// here is a throwaway one.
@Suite struct LaunchedProcessTests {
  /// Runs `body` with a sandbox and a store that its configuration can name.
  private func launched(_ body: (LaunchSandbox, TestStore) throws -> Void) throws {
    try withTestStore { store throws in try withLaunchSandbox { sandbox throws in try body(sandbox, store) } }
  }

  /// Wraps `gh` over the script `script`, configured by `commands`, and starts it with `arguments` and `input`.
  private func start(
    _ sandbox: LaunchSandbox, _ store: TestStore?, _ commands: String = "[commands.gh]\n", script: String,
    arguments: [String] = [], input: String = ""
  ) throws -> ProcessOutcome {
    try sandbox.configure(commands, store: store)
    try sandbox.installBuilt("gh", script: script)
    return try sandbox.start(sandbox.shims + "/gh", arguments, input: input)
  }

  @Test func theBuiltExecutableIsWhereTheTestsLookForIt() {
    #expect(
      FileManager.default.isExecutableFile(atPath: BuiltKeystow.path), "\(BuiltKeystow.path) is not an executable")
  }

  @Test func passesTheVariablesToTheCommand() throws {
    try launched { sandbox, store in
      try store.addItem("acme/token")
      let commands = "[commands.gh.secrets]\nA = \"acme/token\"\n[commands.gh.settings]\nS = \"setting\"\n"
      let outcome = try start(sandbox, store, commands, script: "printf '%s|%s' \"$A\" \"$S\"")
      #expect(outcome.output == fakeValue + "|setting")
      #expect(outcome.status == 0)
      #expect(outcome.error.isEmpty)
    }
  }

  @Test func passesTheArgumentsOnUnchanged() throws {
    try launched { sandbox, store in
      let outcome = try start(
        sandbox, store, script: "for a in \"$@\"; do printf '[%s]' \"$a\"; done", arguments: ["a b", "", "--flag", "é"])
      #expect(outcome.output == "[a b][][--flag][é]")
      #expect(outcome.status == 0)
    }
  }

  @Test func givesBackTheCommandsExitStatus() throws {
    try launched { sandbox, store in
      let outcome = try start(sandbox, store, script: "exit 7")
      #expect(outcome.status == 7)
    }
  }

  @Test func passesStandardInputOn() throws {
    try launched { sandbox, store in
      let outcome = try start(sandbox, store, script: "IFS= read -r line; printf '%s' \"$line\"", input: "hello\n")
      #expect(outcome.output == "hello")
    }
  }

  @Test func leavesTheEnvironmentItWasGivenAlone() throws {
    try launched { sandbox, store in
      let outcome = try start(sandbox, store, script: "printf '%s' \"$HOME\"")
      #expect(outcome.output == sandbox.home)
    }
  }

  @Test func appliesAnAllowedDeclarationOfTheRepository() throws {
    try launched { sandbox, store in
      try sandbox.declare("[settings]\nFROM_REPO = \"yes\"\n")
      let outcome = try start(sandbox, store, script: "printf '%s' \"$FROM_REPO\"")
      #expect(outcome.output == "yes")
      #expect(outcome.error.isEmpty)
    }
  }

  @Test func leavesOutADeclarationThatIsNotAllowedAndStillRunsTheCommand() throws {
    try launched { sandbox, store in
      try sandbox.declare("[settings]\nFROM_REPO = \"yes\"\n", allowed: false)
      let outcome = try start(sandbox, store, script: "printf '%s' \"$FROM_REPO\"")
      let file = try #require(Paths.resolved(sandbox.repo)) + "/keystow.toml"
      #expect(outcome.output.isEmpty)
      #expect(outcome.status == 0)
      #expect(outcome.error == "keystow: \(file) is not allowed, so it is left out; run keystow allow to allow it\n")
    }
  }

  @Test func appliesInALinkedWorktreeADeclarationThatIsAllowedInTheMainWorktree() throws {
    try launched { sandbox, store in
      let text = "[settings]\nFROM_REPO = \"yes\"\n"
      let worktree = try sandbox.makeLinkedWorktree()
      try sandbox.declare(text)
      try sandbox.declare(text, in: worktree.root, allowed: false)
      try sandbox.configure("[commands.gh]\n", store: store)
      try sandbox.installBuilt("gh", script: "printf '%s' \"$FROM_REPO\"")
      let outcome = try sandbox.start(sandbox.shims + "/gh", workingDirectory: worktree.root)
      #expect(outcome.output == "yes")
      #expect(outcome.status == 0)
      #expect(outcome.error.isEmpty)
    }
  }

  @Test func refusesWithNotFoundWhenNoRealCommandIsBehindTheLink() throws {
    try launched { sandbox, store in
      try sandbox.configure("[commands.gh]\n", store: store)
      try sandbox.linkBuilt("gh")
      let outcome = try sandbox.start(sandbox.shims + "/gh")
      #expect(outcome.status == 127)
      #expect(outcome.error == "keystow: gh: command not found\n")
      #expect(outcome.output.isEmpty)
    }
  }

  @Test func refusesWithCannotRunWhenTheRealCommandIsNoProgram() throws {
    try launched { sandbox, store in
      try sandbox.configure("[commands.broken]\n", store: store)
      try sandbox.installBuilt("broken", contents: Data([0, 1, 2, 3]))
      let outcome = try sandbox.start(sandbox.shims + "/broken")
      #expect(outcome.status == 126)
      #expect(outcome.error == "keystow: \(sandbox.bin)/broken: cannot be run\n")
      #expect(outcome.output.isEmpty)
    }
  }

  @Test func runsACommandWithNoEntryWithNothingAdded() throws {
    try launched { sandbox, store in
      let outcome = try start(sandbox, store, "[commands.other]\n", script: "printf ran")
      #expect(outcome.output == "ran")
      #expect(outcome.status == 0)
      #expect(outcome.error == "keystow: gh \(notInConfiguration)\n")
    }
  }

  @Test func refusesWhenARequiredVariableCannotBeSupplied() throws {
    try launched { sandbox, store in
      let commands = "[commands.gh]\nrequired = [\"NEEDED\"]\n[commands.gh.secrets]\nNEEDED = \"acme/missing\"\n"
      let outcome = try start(sandbox, store, commands, script: "printf ran")
      #expect(outcome.status == 125)
      #expect(outcome.output.isEmpty)
      #expect(
        outcome.error
          == "keystow: not supplied: NEEDED\nkeystow: gh is not started: required and not supplied: NEEDED\n")
    }
  }

  @Test func refusesWhenTheConfigurationCannotBeRead() throws {
    try launched { sandbox, store in
      let outcome = try start(sandbox, nil, "bogus = \"x\"\n", script: "printf ran")
      #expect(outcome.status == 125)
      #expect(outcome.output.isEmpty)
      #expect(
        outcome.error == "keystow: \(sandbox.home)/.config/keystow/config.toml: line 1: a key that is not known here\n")
    }
  }

  @Test func letsALaunchInsideALaunchAddOnlyWhatIsMissing() throws {
    try launched { sandbox, store in
      try sandbox.configure(
        "[commands.outer.settings]\nA = \"from-outer\"\n"
          + "[commands.inner.settings]\nA = \"from-inner\"\nB = \"b\"\n", store: store)
      try sandbox.installBuilt("outer", script: "inner")
      try sandbox.installBuilt("inner", script: "printf '%s|%s|%s' \"$A\" \"$B\" \"${KEYSTOW_LAUNCH-unset}\"")
      let outcome = try sandbox.start(sandbox.shims + "/outer")
      #expect(outcome.output == "from-outer|b|")
      #expect(outcome.status == 0)
      #expect(outcome.error.isEmpty)
    }
  }

  @Test func replacesInPlaceWhatACommandOutsideRepositoriesPassedForALaunchInsideIt() throws {
    try launched { sandbox, store in
      try sandbox.configure(
        "[commands.outer]\nrepository = false\n[commands.outer.settings]\nWHERE = \"outer\"\nOWN = \"own\"\n"
          + "[commands.inner]\n", store: store)
      try sandbox.declare("[settings]\nWHERE = \"repository\"\n")
      try sandbox.installBuilt("outer", script: "inner")
      // The inner real command is `env`, which prints the entries of the environment it was started with, one for
      // each entry: a shell would join entries of one name before it printed them.
      try FileManager.default.createSymbolicLink(atPath: sandbox.bin + "/inner", withDestinationPath: "/usr/bin/env")
      try sandbox.linkBuilt("inner")
      let outcome = try sandbox.start(sandbox.shims + "/outer")
      let entries = outcome.output.split(separator: "\n").map(String.init)
      #expect(entries.filter { $0.hasPrefix("WHERE=") } == ["WHERE=repository"])
      #expect(entries.filter { $0.hasPrefix("OWN=") } == ["OWN=own"])
      #expect(entries.filter { $0.hasPrefix("KEYSTOW_LAUNCH=") } == ["KEYSTOW_LAUNCH="])
      #expect(entries.filter { $0.hasPrefix("KEYSTOW_PASSED=") } == ["KEYSTOW_PASSED=OWN:WHERE"])
      // Every entry that the outer command was started with reaches the inner one as it was, once.
      for (name, value) in sandbox.processEnvironment {
        #expect(entries.filter { $0.hasPrefix(name + "=") } == ["\(name)=\(value)"])
      }
      #expect(outcome.status == 0)
      #expect(outcome.error.isEmpty)
    }
  }

  @Test func appliesTheVariantThatTheEnvironmentAsksFor() throws {
    try launched { sandbox, store in
      let commands =
        "[commands.gh.settings]\nWHERE = \"base\"\n[commands.gh.variants.production.settings]\nWHERE = \"production\"\n"
      try sandbox.configure(commands, store: store)
      try sandbox.installBuilt("gh", script: "printf '%s|%s' \"$WHERE\" \"${KEYSTOW_LAUNCH-unset}\"")
      try sandbox.writeExecutable("#!/bin/sh\nKEYSTOW_VARIANT=production exec gh\n", to: sandbox.bin + "/asks")
      let outcome = try sandbox.start(sandbox.bin + "/asks")
      #expect(outcome.output == "production|production")
      #expect(outcome.error == "keystow: variant production\n")
      #expect(outcome.status == 0)
    }
  }

  @Test func isStillTheCommandLineInterfaceUnderItsOwnName() throws {
    try launched { sandbox, _ in
      try sandbox.linkBuilt("keystow")
      let outcome = try sandbox.start(sandbox.shims + "/keystow", ["--version"])
      #expect(outcome.output == Keystow.version + "\n")
      #expect(outcome.status == 0)
    }
  }
}
