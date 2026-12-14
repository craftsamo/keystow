import Foundation
import KeystowTestSupport
import Testing

@testable import KeystowCore

@Suite struct AllowedDeclarationsTests {
  private let content = Array("folders = []\n".utf8)

  private func mode(_ path: String) throws -> Int {
    let attributes = try FileManager.default.attributesOfItem(atPath: path)
    return (attributes[.posixPermissions] as? Int) ?? -1
  }

  @Test func nameHasAKnownAnswer() {
    #expect(
      AllowedDeclarations.recordName(path: "/repo/keystow.toml", content: content)
        == "189d5fadcbf3d6a835f758823cfa1e11954afa7b19379955bcb243f978749ae5")
  }

  @Test func otherPathOrContentGivesAnotherName() {
    let name = AllowedDeclarations.recordName(path: "/repo/keystow.toml", content: content)
    #expect(AllowedDeclarations.recordName(path: "/other/keystow.toml", content: content) != name)
    #expect(AllowedDeclarations.recordName(path: "/repo/keystow.toml", content: Array("folders = []".utf8)) != name)
  }

  @Test func allowedThenAllowed() throws {
    try withTemporaryDirectory { directory in
      let records = AllowedDeclarations(directory: directory.path + "/allowed")
      #expect(!records.isAllowed(path: "/repo/keystow.toml", content: content))
      try records.allow(path: "/repo/keystow.toml", content: content)
      #expect(records.isAllowed(path: "/repo/keystow.toml", content: content))
      #expect(!records.isAllowed(path: "/repo/keystow.toml", content: Array("other\n".utf8)))
      #expect(!records.isAllowed(path: "/elsewhere/keystow.toml", content: content))
    }
  }

  @Test func theRecordHoldsThePathAndModes() throws {
    try withTemporaryDirectory { directory in
      let folder = directory.path + "/a/b"
      let records = AllowedDeclarations(directory: folder)
      try records.allow(path: "/repo/keystow.toml", content: content)
      let record = folder + "/" + AllowedDeclarations.recordName(path: "/repo/keystow.toml", content: content)
      #expect(try String(contentsOfFile: record, encoding: .utf8) == "/repo/keystow.toml\n")
      #expect(try mode(record) == 0o600)
      #expect(try mode(folder) == 0o700)
      #expect(try mode(directory.path + "/a") == 0o700)
    }
  }

  @Test func allowingTwiceLeavesOneFile() throws {
    try withTemporaryDirectory { directory in
      let records = AllowedDeclarations(directory: directory.path + "/allowed")
      try records.allow(path: "/repo/keystow.toml", content: content)
      try records.allow(path: "/repo/keystow.toml", content: content)
      #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path + "/allowed").count == 1)
    }
  }

  @Test func aDirectoryThatCannotBeMadeThrows() throws {
    try withTemporaryDirectory { directory in
      let blocker = directory.path + "/blocker"
      try Data("x".utf8).write(to: URL(fileURLWithPath: blocker))
      let records = AllowedDeclarations(directory: blocker + "/allowed")
      let record = blocker + "/allowed/" + AllowedDeclarations.recordName(path: "/p", content: content)
      #expect(throws: KeystowError.ownFileFailed(path: record, reason: "cannot be written")) {
        try records.allow(path: "/p", content: content)
      }
    }
  }

  @Test func pruneRemovesTheRecordWhoseDirectoryIsGone() throws {
    try withTemporaryDirectory { directory in
      let records = AllowedDeclarations(directory: directory.path + "/allowed")
      let gone = directory.path + "/gone/keystow.toml"
      let kept = directory.path + "/kept.toml"
      try Data("x".utf8).write(to: URL(fileURLWithPath: kept))
      try records.allow(path: gone, content: content)
      try records.allow(path: kept, content: content)
      let other = directory.path + "/allowed/notes.txt"
      try Data("/nowhere\n".utf8).write(to: URL(fileURLWithPath: other))

      #expect(records.prune() == [gone])
      #expect(!records.isAllowed(path: gone, content: content))
      #expect(records.isAllowed(path: kept, content: content))
      #expect(FileManager.default.fileExists(atPath: other))
    }
  }

  @Test func pruneKeepsTheRecordOfADeclarationThatIsGoneWhileItsDirectoryStays() throws {
    try withTemporaryDirectory { directory in
      let records = AllowedDeclarations(directory: directory.path + "/allowed")
      let deleted = directory.path + "/repo/keystow.toml"
      try records.allow(path: deleted, content: content)
      try FileManager.default.createDirectory(atPath: directory.path + "/repo", withIntermediateDirectories: true)

      #expect(records.prune() == [])
      #expect(records.isAllowed(path: deleted, content: content))
    }
  }

  @Test func pruneRemovesTheRecordWhenAFileStandsWhereAParentOfItsDirectoryWas() throws {
    try withTemporaryDirectory { directory in
      let records = AllowedDeclarations(directory: directory.path + "/allowed")
      let below = directory.path + "/parent/repo/keystow.toml"
      try records.allow(path: below, content: content)
      try Data("x".utf8).write(to: URL(fileURLWithPath: directory.path + "/parent"))

      #expect(records.prune() == [below])
    }
  }

  @Test func pruneRemovesTheRecordWhenAFileStandsWhereItsDirectoryWas() throws {
    try withTemporaryDirectory { directory in
      let records = AllowedDeclarations(directory: directory.path + "/allowed")
      let below = directory.path + "/repo/keystow.toml"
      try records.allow(path: below, content: content)
      try Data("x".utf8).write(to: URL(fileURLWithPath: directory.path + "/repo"))

      #expect(records.prune() == [below])
    }
  }

  @Test func pruneRemovesTheRecordWhenALinkToNothingStandsWhereItsDirectoryWas() throws {
    try withTemporaryDirectory { directory in
      let records = AllowedDeclarations(directory: directory.path + "/allowed")
      let below = directory.path + "/repo/keystow.toml"
      try records.allow(path: below, content: content)
      try FileManager.default.createSymbolicLink(
        atPath: directory.path + "/repo", withDestinationPath: directory.path + "/nothing")

      #expect(records.prune() == [below])
    }
  }

  @Test func pruneKeepsTheRecordWhenALinkToADirectoryStandsWhereItsDirectoryWas() throws {
    try withTemporaryDirectory { directory in
      let records = AllowedDeclarations(directory: directory.path + "/allowed")
      let below = directory.path + "/repo/keystow.toml"
      try records.allow(path: below, content: content)
      try FileManager.default.createDirectory(atPath: directory.path + "/moved", withIntermediateDirectories: true)
      try FileManager.default.createSymbolicLink(
        atPath: directory.path + "/repo", withDestinationPath: directory.path + "/moved")

      #expect(records.prune() == [])
      #expect(records.isAllowed(path: below, content: content))
    }
  }

  @Test func pruneKeepsTheRecordOfADeclarationAtTheTopOfTheFileSystem() throws {
    try withTemporaryDirectory { directory in
      let records = AllowedDeclarations(directory: directory.path + "/allowed")
      try records.allow(path: "/keystow.toml", content: content)

      #expect(records.prune() == [])
    }
  }

  @Test func pruneKeepsARecordUnderADirectoryThatHoldsNoDeclaration() throws {
    try withTemporaryDirectory { directory in
      let records = AllowedDeclarations(directory: directory.path + "/allowed")
      let main = directory.path + "/main/keystow.toml"
      try FileManager.default.createDirectory(atPath: directory.path + "/main", withIntermediateDirectories: true)
      try records.allow(path: main, content: content)

      #expect(records.prune() == [])
      #expect(records.isAllowed(path: main, content: content))
    }
  }

  @Test func pruneOfAMissingDirectoryGivesNothing() throws {
    try withTemporaryDirectory { directory in
      #expect(AllowedDeclarations(directory: directory.path + "/missing").prune() == [])
    }
  }
}
