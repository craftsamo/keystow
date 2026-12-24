import Foundation
import KeystowTestSupport
import Testing

@testable import KeystowCore

@Suite struct ExecutableSearchTests {
  /// A directory `name` under `base`, and a file `tool` in it with `mode`.
  @discardableResult
  private func makeTool(_ base: URL, in name: String, mode: Int = 0o755) throws -> String {
    let folder = base.appendingPathComponent(name)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("tool")
    try Data("#!/bin/sh\n".utf8).write(to: file)
    try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path)
    return file.path
  }

  @Test func theFirstDirectoryWins() throws {
    try withTemporaryDirectory { base in
      let first = try makeTool(base, in: "one")
      try makeTool(base, in: "two")
      let path = "\(base.path)/one:\(base.path)/two"
      #expect(ExecutableSearch.first(named: "tool", inPath: path) == first)
    }
  }

  @Test func aFileThatIsNotExecutableIsSkipped() throws {
    try withTemporaryDirectory { base in
      try makeTool(base, in: "one", mode: 0o644)
      let second = try makeTool(base, in: "two")
      let path = "\(base.path)/one:\(base.path)/two"
      #expect(ExecutableSearch.first(named: "tool", inPath: path) == second)
    }
  }

  @Test func aDirectoryOfThatNameIsSkipped() throws {
    try withTemporaryDirectory { base in
      try FileManager.default.createDirectory(
        at: base.appendingPathComponent("one/tool"), withIntermediateDirectories: true)
      let second = try makeTool(base, in: "two")
      let path = "\(base.path)/one:\(base.path)/two"
      #expect(ExecutableSearch.first(named: "tool", inPath: path) == second)
    }
  }

  @Test func aLinkCountsAndIsReturnedAsItIs() throws {
    try withTemporaryDirectory { base in
      let target = try makeTool(base, in: "real")
      try FileManager.default.createDirectory(
        at: base.appendingPathComponent("links"), withIntermediateDirectories: true)
      let link = base.path + "/links/tool"
      try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: target)
      #expect(ExecutableSearch.first(named: "tool", inPath: base.path + "/links") == link)
    }
  }

  @Test func aMissingDirectoryIsSkipped() throws {
    try withTemporaryDirectory { base in
      let second = try makeTool(base, in: "two")
      let path = "\(base.path)/missing:\(base.path)/two"
      #expect(ExecutableSearch.first(named: "tool", inPath: path) == second)
    }
  }

  @Test func acceptsCanRefuseTheFirst() throws {
    try withTemporaryDirectory { base in
      let first = try makeTool(base, in: "one")
      let second = try makeTool(base, in: "two")
      let path = "\(base.path)/one:\(base.path)/two"
      #expect(ExecutableSearch.first(named: "tool", inPath: path, where: { $0 != first }) == second)
      #expect(ExecutableSearch.first(named: "tool", inPath: path, where: { _ in false }) == nil)
    }
  }

  @Test func aBadNameGivesNil() throws {
    try withTemporaryDirectory { base in
      try makeTool(base, in: "one")
      let path = base.path + "/one"
      #expect(ExecutableSearch.first(named: "one/tool", inPath: base.path) == nil)
      #expect(ExecutableSearch.first(named: "", inPath: path) == nil)
    }
  }

  @Test func aFinalSlashIsNotDoubled() throws {
    try withTemporaryDirectory { base in
      let tool = try makeTool(base, in: "one")
      #expect(ExecutableSearch.first(named: "tool", inPath: base.path + "/one/") == tool)
    }
  }

  @Test func anEmptyPathGivesNil() {
    #expect(ExecutableSearch.first(named: "keystow-no-such-file", inPath: "") == nil)
  }

  @Test(arguments: [
    ("/usr/bin:/bin", "/usr/bin:/bin"),
    ("bin", "/work/bin"),
    ("./bin", "/work/bin"),
    (".", "/work"),
    ("", "/work"),
    ("/a::b:", "/a:/work:/work/b:/work"),
    ("./bin/sub:../up", "/work/bin/sub:/work/../up"),
  ])
  func putsEachRelativeEntryAfterTheWorkingDirectory(_ path: String, _ expected: String) {
    #expect(ExecutableSearch.absolute(path, from: "/work") == expected)
  }

  @Test func aFinalSlashOfTheWorkingDirectoryIsNotDoubled() {
    #expect(ExecutableSearch.absolute("bin:.:/abs", from: "/work/") == "/work/bin:/work:/abs")
  }

  // An empty working directory is none, as for a process whose directory was removed.
  @Test(arguments: [("bin:.:/abs:./x", "/abs"), ("/a::/b:", "/a:/b"), ("bin", "")])
  func leavesEachRelativeEntryOutWithoutAWorkingDirectory(_ path: String, _ expected: String) {
    #expect(ExecutableSearch.absolute(path, from: "") == expected)
  }

  @Test func findsNothingUnderTheRootDirectoryWithoutAWorkingDirectory() {
    #expect(ExecutableSearch.file(for: "echo", inPath: "bin", from: "") == nil)
    #expect(ExecutableSearch.file(for: "bin/echo", inPath: "/bin", from: "") == nil)
    #expect(ExecutableSearch.file(for: "echo", inPath: "bin:/bin", from: "") == "/bin/echo")
    #expect(ExecutableSearch.file(for: "/bin/echo", inPath: "", from: "") == "/bin/echo")
  }

  @Test func aCommandWithoutASlashIsSearchedForInThePathFromTheWorkingDirectory() throws {
    try withTemporaryDirectory { base in
      let tool = try makeTool(base, in: "one")
      #expect(ExecutableSearch.file(for: "tool", inPath: base.path + "/one", from: "/nonexistent") == tool)
      // A relative entry of the path is taken from the working directory.
      #expect(ExecutableSearch.file(for: "tool", inPath: "one", from: base.path) == tool)
      #expect(ExecutableSearch.file(for: "tool", inPath: "two", from: base.path) == nil)
      #expect(ExecutableSearch.file(for: "", inPath: base.path + "/one", from: base.path) == nil)
    }
  }

  /// The directory `name` under `base`, made when it is missing.
  private func makeDirectory(_ base: URL, _ name: String) throws -> String {
    let folder = base.appendingPathComponent(name)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder.path
  }

  /// Whether a file of `contents`, under its own name, may be a shim.
  private func mayBeShim(_ contents: String) throws -> Bool {
    try withTemporaryDirectory { base in
      let file = base.appendingPathComponent("file")
      try Data(contents.utf8).write(to: file)
      return ExecutableSearch.mayBeShim(file.path, named: "file")
    }
  }

  @Test(arguments: [
    "#!/bin/sh\n", "#!/bin/sh -e\n", "#!/usr/bin/env bash\n", "#! /nix/store/x/bin/bash -e\n",
    "#!/usr/bin/env -S bash -e\n", "#!\t/bin/zsh\n", "#!/bin/dash\n", "#!/bin/ksh\n", "#!/usr/bin/env fish\n",
    "#!/usr/bin/env -i LANG=C bash\n", "#!sh\n", "#!/bin/sh # a comment\n",
  ])
  func aScriptThatAShellRunsMayBeAShim(_ contents: String) throws {
    #expect(try mayBeShim(contents))
  }

  @Test(arguments: [
    "#!/usr/bin/env node\n", "#!/opt/x/bin/python3.13\n", "#!/usr/bin/ruby\n", "#!\n", "#!", "#! \t \n",
    "#!/usr/bin/perl /bin/sh\n", "#!/usr/bin/env node bash\n", "#!/usr/bin/env\n", "#!/usr/bin/env -i A=sh\n",
    "#!/usr/bin/env python3 # bash\n", "#!/bin/sh/python\n", "#!/usr/bin/env\nbash\n", " #!/bin/sh\n", "!#/bin/sh\n",
    "\n#!/bin/sh\n", "\0\u{1}\u{2}\u{3}", "", "#",
  ])
  func aFileThatNoShellRunsIsNoShimUnderItsOwnName(_ contents: String) throws {
    #expect(try !mayBeShim(contents))
  }

  // macOS reads 512 bytes of the first line, and runs no script whose line does not end within them.
  @Test func readsNoMoreOfAFirstLineThanMacOSDoes() throws {
    let line = "#!/bin/sh"
    let toTheLimit = String(repeating: " ", count: 512 - line.utf8.count - 1)
    #expect(try mayBeShim(line + toTheLimit + "\n"))
    #expect(try !mayBeShim(line + toTheLimit + " \n"))
    #expect(try !mayBeShim(line + " " + String(repeating: "x", count: 600) + "\n"))
    #expect(try !mayBeShim(line))
    #expect(try mayBeShim(line + " # " + String(repeating: "x", count: 600)))
  }

  @Test func aFileThatCannotBeReadIsNoScript() throws {
    try withTemporaryDirectory { base in
      let unreadable = try makeTool(base, in: "one", mode: 0o111)
      #expect(!ExecutableSearch.mayBeShim(unreadable, named: "tool"))
      #expect(!ExecutableSearch.mayBeShim(base.path + "/missing", named: "missing"))
      #expect(!ExecutableSearch.mayBeShim(base.path, named: base.lastPathComponent))
    }
  }

  @Test(
    arguments: [
      ("gh", "aqua-proxy", true), ("aqua-proxy", "gh", true), ("python3", "mise", true), ("mise", "python3", true),
      ("python3", "python3.13", false), ("python3.13", "python3", false), ("vi", "vim", false), ("vim", "vi", false),
      ("emacs", "Emacs", false), ("Emacs", "emacs", false), ("gh", "gh", false), ("make", "gmake", false),
      ("gmake", "make", false),
    ] as [(String, String, Bool)])
  func aLinkToAProgramOfAnotherNameMayBeAShim(_ name: String, _ target: String, _ mayBeShim: Bool) throws {
    try withTemporaryDirectory { base in
      let file = try makeDirectory(base, "programs") + "/" + target
      try Data("a program".utf8).write(to: URL(fileURLWithPath: file))
      let link = try makeDirectory(base, "links") + "/" + name
      try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: file)
      #expect(ExecutableSearch.mayBeShim(link, named: name) == mayBeShim)
    }
  }

  // A script is what its interpreter makes it, wherever a link leads to it from.
  @Test(
    arguments: [
      ("claude", "cli.js", "#!/usr/bin/env node\n", false),
      ("python3-config", "python3.15-config", "#!/usr/bin/python3\n", false),
      ("gh", "wrapper", "#!/bin/sh\n", true), ("gh", "gh.sh", "#!/bin/sh\n", true),
      ("gh", "cli.js", "#!/usr/bin/env node", false),
    ] as [(String, String, String, Bool)])
  func aLinkToAScriptOfAnotherNameMayBeAShimOnlyForAShell(
    _ name: String, _ target: String, _ contents: String, _ mayBeShim: Bool
  ) throws {
    try withTemporaryDirectory { base in
      let file = try makeDirectory(base, "programs") + "/" + target
      try Data(contents.utf8).write(to: URL(fileURLWithPath: file))
      let link = try makeDirectory(base, "links") + "/" + name
      try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: file)
      #expect(ExecutableSearch.mayBeShim(link, named: name) == mayBeShim)
    }
  }

  @Test(arguments: [("gh", "aqua-proxy", true), ("aqua-proxy", "gh", false)] as [(String, String, Bool)])
  func theLastNameThatLinksLeadToDecides(_ middle: String, _ last: String, _ mayBeShim: Bool) throws {
    try withTemporaryDirectory { base in
      let file = try makeDirectory(base, "programs") + "/" + last
      try Data("a program".utf8).write(to: URL(fileURLWithPath: file))
      let second = try makeDirectory(base, "second") + "/" + middle
      try FileManager.default.createSymbolicLink(atPath: second, withDestinationPath: file)
      let first = try makeDirectory(base, "first") + "/gh"
      try FileManager.default.createSymbolicLink(atPath: first, withDestinationPath: second)
      #expect(ExecutableSearch.mayBeShim(first, named: "gh") == mayBeShim)
    }
  }

  @Test func aCommandWithASlashIsTheFileAtThatPathWhateverThePath() throws {
    try withTemporaryDirectory { base in
      let tool = try makeTool(base, in: "one")
      let plain = try makeTool(base, in: "two", mode: 0o644)
      #expect(ExecutableSearch.file(for: tool, inPath: "", from: "/nonexistent") == tool)
      #expect(ExecutableSearch.file(for: "one/tool", inPath: "", from: base.path) == tool)
      #expect(ExecutableSearch.file(for: "./one/tool", inPath: "", from: base.path + "/") == base.path + "/./one/tool")
      // Whether such a file can be run shows when it is started.
      #expect(ExecutableSearch.file(for: plain, inPath: "", from: "/nonexistent") == plain)
      #expect(ExecutableSearch.file(for: "one/missing", inPath: base.path + "/one", from: base.path) == nil)
    }
  }
}
