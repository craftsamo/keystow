import Foundation
import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowLaunch

/// The built `keystow` behind a shim of a version manager, which leads back to it. Every store and every sandbox here
/// is a throwaway one.
@Suite(.timeLimit(.minutes(1))) struct LedBackProcessTests {
  /// How often a shim runs before it gives up by itself, so that a launch which does not stop it still ends. It is
  /// more than the launches in a row that keystow allows.
  private static let shimLimit = 200

  /// How a shim starts the file it finds: in its own place, or as a child that it waits for.
  private enum Start {
    case exec, child

    var line: String {
      switch self {
      case .exec: "exec \"$directory/gh\" \"$@\""
      case .child: "{ \"$directory/gh\" \"$@\"; exit $?; }"
      }
    }
  }

  private func launched(_ body: (LaunchSandbox, TestStore) throws -> Void) throws {
    try withTestStore { store throws in try withLaunchSandbox { sandbox throws in try body(sandbox, store) } }
  }

  /// The lines of a script that append a line to `log` and give up once it has more than ``shimLimit`` of them.
  private func counted(_ log: String) -> String {
    "printf 'run\\n' >> '\(log)'\n[ \"$(/usr/bin/grep -c run '\(log)')\" -gt \(Self.shimLimit) ] && exit 99"
  }

  /// Makes a shim named `gh` in the directory `directory` of the sandbox, as a version manager that has no version of
  /// its own writes one: it goes through `PATH` from the front, leaves out its own directory, and starts the first
  /// `gh` it finds. Each run appends a line to `directory.log` in the sandbox. `interpreter` is what the script names
  /// to run it.
  private func makeShim(
    in directory: String, _ sandbox: LaunchSandbox, _ start: Start = .exec, interpreter: String = "/bin/sh"
  ) throws {
    let log = sandbox.directory + "/" + directory + ".log"
    let script = """
      #!\(interpreter)
      \(counted(log))
      own=${0%/*}
      IFS=:
      for directory in $PATH; do
        [ "$directory" = "$own" ] && continue
        [ -x "$directory/gh" ] && \(start.line)
      done
      exit 127

      """
    try sandbox.writeExecutable(script, to: sandbox.directory + "/" + directory + "/gh")
  }

  /// How often the shim in `directory` ran.
  private func runs(of directory: String, _ sandbox: LaunchSandbox) throws -> Int {
    let log = try String(contentsOfFile: sandbox.directory + "/" + directory + ".log", encoding: .utf8)
    return log.split(separator: "\n").count
  }

  /// A `PATH` of the links, the directories `between` of the sandbox and the real commands.
  private func searchPath(_ sandbox: LaunchSandbox, _ between: String...) -> String {
    var directories = [sandbox.shims]
    directories += between.map { "\(sandbox.directory)/\($0)" }
    directories.append(sandbox.bin)
    return directories.joined(separator: ":")
  }

  /// What keystow writes when it stops `gh` after the launches in a row that it allows, where `file` is what this one
  /// would start.
  private func tooOften(_ file: String) -> String {
    "keystow: gh is not started: 100 launches in a row each started the next, and this one would start \(file)\n"
  }

  /// Wraps `gh` over a real command that prints what keystow passed and its arguments.
  private func wrap(_ sandbox: LaunchSandbox, _ store: TestStore) throws {
    try store.addItem("acme/token")
    try sandbox.configure(
      "[commands.gh.secrets]\nA = \"acme/token\"\n[commands.gh.settings]\nS = \"setting\"\n", store: store)
    try sandbox.installBuilt(
      "gh", script: "printf '%s|%s|' \"$A\" \"$S\"; for a in \"$@\"; do printf '[%s]' \"$a\"; done")
  }

  @Test func startsTheRealCommandBehindAShimThatRunsOnce() throws {
    try launched { sandbox, store in
      try wrap(sandbox, store)
      try makeShim(in: "one", sandbox)
      let outcome = try sandbox.start(
        sandbox.shims + "/gh", ["a b", "", "--flag"], searchPath: searchPath(sandbox, "one"))
      #expect(outcome.output == fakeValue + "|setting|[a b][][--flag]")
      #expect(outcome.error.isEmpty)
      #expect(outcome.status == 0)
      #expect(try runs(of: "one", sandbox) == 1)
    }
  }

  @Test func startsTheRealCommandBehindTwoShimsThatEachRunOnce() throws {
    try launched { sandbox, store in
      try wrap(sandbox, store)
      try makeShim(in: "one", sandbox)
      try makeShim(in: "two", sandbox)
      let outcome = try sandbox.start(sandbox.shims + "/gh", ["x"], searchPath: searchPath(sandbox, "one", "two"))
      #expect(outcome.output == fakeValue + "|setting|[x]")
      #expect(outcome.error.isEmpty)
      #expect(outcome.status == 0)
      #expect(try runs(of: "one", sandbox) == 1)
      #expect(try runs(of: "two", sandbox) == 1)
    }
  }

  // A shim that is started by its path was not reached through a launch, so no launch lists it before it leads back.
  @Test func runsAShimTwiceThatWasNotStartedThroughKeystow() throws {
    try launched { sandbox, store in
      try wrap(sandbox, store)
      try makeShim(in: "one", sandbox)
      let outcome = try sandbox.start(
        sandbox.directory + "/one/gh", ["x"], searchPath: searchPath(sandbox, "one"))
      #expect(outcome.output == fakeValue + "|setting|[x]")
      #expect(outcome.error.isEmpty)
      #expect(outcome.status == 0)
      #expect(try runs(of: "one", sandbox) == 2)
    }
  }

  @Test func refusesWithNotFoundWhenNothingIsBehindAShim() throws {
    try launched { sandbox, store in
      try sandbox.configure("[commands.gh]\n", store: store)
      try sandbox.linkBuilt("gh")
      try makeShim(in: "one", sandbox)
      let outcome = try sandbox.start(sandbox.shims + "/gh", searchPath: searchPath(sandbox, "one"))
      #expect(outcome.status == 127)
      #expect(
        outcome.error
          == "keystow: gh: only \(sandbox.directory)/one/gh was found, and it leads back to keystow\n")
      #expect(outcome.output.isEmpty)
      #expect(try runs(of: "one", sandbox) == 1)
    }
  }

  // Both pipes are read to their end, which comes only when no process that was started holds them any more.
  @Test func stopsAShimThatStartsItAsAChild() throws {
    try launched { sandbox, store in
      try wrap(sandbox, store)
      try makeShim(in: "one", sandbox, .child)
      let outcome = try sandbox.start(sandbox.shims + "/gh", searchPath: searchPath(sandbox, "one"))
      let shim = sandbox.directory + "/one/gh"
      #expect(outcome.status == 125)
      #expect(outcome.error == tooOften(shim))
      #expect(outcome.output.isEmpty)
      #expect(try runs(of: "one", sandbox) == 100)
    }
  }

  // Every child process takes the first shim again, since it stands deeper than the one that listed it.
  @Test func stopsAShimThatHandsOverInItsPlaceToOneThatStartsAChild() throws {
    try launched { sandbox, store in
      try wrap(sandbox, store)
      try makeShim(in: "one", sandbox)
      try makeShim(in: "two", sandbox, .child)
      let outcome = try sandbox.start(sandbox.shims + "/gh", searchPath: searchPath(sandbox, "one", "two"))
      #expect(outcome.status == 125)
      #expect(outcome.error == tooOften(sandbox.directory + "/one/gh"))
      #expect(outcome.output.isEmpty)
      #expect(try runs(of: "one", sandbox) == 50)
      #expect(try runs(of: "two", sandbox) == 50)
    }
  }

  // The shim of `gh` hands over to `helper`, whose own shim leads back before the real `helper` calls `gh`.
  @Test func startsTheRealCommandBehindShimsOfTwoNames() throws {
    try launched { sandbox, store in
      try sandbox.configure("[commands.gh]\n[commands.helper]\n", store: store)
      try sandbox.installBuilt("gh", script: "printf 'real gh'")
      try sandbox.linkBuilt("helper")
      let one = sandbox.directory + "/one"
      try sandbox.writeExecutable(
        "#!/bin/sh\n\(counted(sandbox.directory + "/one.log"))\nexec helper\n", to: one + "/gh")
      let helperShim = """
        #!/bin/sh
        \(counted(sandbox.directory + "/helper.log"))
        own=${0%/*}
        IFS=:
        for directory in $PATH; do
          [ "$directory" = "$own" ] && continue
          [ -x "$directory/helper" ] && exec "$directory/helper"
        done
        exit 127

        """
      try sandbox.writeExecutable(helperShim, to: one + "/helper")
      try sandbox.writeExecutable("#!/usr/bin/perl\nexec(\"gh\") or die;\n", to: sandbox.bin + "/helper")
      let outcome = try sandbox.start(sandbox.shims + "/gh", searchPath: searchPath(sandbox, "one"))
      #expect(outcome.output == "real gh")
      #expect(outcome.error.isEmpty)
      #expect(outcome.status == 0)
      #expect(try runs(of: "one", sandbox) == 1)
      #expect(try runs(of: "helper", sandbox) == 1)
    }
  }

  @Test func findsAScriptAgainThatRunsAnotherCommandOfItsOwnName() throws {
    try launched { sandbox, store in
      try sandbox.configure("[commands.gh]\n", store: store)
      try sandbox.linkBuilt("gh")
      let runner = "#!/bin/sh\nprintf 'first %s\\n' \"$*\"\n[ \"$1\" = run ] && shift && exec \"$@\"\nexit 0\n"
      try sandbox.writeExecutable(runner, to: sandbox.directory + "/one/gh")
      try sandbox.writeExecutable("#!/bin/sh\nprintf 'other %s\\n' \"$*\"\n", to: sandbox.bin + "/gh")
      let script = sandbox.directory + "/serve"
      try sandbox.writeExecutable("#!/bin/sh\nexec gh serve 8080\n", to: script)
      let outcome = try sandbox.start(sandbox.shims + "/gh", ["run", script], searchPath: searchPath(sandbox, "one"))
      #expect(outcome.output == "first run \(script)\nfirst serve 8080\n")
      #expect(outcome.error.isEmpty)
      #expect(outcome.status == 0)
    }
  }

  // Wrapped, the interpreter is a launch between the shim and its return, of another name and with other arguments.
  @Test(arguments: [false, true])
  func startsTheRealCommandBehindAShimWhoseInterpreterIsFoundInPath(isWrapped: Bool) throws {
    try launched { sandbox, store in
      try sandbox.configure("[commands.gh]\n[commands.bash]\n", store: store)
      try sandbox.installBuilt("gh", script: "printf 'real gh'")
      try FileManager.default.createSymbolicLink(atPath: sandbox.bin + "/bash", withDestinationPath: "/bin/bash")
      if isWrapped { try sandbox.linkBuilt("bash") }
      try makeShim(in: "one", sandbox, interpreter: "/usr/bin/env bash")
      let outcome = try sandbox.start(sandbox.shims + "/gh", searchPath: searchPath(sandbox, "one"))
      #expect(outcome.output == "real gh")
      #expect(outcome.error.isEmpty)
      #expect(outcome.status == 0)
      #expect(try runs(of: "one", sandbox) == 1)
    }
  }

  // `/bin/sh` under the name `gh` is a program of another name that stands where a shim does. The text it runs comes
  // back to keystow in the same process with the same arguments.
  @Test func passesOverAProgramOfAnotherNameThatLedItBack() throws {
    try launched { sandbox, store in
      try sandbox.configure("[commands.gh]\n", store: store)
      try sandbox.installBuilt("gh", script: "for a in \"$@\"; do printf '[%s]' \"$a\"; done")
      let one = sandbox.directory + "/one"
      try FileManager.default.createDirectory(atPath: one, withIntermediateDirectories: true)
      try FileManager.default.createSymbolicLink(atPath: one + "/gh", withDestinationPath: "/bin/sh")
      let text = counted(sandbox.directory + "/one.log") + "\nexec gh -c \"$0\" \"$0\""
      let outcome = try sandbox.start(
        sandbox.shims + "/gh", ["-c", text, text], searchPath: searchPath(sandbox, "one"))
      #expect(outcome.output == "[-c][\(text)][\(text)]")
      #expect(outcome.error.isEmpty)
      #expect(outcome.status == 0)
      #expect(try runs(of: "one", sandbox) == 1)
    }
  }

  @Test func findsAgainAProgramThatStartsItsOwnNameInTheSameProcess() throws {
    try launched { sandbox, store in
      try sandbox.configure("[commands.gh]\n", store: store)
      try FileManager.default.createSymbolicLink(atPath: sandbox.bin + "/gh", withDestinationPath: "/usr/bin/env")
      try sandbox.linkBuilt("gh")
      let outcome = try sandbox.start(sandbox.shims + "/gh", ["gh", "/usr/bin/printf", "ok"])
      #expect(outcome.output == "ok")
      #expect(outcome.error.isEmpty)
      #expect(outcome.status == 0)
    }
  }

  /// Where the program that prints the note stands, and how the command comes to it.
  enum Layout: CaseIterable {
    case program, shellScript, linkedNodeScript, shimThatStartsItByPath

    /// Whether what the launch becomes may be a shim.
    var isListed: Bool { self == .shellScript || self == .shimThatStartsItByPath }
  }

  // What caches by the environment keeps its cache only when the environment is the same from start to start.
  @Test(arguments: Layout.allCases)
  func givesACommandTheSameNoteAtEveryStart(_ layout: Layout) throws {
    try launched { sandbox, store in
      try sandbox.configure("[commands.gh]\n", store: store)
      try sandbox.linkBuilt("gh")
      let printing = "#!/usr/bin/perl\nprint $ENV{KEYSTOW_STARTED};\n"
      switch layout {
      case .program:
        try sandbox.writeExecutable(printing, to: sandbox.bin + "/gh")
      case .shellScript:
        try sandbox.writeExecutable("#!/bin/sh\nprintf %s \"$KEYSTOW_STARTED\"\n", to: sandbox.bin + "/gh")
      case .linkedNodeScript:
        try sandbox.writeExecutable(printing, to: sandbox.directory + "/lib/cli.js")
        try FileManager.default.createSymbolicLink(
          atPath: sandbox.bin + "/gh", withDestinationPath: sandbox.directory + "/lib/cli.js")
      case .shimThatStartsItByPath:
        let version = sandbox.directory + "/versions/gh"
        try sandbox.writeExecutable(printing, to: version)
        try sandbox.writeExecutable("#!/bin/bash\nexec '\(version)' \"$@\"\n", to: sandbox.bin + "/gh")
      }
      let first = try sandbox.start(sandbox.shims + "/gh", ["a"])
      let second = try sandbox.start(sandbox.shims + "/gh", ["a"])
      #expect(second.output == first.output)
      #expect(layout.isListed ? first.output.hasPrefix("1:") : first.output == "1")
      #expect(first.error.isEmpty && second.error.isEmpty)
      #expect(first.status == 0 && second.status == 0)
    }
  }

  // The script that asks and the shell inside it each stay until what they started has ended.
  @Test func placesAProcessOneDeeperThanItsParent() throws {
    try launched { sandbox, store in
      try sandbox.configure("[commands.gh]\n", store: store)
      try sandbox.installBuilt("gh", script: "printf '%s\\n' \"$KEYSTOW_STARTED\"")
      try sandbox.writeExecutable("#!/bin/sh\ngh\n/bin/sh -c 'gh; :'\n:\n", to: sandbox.bin + "/asks")
      let outcome = try sandbox.start(sandbox.bin + "/asks")
      let notes = outcome.output.split(separator: "\n").map { $0.split(separator: ":").map(String.init) }
      try #require(notes.count == 2 && notes.allSatisfy { $0.count == 3 })
      let outer = try #require(Int(notes[0][1]))
      let inner = try #require(Int(notes[1][1]))
      #expect(inner == outer + 1)
      #expect(notes[0][2] == StartedCommands.checksum(of: []) + sandbox.bin + "/gh")
      #expect(notes[1][2] == notes[0][2])
    }
  }
}
