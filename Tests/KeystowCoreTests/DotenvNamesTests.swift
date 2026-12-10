import Foundation
import KeystowTestSupport
import Testing

@testable import KeystowCore

/// The names the dotenv grammar gives; no test keeps or checks a value.
@Suite struct DotenvNamesTests {
  private func names(_ text: String) -> Set<String> { DotenvNames.names(in: Array(text.utf8)) }

  @Test(
    arguments: [
      ("A=1", ["A"]),
      ("export A=1", ["A"]),
      ("export\tA=1", ["A"]),
      ("  A = 1", ["A"]),
      ("A =1\nB= 2", ["A", "B"]),
      ("A: 1", ["A"]),
      ("A:1", []),
      ("A : 1", []),
      ("A", []),
      ("exportA=1", ["exportA"]),
      ("export=1", ["export"]),
      ("export =1", ["export"]),
      ("export export=1", ["export"]),
      ("# A=1\n\n   \nB=2\n", ["B"]),
      ("A=1\r\nB=2\r\n\r\n", ["A", "B"]),
      ("\r\n  \r A=1", ["A"]),
      ("A=1\nA=2", ["A"]),
      ("A_1.x-y=1", []),
      ("", []),
    ] as [(String, Set<String>)])
  func readsKeysFromLines(_ text: String, _ expected: Set<String>) {
    #expect(names(text) == expected)
  }

  @Test(arguments: ["'", "\"", "`"])
  func skipsTheLinesInsideAQuotedValueThatSpansLines(_ quote: String) {
    #expect(names("A=\(quote)one\nB=2\n  B2=2\(quote) trailing\nC=3\n") == ["A", "C"])
  }

  @Test func readsOnAfterTheClosingQuoteAtTheNextLine() {
    #expect(names("A=\"x\" B=1\nC=3") == ["A", "C"])
  }

  @Test func doesNotCloseAQuoteOnABackslashBefore() {
    #expect(names("A=\"one \\\" \nB=2\n\" \nC=3") == ["A", "C"])
  }

  @Test func closesOnlyOnTheSameQuote() {
    #expect(names("A=\"it's\nB=2\n\"\nC=3") == ["A", "C"])
  }

  @Test(arguments: ["'", "\"", "`"])
  func treatsAQuoteThatIsNeverClosedAsNoQuote(_ quote: String) {
    #expect(names("A=\(quote)one\nB=2\n") == ["A", "B"])
  }

  @Test func treatsEachUnclosedQuoteAlone() {
    #expect(names("A=\"x\nB='y\nC=`z\nD=1") == ["A", "B", "C", "D"])
  }

  @Test func leavesOutKeysThatAreNotVariableNames() {
    #expect(names("a.b=1\na-b=2\n1A=3\nok=4\n_x=5") == ["ok", "_x"])
  }

  @Test func readsTheFilesOfSeveralDirectories() throws {
    try withTemporaryDirectory { directory in
      let first = directory.appendingPathComponent("first").path
      let second = directory.appendingPathComponent("second").path
      let missing = directory.appendingPathComponent("missing").path
      for path in [first, second] {
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false)
      }
      try Data("A=1\nexport B=2\n".utf8).write(to: URL(fileURLWithPath: first + "/.env"))
      try Data("C=3\n".utf8).write(to: URL(fileURLWithPath: first + "/.env.local"))
      try Data("D: 4\n".utf8).write(to: URL(fileURLWithPath: second + "/.env"))
      try Data("E=5\n".utf8).write(to: URL(fileURLWithPath: second + "/.env.production"))
      #expect(DotenvNames.names(inDirectories: [first, missing, second]) == ["A", "B", "C", "D"])
      #expect(DotenvNames.names(inDirectories: []).isEmpty)
    }
  }

  @Test func readsTheFilesOfTheRepositoryAndOfTheWorkingDirectory() throws {
    try withTemporaryDirectory { directory in
      let root = directory.path
      let sub = root + "/sub"
      try FileManager.default.createDirectory(atPath: sub, withIntermediateDirectories: false)
      try Data("A=1\n".utf8).write(to: URL(fileURLWithPath: root + "/.env"))
      try Data("B=2\n".utf8).write(to: URL(fileURLWithPath: sub + "/.env.local"))
      let repository = Repository(root: root)
      #expect(DotenvNames.names(for: repository, workingDirectory: sub) == ["A", "B"])
      #expect(DotenvNames.names(for: repository, workingDirectory: root) == ["A"])
    }
  }

  @Test func countsAFileThatCannotBeReadAsNamingNothing() throws {
    try withTemporaryDirectory { directory in
      try FileManager.default.createDirectory(
        atPath: directory.path + "/.env", withIntermediateDirectories: false)
      try Data("A=1\n".utf8).write(to: URL(fileURLWithPath: directory.path + "/.env.local"))
      #expect(DotenvNames.names(inDirectories: [directory.path]) == ["A"])
    }
  }
}
