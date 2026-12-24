import Foundation
import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowLaunch

/// What a launch writes in `KEYSTOW_STARTED`, and what it does when the note says that it was led back. Every store
/// and every sandbox here is a throwaway one.
@Suite struct LedBackTests {
  private let otherPlace = "4"
  /// The contents of a file that is no script.
  private let program = "a program"

  /// Makes a file named `name` that may be executed in the directory `directory` of the sandbox, and returns its path:
  /// a shell script, or a file of `contents` when that is given instead.
  @discardableResult
  private func make(
    _ name: String = "gh", in directory: String, _ sandbox: LaunchSandbox, contents: String = "#!/bin/sh\n"
  ) throws -> String {
    let file = sandbox.directory + "/" + directory + "/" + name
    try sandbox.writeExecutable(contents, to: file)
    return file
  }

  /// Makes `name` in the directory `directory` of the sandbox a link to the file at `target`, and returns its path.
  private func makeLink(
    _ name: String, in directory: String, to target: String, _ sandbox: LaunchSandbox
  ) throws -> String {
    let folder = sandbox.directory + "/" + directory
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    let link = folder + "/" + name
    try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: target)
    return link
  }

  /// Decides the launch of `name`, called with `arguments` by a process at `place`, with a `PATH` of the links, the
  /// directories `between` of the sandbox and the real commands, and with `note` as `KEYSTOW_STARTED` when it is given.
  private func decide(
    _ sandbox: LaunchSandbox, _ name: String = "gh", between: [String] = [], note: String? = nil,
    arguments: [[UInt8]] = [], place: String = launchPlace, environment: [String: String] = [:],
    keeper: (any StorePasswordKeeper)? = nil
  ) -> LaunchDecision {
    var directories = [sandbox.shims]
    directories += between.map { "\(sandbox.directory)/\($0)" }
    directories.append(sandbox.bin)
    var variables = environment
    variables["PATH"] = directories.joined(separator: ":")
    variables[KeystowVariable.started] = note
    let context = sandbox.context(
      name, environment: variables, arguments: arguments, place: place, keeper: keeper)
    return Launch.decide(context)
  }

  /// The commands that a chain of launches in one process runs: it starts with `gh`, each command that runs leads to
  /// a launch of the name that `next` gives for it, and it ends where `next` gives none, or after twenty.
  private func chain(
    _ sandbox: LaunchSandbox, between: [String], next: (String) -> String?
  ) throws -> [String] {
    var name: String? = "gh"
    var note: String?
    var commands: [String] = []
    while let launched = name, commands.count < 20 {
      let decision = decide(sandbox, launched, between: between, note: note)
      let command = try #require(decision.command)
      commands.append(command)
      note = decision.started
      name = next(command)
    }
    return commands
  }

  /// A launch as the note lists it: the checksum of `arguments`, then `file`.
  private func listed(_ file: String, _ arguments: [String] = []) -> String {
    StartedCommands.checksum(of: arguments.map { Array($0.utf8) }) + file
  }

  /// The note of `times` launches in a row, which lists `launches` of the processes at `place` when there are any.
  private func note(_ times: Int, _ launches: String..., place: String = launchPlace) -> String {
    var fields = [String(times)]
    if !launches.isEmpty { fields += [place] + launches }
    return fields.joined(separator: ":")
  }

  private func wrapped(_ body: (LaunchSandbox) throws -> Void) throws {
    try withGhSandbox { sandbox, store in
      try sandbox.configure("[commands.gh]\n", store: store)
      try body(sandbox)
    }
  }

  @Test(arguments: [
    "a program", "#!/usr/bin/env node\n", "#!/opt/x/bin/python3.13\n", "#!/usr/bin/ruby\n",
  ])
  func givesACommandThatIsNoShimNothingButTheTimes(_ contents: String) throws {
    try wrapped { sandbox in
      let file = try make(in: "one", sandbox, contents: contents)
      for (arguments, place) in [([String](), launchPlace), (["a"], otherPlace)] {
        let bytes = arguments.map { Array($0.utf8) }
        let decision = decide(sandbox, between: ["one"], arguments: bytes, place: place)
        #expect(decision.command == file)
        #expect(decision.started == "1")
        #expect(decision.allAdditionNames.isEmpty && decision.messages.isEmpty)
      }
      #expect(decide(sandbox, between: ["one"], note: "4").started == "5")
    }
  }

  @Test func listsAShellScriptFromItsFirstLaunch() throws {
    try wrapped { sandbox in
      let shim = try make(in: "one", sandbox)
      for _ in 1...2 {
        let decision = decide(sandbox, between: ["one"], arguments: [Array("a".utf8)])
        #expect(decision.command == shim)
        #expect(decision.started == note(1, listed(shim, ["a"])))
      }
    }
  }

  @Test func listsALinkToAProgramThatStandsForManyFromItsFirstLaunch() throws {
    try wrapped { sandbox in
      let proxy = try make("aqua-proxy", in: "programs", sandbox, contents: program)
      let link = try makeLink("gh", in: "one", to: proxy, sandbox)
      let decision = decide(sandbox, between: ["one"])
      #expect(decision.command == link)
      #expect(decision.started == note(1, listed(link)))
    }
  }

  @Test func asksForThePlaceOnlyWhenTheNoteHasAListOrTheFileMayBeAShim() throws {
    try wrapped { sandbox in
      _ = decide(sandbox)
      _ = decide(sandbox, note: "4")
      #expect(sandbox.placeReads == 0)
      _ = decide(sandbox, note: note(1, listed("/elsewhere/tool")))
      #expect(sandbox.placeReads == 1)
      try make(in: "one", sandbox)
      _ = decide(sandbox, between: ["one"])
      #expect(sandbox.placeReads == 2)
      _ = decide(sandbox, between: ["one"], note: note(1, listed("/elsewhere/tool")))
      #expect(sandbox.placeReads == 3)
    }
  }

  @Test func leavesTheNoteForANameThatHasNoEntry() throws {
    try withGhSandbox { sandbox, store in
      try sandbox.configure("[commands.other]\n", store: store)
      #expect(decide(sandbox).started == "1")
    }
  }

  @Test func leavesTheNoteInItsPlaceAmongTheAdditionsUnderNoReveal() throws {
    try withGhSandbox { sandbox, store in
      try sandbox.configure(
        "[commands.gh.secrets]\nTOKEN = \"acme/token\"\n[commands.gh.settings]\nA = \"a\"\nZ = \"z\"\n", store: store)
      let decision = decide(sandbox, environment: [KeystowVariable.noReveal: "1"])
      #expect(decision.started == "1")
      guard case .run(_, let additions, _) = decision else {
        Issue.record("the command runs")
        return
      }
      #expect(additions.map(\.name) == ["A", KeystowVariable.launch, KeystowVariable.started, "Z"])
    }
  }

  @Test func marksNoLaunchForTheNoteAlone() throws {
    try withGhSandbox { sandbox, store in
      try sandbox.configure("[commands.gh]\nrepository = false\n", store: store)
      #expect(decide(sandbox).allAdditionNames.isEmpty)
    }
  }

  @Test func passesOverAShimThatLedItBackAndLeavesTheListOut() throws {
    try wrapped { sandbox in
      let shim = try make(in: "one", sandbox)
      let first = decide(sandbox, between: ["one"])
      #expect(first.command == shim)
      let second = decide(sandbox, between: ["one"], note: first.started)
      #expect(second.command == sandbox.bin + "/gh")
      #expect(second.started == "2")
      #expect(second.messages.isEmpty)
    }
  }

  @Test func passesOverAListedFileWithoutAskingWhatItIs() throws {
    try wrapped { sandbox in
      let file = try make(in: "one", sandbox, contents: program)
      #expect(decide(sandbox, between: ["one"], note: note(1, listed(file))).command == sandbox.bin + "/gh")
    }
  }

  @Test func endsAtTheRealCommandBehindTwoShims() throws {
    try wrapped { sandbox in
      let one = try make(in: "one", sandbox)
      let two = try make(in: "two", sandbox)
      let real = sandbox.bin + "/gh"
      let commands = try chain(sandbox, between: ["one", "two"]) { $0 == real ? nil : "gh" }
      #expect(commands == [one, two, real])
    }
  }

  @Test func endsAtTheRealCommandBehindThreeShims() throws {
    try wrapped { sandbox in
      let one = try make(in: "one", sandbox)
      let two = try make(in: "two", sandbox)
      let three = try make(in: "three", sandbox)
      let real = sandbox.bin + "/gh"
      let commands = try chain(sandbox, between: ["one", "two", "three"]) { $0 == real ? nil : "gh" }
      #expect(commands == [one, two, three, real])
    }
  }

  // A shim hands over to `interp`, which comes back to `gh`. A version manager written as a shell script stands in the
  // same place, and may itself be a shim.
  @Test(arguments: ["a program", "#!/usr/bin/env bash\n"])
  func endsAtTheRealCommandWithACommandBetweenAShimAndItsReturn(_ contents: String) throws {
    try wrapped { sandbox in
      try sandbox.install("interp")
      try sandbox.writeExecutable(contents, to: sandbox.bin + "/interp")
      let shim = try make(in: "one", sandbox)
      let between = sandbox.bin + "/interp"
      let real = sandbox.bin + "/gh"
      let commands = try chain(sandbox, between: ["one"]) { command in
        if command == real { return nil }
        return command == shim ? "interp" : "gh"
      }
      #expect(commands == [shim, between, real])
    }
  }

  // The shim of `gh` hands over to `helper`, whose own shim leads back before the real `helper` calls `gh`.
  @Test func keepsTheShimOfAnotherNameWhenItGoesPastOne() throws {
    try wrapped { sandbox in
      try sandbox.install("helper")
      let shim = try make(in: "one", sandbox)
      let helperShim = try make("helper", in: "one", sandbox)
      let helper = sandbox.bin + "/helper"
      let real = sandbox.bin + "/gh"
      let commands = try chain(sandbox, between: ["one"]) { command in
        if command == real { return nil }
        return command == helper ? "gh" : "helper"
      }
      #expect(commands == [shim, helperShim, helper, real])
    }
  }

  @Test func leavesOutOnlyTheEntriesOfItsNameWhenItGoesPastAShim() throws {
    try wrapped { sandbox in
      let shim = try make(in: "one", sandbox)
      let theirs = listed("/elsewhere/helper")
      let held = note(3, theirs, listed(shim), listed("/elsewhere/gh", ["x"]))
      let decision = decide(sandbox, between: ["one"], note: held)
      #expect(decision.command == sandbox.bin + "/gh")
      #expect(decision.started == note(4, theirs))
    }
  }

  @Test func keepsTheListForAProgramThatPassesNothingOver() throws {
    try wrapped { sandbox in
      try sandbox.install("interp")
      let theirs = listed("/elsewhere/gh")
      #expect(decide(sandbox, "interp", note: note(2, theirs)).started == note(3, theirs))
    }
  }

  @Test func findsAShimAgainThatComesBackWithOtherArguments() throws {
    try wrapped { sandbox in
      let script = try make(in: "one", sandbox)
      let serve = [Array("serve".utf8)]
      let first = decide(sandbox, between: ["one"], arguments: [Array("run".utf8)])
      let second = decide(sandbox, between: ["one"], note: first.started, arguments: serve)
      #expect(second.command == script)
      #expect(second.started == note(2, listed(script, ["run"]), listed(script, ["serve"])))
      let third = decide(sandbox, between: ["one"], note: second.started, arguments: serve)
      #expect(third.command == sandbox.bin + "/gh")
      #expect(third.started == "3")
    }
  }

  @Test(arguments: ["a program", "#!/usr/bin/env python3\n"])
  func findsAgainACommandThatIsNoShimHoweverOftenItComesBack(_ contents: String) throws {
    try wrapped { sandbox in
      let file = try make(in: "one", sandbox, contents: contents)
      let commands = try chain(sandbox, between: ["one"]) { _ in "gh" }
      #expect(commands == Array(repeating: file, count: 20))
    }
  }

  /// Each row is a command's name, the name of the program that the command's link leads to, and whether that link is
  /// a shim.
  @Test(
    arguments: [
      ("gh", "aqua-proxy", true), ("python3", "mise", true), ("python3", "python3.13", false), ("vi", "vim", false),
      ("emacs", "Emacs", false), ("make", "gmake", false),
    ] as [(String, String, Bool)])
  func listsAndPassesOverALinkToAProgramOfAnotherName(_ name: String, _ target: String, _ isShim: Bool) throws {
    try wrapped { sandbox in
      // The sandbox has `gh` already.
      if name != "gh" { try sandbox.install(name) }
      let real = try make(target, in: "programs", sandbox, contents: program)
      let link = try makeLink(name, in: "one", to: real, sandbox)
      let first = decide(sandbox, name, between: ["one"])
      let second = decide(sandbox, name, between: ["one"], note: first.started)
      #expect(first.command == link)
      #expect(first.started == (isShim ? note(1, listed(link)) : "1"))
      #expect(second.command == (isShim ? sandbox.bin + "/" + name : link))
    }
  }

  // A child of the process that wrote a list stands at another place.
  @Test(arguments: ["4", "100.200.300"])
  func leavesOutTheListOfAnotherPlaceAndGoesOnCounting(_ place: String) throws {
    try wrapped { sandbox in
      try sandbox.install("tool")
      let shim = try make(in: "one", sandbox)
      let held = note(7, listed(shim))
      let decision = decide(sandbox, between: ["one"], note: held, place: place)
      #expect(decision.command == shim)
      #expect(decision.started == note(8, listed(shim), place: place))
      #expect(decide(sandbox, "tool", note: held, place: place).started == "8")
    }
  }

  @Test func refusesWithNotFoundWhenOnlyShimsThatLedItBackAreThere() throws {
    try wrapped { sandbox in
      try FileManager.default.removeItem(atPath: sandbox.bin + "/gh")
      let first = try make(in: "one", sandbox)
      let second = try make(in: "two", sandbox)
      let message = "keystow: gh: only \(first) was found, and it leads back to keystow"
      #expect(
        decide(sandbox, between: ["one"], note: note(1, listed(first))) == .refuse(code: 127, messages: [message]))
      #expect(
        decide(sandbox, between: ["one", "two"], note: note(2, listed(second), listed(first)))
          == .refuse(code: 127, messages: [message]))
      #expect(decide(sandbox) == .refuse(code: 127, messages: ["keystow: gh: command not found"]))
    }
  }

  @Test func writesTheControlCharactersOfTheShimsPathSoThatTheyChangeNothing() throws {
    try wrapped { sandbox in
      try FileManager.default.removeItem(atPath: sandbox.bin + "/gh")
      let shim = try make(in: "o\u{1B}ne", sandbox)
      let shown = sandbox.directory + "/o\\u{1B}ne/gh"
      #expect(
        decide(sandbox, between: ["o\u{1B}ne"], note: note(1, listed(shim)))
          == .refuse(code: 127, messages: ["keystow: gh: only \(shown) was found, and it leads back to keystow"]))
    }
  }

  @Test func letsTheHundredthLaunchInARowThroughAndRefusesTheNext() throws {
    try wrapped { sandbox in
      let file = sandbox.bin + "/gh"
      #expect(decide(sandbox, note: note(99)).started == "100")
      let message =
        "keystow: gh is not started: 100 launches in a row each started the next, and this one would start \(file)"
      let theirs = listed("/elsewhere/tool", ["x"])
      for held in [note(100), note(100, theirs, place: otherPlace), note(Int.max, theirs)] {
        #expect(decide(sandbox, note: held) == .refuse(code: 125, messages: [message]))
      }
    }
  }

  // The last two rows are notes of other shapes, which this one does not read.
  @Test(arguments: [
    "", "x", "0", "-1", "1:{P}", "1:{P}:", "1::{L}", "1:{P}:{F}", "1:{P}:{L}:no-slash", "1:{P}:{L}:", "1::{P}:{L}",
    "0:{P}:{L}", "x:{P}:{L}", ":{P}:{L}", "{P}:{L}", "gh:gh/{P}:{L}", "{P}:1000:1:{L}",
  ])
  func takesAMalformedNoteForNone(_ pattern: String) throws {
    try wrapped { sandbox in
      let shim = try make(in: "one", sandbox)
      let held = pattern.replacingOccurrences(of: "{P}", with: launchPlace)
        .replacingOccurrences(of: "{L}", with: listed(shim))
        .replacingOccurrences(of: "{F}", with: shim)
      let decision = decide(sandbox, between: ["one"], note: held)
      #expect(decision.command == shim)
      #expect(decision.started == note(1, listed(shim)))
    }
  }

  @Test(arguments: [("a:b", "a%3Ab"), ("a%b", "a%25b")])
  func notesAndRecognisesANameThatHoldsAColonOrAPercent(_ name: String, _ written: String) throws {
    try wrapped { sandbox in
      try sandbox.install(name)
      let shim = try make(name, in: "one", sandbox)
      let first = decide(sandbox, name, between: ["one"])
      #expect(first.command == shim)
      #expect(first.started == note(1, listed(sandbox.directory + "/one/" + written)))
      let second = decide(sandbox, name, between: ["one"], note: first.started)
      #expect(second.command == sandbox.bin + "/" + name)
      #expect(second.started == "2")
    }
  }
}
