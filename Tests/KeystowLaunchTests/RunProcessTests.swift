import Foundation
import KeystowCore
import KeystowTestSupport
import Testing

/// `keystow run` through the built `keystow`, started only through `LaunchSandbox.start`. Every store and every
/// sandbox here is a throwaway one, and no item here is protected, so nothing asks for Touch ID.
@Suite struct RunProcessTests {
  /// Runs `body` with a sandbox whose configuration names a throwaway store, which holds the item `acme/token`.
  private func sandbox(_ body: (LaunchSandbox, TestStore) throws -> Void) throws {
    try withTestStore { store throws in
      try withLaunchSandbox { sandbox throws in
        try store.addItem("acme/token")
        try sandbox.configure("", store: store)
        try sandbox.linkBuilt("keystow")
        try body(sandbox, store)
      }
    }
  }

  /// Starts `keystow run` with `arguments`, which begin with the variables to set.
  private func run(_ sandbox: LaunchSandbox, _ arguments: [String]) throws -> ProcessOutcome {
    try sandbox.start(sandbox.shims + "/keystow", ["run"] + arguments)
  }

  @Test func startsTheCommandWithTheVariableSetAndItsArgumentsUnchanged() throws {
    try sandbox { sandbox, _ in
      try sandbox.writeExecutable(
        "#!/bin/sh\nprintf '%s' \"$A\"\nfor a in \"$@\"; do printf '[%s]' \"$a\"; done\n", to: sandbox.bin + "/printer")
      let outcome = try run(sandbox, ["A=acme/token", "--", "printer", "a b", "", "--flag", "é"])
      #expect(outcome.output == fakeValue + "[a b][][--flag][é]")
      #expect(outcome.status == 0 && outcome.error.isEmpty)
    }
  }

  @Test func givesBackTheCommandsExitStatus() throws {
    try sandbox { sandbox, _ in
      try sandbox.writeExecutable("#!/bin/sh\nexit 7\n", to: sandbox.bin + "/fails")
      #expect(try run(sandbox, ["A=acme/token", "--", "fails"]).status == 7)
    }
  }

  @Test func setsAVariableThatTheEnvironmentHoldsAndLeavesTheOthersAlone() throws {
    try sandbox { sandbox, _ in
      let script =
        "#!/bin/sh\nprintf '%s|%s|' \"$HOME\" \"$XDG_CONFIG_HOME\"\n/usr/bin/env | /usr/bin/grep -c '^HOME='\n"
      try sandbox.writeExecutable(script, to: sandbox.bin + "/printer")
      let outcome = try run(sandbox, ["HOME=acme/token", "--", "printer"])
      // The variable has the item's value, once, and the rest of the environment is as it was.
      #expect(outcome.output == "\(fakeValue)|\(sandbox.home)/.config|1\n")
      #expect(outcome.status == 0)
    }
  }

  @Test func startsACommandThatIsWrittenAsAPath() throws {
    try sandbox { sandbox, _ in
      try sandbox.writeExecutable("#!/bin/sh\nprintf '%s' \"$A\"\n", to: sandbox.repo + "/tool")
      #expect(try run(sandbox, ["A=acme/token", "--", "./tool"]).output == fakeValue)
      #expect(try run(sandbox, ["A=acme/token", "--", sandbox.repo + "/tool"]).output == fakeValue)
    }
  }

  @Test func startsAWrappedCommandThroughItsLinkWhichIsALaunchOfItsOwn() throws {
    try sandbox { sandbox, store in
      try sandbox.configure("[commands.gh.settings]\nS = \"setting\"\n", store: store)
      try sandbox.installBuilt("gh", script: "printf '%s|%s' \"$A\" \"$S\"")
      let outcome = try run(sandbox, ["A=acme/token", "--", "gh"])
      // The command gets what `run` names and what its own declaration gives.
      #expect(outcome.output == fakeValue + "|setting")
      #expect(outcome.status == 0 && outcome.error.isEmpty)
    }
  }

  @Test func exitsAsALaunchDoesWhereItStartsNoCommand() throws {
    try sandbox { sandbox, _ in
      let missing = try run(sandbox, ["A=acme/token", "--", "nope"])
      #expect(missing.status == 127 && missing.output.isEmpty)
      #expect(missing.error == "keystow: nope: command not found\n")

      FileManager.default.createFile(
        atPath: sandbox.bin + "/broken", contents: Data([0, 1, 2, 3]), attributes: [.posixPermissions: 0o755])
      let broken = try run(sandbox, ["A=acme/token", "--", "broken"])
      #expect(broken.status == 126 && broken.output.isEmpty)
      #expect(broken.error == "keystow: \(sandbox.bin)/broken: cannot be run\n")

      try sandbox.writeExecutable("#!/bin/sh\nprintf ran\n", to: sandbox.bin + "/printer")
      let refused = try run(sandbox, ["A=acme/missing", "--", "printer"])
      #expect(refused.status == 125 && refused.output.isEmpty)
      #expect(refused.error == "keystow: acme/missing: no such item\n")

      let usage = try run(sandbox, ["A", "--", "printer"])
      #expect(usage.status == 2 && usage.output.isEmpty)
    }
  }
}
