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

  /// Starts the file at `path` with `arguments`, and with the variable `name` set to `value` in its environment,
  /// through a script that sets it with `env`: a shell cannot assign a name that is not ASCII, and a started process
  /// gets no variable but the sandbox's own. `name` is none of the sandbox's own variables, and no word holds a `'`,
  /// which the script could not quote.
  private func start(
    _ sandbox: LaunchSandbox, _ path: String, _ arguments: [String] = [], setting name: String, to value: String
  ) throws -> ProcessOutcome {
    let words = ["/usr/bin/env", "\(name)=\(value)", path] + arguments
    precondition(words.allSatisfy { !$0.utf8.contains(UInt8(ascii: "'")) }, "a word holds a quote")
    precondition(!name.utf8.contains(UInt8(ascii: "=")), "a name holds no =")
    precondition(!sandbox.processEnvironment.keys.contains(name), "\(name) is one of the sandbox's own variables")
    let script = "#!/bin/sh\nexec " + words.map { "'\($0)'" }.joined(separator: " ") + "\n"
    try sandbox.writeExecutable(script, to: sandbox.bin + "/asks")
    return try sandbox.start(sandbox.bin + "/asks")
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

  // `bin` would lead to the `echo` of the system from the root directory.
  @Test func findsNothingThroughARelativeEntryOfThePathInADirectoryThatWasRemoved() throws {
    try launched { sandbox, store in
      try sandbox.configure("[commands.echo]\n", store: store)
      try sandbox.linkBuilt("echo")
      let script = sandbox.directory + "/from-a-removed-directory"
      let gone = sandbox.directory + "/gone"
      let text =
        "#!/bin/sh\n/bin/mkdir '\(gone)' && cd '\(gone)' && /bin/rmdir '\(gone)' || exit 1\n"
        + "PATH=bin exec '\(sandbox.shims)/echo' found\n"
      try sandbox.writeExecutable(text, to: script)
      let outcome = try sandbox.start(script)
      #expect(outcome.status == 127)
      #expect(outcome.error == "keystow: echo: command not found\n")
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

  @Test func runsACommandUnderAnotherHomeWithNothingSaid() throws {
    try launched { sandbox, store in
      try sandbox.configure("[commands.gh.settings]\nS = \"setting\"\n", store: store)
      try sandbox.installBuilt(
        "gh", script: "printf '%s|' \"${S-unset}\"; for a in \"$@\"; do printf '[%s]' \"$a\"; done; exit 7")
      let other = sandbox.directory + "/other-home"
      try FileManager.default.createDirectory(atPath: other, withIntermediateDirectories: true)
      // The script starts `gh` under the home that is its first argument, with `PATH` as it is. Both homes here lie
      // inside the sandbox, so the process still finds no configuration, store or keychain of the user.
      let script =
        "#!/bin/sh\nhome=$1\nshift\nHOME=\"$home\" CFFIXED_USER_HOME=\"$home\" XDG_CONFIG_HOME=\"$home/.config\" "
        + "XDG_DATA_HOME=\"$home/.local/share\" exec gh \"$@\"\n"
      try sandbox.writeExecutable(script, to: sandbox.bin + "/asks")
      let wrapped = try sandbox.start(sandbox.bin + "/asks", [sandbox.home, "a b", ""])
      #expect(wrapped.output == "setting|[a b][]")
      #expect(wrapped.status == 7)
      #expect(wrapped.error.isEmpty)
      let outcome = try sandbox.start(sandbox.bin + "/asks", [other, "a b", ""])
      #expect(outcome.output == "unset|[a b][]")
      #expect(outcome.status == 7)
      #expect(outcome.error.isEmpty)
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

  @Test func takesNoVariantFromAnEntryWhoseNameOnlyLooksLikeKeystowVariant() throws {
    try launched { sandbox, store in
      let commands =
        "[commands.gh.settings]\nWHERE = \"base\"\n[commands.gh.variants.production.settings]\nWHERE = \"production\"\n"
      try sandbox.configure(commands, store: store)
      let script =
        "printf '%s|%s|' \"$WHERE\" \"${KEYSTOW_LAUNCH-unset}\"; /usr/bin/env | /usr/bin/grep -c 'EYSTOW_VARIANT=production'"
      try sandbox.installBuilt("gh", script: script)
      let outcome = try start(
        sandbox, sandbox.shims + "/gh", setting: lookalike(of: KeystowVariable.variant), to: "production")
      #expect(outcome.output == "base||1\n")
      #expect(outcome.error.isEmpty)
      #expect(outcome.status == 0)
    }
  }

  @Test func theCommandLineInterfaceReadsNoNameThatOnlyLooksLikeKeystowNoReveal() throws {
    try launched { sandbox, store in
      try sandbox.configure("", store: store)
      try sandbox.declare("[settings]\nA = \"x\"\n", allowed: false)
      try sandbox.linkBuilt("keystow")
      let control = try start(
        sandbox, sandbox.shims + "/keystow", ["allow"], setting: KeystowVariable.noReveal, to: "1")
      #expect(control.status == 8)
      #expect(control.error == "keystow: a declaration is not allowed while KEYSTOW_NO_REVEAL is set\n")
      let outcome = try start(
        sandbox, sandbox.shims + "/keystow", ["allow"], setting: lookalike(of: KeystowVariable.noReveal), to: "1")
      let file = try #require(Paths.resolved(sandbox.repo)) + "/keystow.toml"
      #expect(outcome.status == 0)
      #expect(outcome.error.hasSuffix("keystow: allowed \(file)\n"))
    }
  }

  @Test func theCommandLineInterfaceCountsAValueThatBeginsWithACombiningMarkAsSet() throws {
    try launched { sandbox, store in
      try sandbox.configure("", store: store)
      try sandbox.declare("[settings]\nA = \"x\"\n", allowed: false)
      try sandbox.linkBuilt("keystow")
      // U+0301 makes one character of text with the `=` before it, and the entry is still that of the variable.
      let outcome = try start(
        sandbox, sandbox.shims + "/keystow", ["allow"], setting: KeystowVariable.noReveal, to: "\u{301}")
      #expect(outcome.status == 8)
      #expect(outcome.error == "keystow: a declaration is not allowed while KEYSTOW_NO_REVEAL is set\n")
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
