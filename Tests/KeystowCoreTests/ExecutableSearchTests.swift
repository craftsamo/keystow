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
