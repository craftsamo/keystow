import Foundation
import KeystowTestSupport
import Testing

@testable import KeystowCore

@Suite struct RepositoryDeclarationTests {
  private let text = "[settings]\nA = \"a\"\n"

  /// Runs `body` with a repository, the file of its declaration, and the records of what is allowed.
  private func inRepository(
    _ body: (Repository, String, AllowedDeclarations) throws -> Void
  ) throws {
    try withTemporaryDirectory { directory throws in
      let root = directory.path + "/repo"
      try FileManager.default.createDirectory(atPath: root + "/.git", withIntermediateDirectories: true)
      let repository = Repository(root: root)
      try body(repository, repository.declarationFile, AllowedDeclarations(directory: directory.path + "/allowed"))
    }
  }

  private func write(_ content: String, to file: String, allowing allowed: AllowedDeclarations? = nil) throws {
    try Data(content.utf8).write(to: URL(fileURLWithPath: file))
    if let allowed, let resolved = Paths.resolved(file) {
      try allowed.allow(path: resolved, content: Array(content.utf8))
    }
  }

  @Test func findsNoDeclarationWhenThereIsNoFile() throws {
    try inRepository { repository, _, allowed in
      let found = try RepositoryDeclaration.find(in: repository, allowed: allowed)
      #expect(found == .absent)
      #expect(found.declaration == nil && found.notice == nil)
    }
  }

  @Test func leavesOutAFileThatCannotBeOpened() throws {
    try inRepository { repository, file, allowed in
      try FileManager.default.createDirectory(atPath: file, withIntermediateDirectories: false)
      let found = try RepositoryDeclaration.find(in: repository, allowed: allowed)
      #expect(found == .unreadable(file: file))
      #expect(found.declaration == nil)
      #expect(found.notice == "\(file) cannot be read, so it is left out")
    }
  }

  @Test func leavesOutADeclarationThatIsNotAllowedAsItStandsWithoutParsingIt() throws {
    try inRepository { repository, file, allowed in
      try write("this is not toml", to: file)
      let found = try RepositoryDeclaration.find(in: repository, allowed: allowed)
      #expect(found == .notAllowed(file: file))
      #expect(found.declaration == nil)
      #expect(found.notice == "\(file) is not allowed, so it is left out; run keystow allow to allow it")

      try write(text, to: file, allowing: allowed)
      try write(text + "B = \"b\"\n", to: file)
      #expect(try RepositoryDeclaration.find(in: repository, allowed: allowed) == .notAllowed(file: file))
    }
  }

  @Test func readsADeclarationThatIsAllowed() throws {
    try inRepository { repository, file, allowed in
      try write(text, to: file, allowing: allowed)
      let found = try RepositoryDeclaration.find(in: repository, allowed: allowed)
      #expect(found == .declared(Declaration(base: Mappings(settings: ["A": "a"]))))
      #expect(found.declaration == Declaration(base: Mappings(settings: ["A": "a"])))
      #expect(found.notice == nil)
    }
  }

  @Test func throwsForAnAllowedDeclarationThatBreaksARule() throws {
    try inRepository { repository, file, allowed in
      try write("[settings]\nA = true\n", to: file, allowing: allowed)
      let error = #expect(throws: KeystowError.self) {
        try RepositoryDeclaration.find(in: repository, allowed: allowed)
      }
      #expect(error?.message == "\(file): line 2: a setting is a value written as a string")
    }
  }

  @Test func writesTheFileInTheNoticesEscaped() {
    let file = "/a\u{1B}b/keystow.toml"
    #expect(RepositoryDeclaration.unreadable(file: file).notice?.hasPrefix("/a\\u{1B}b/keystow.toml cannot") == true)
    #expect(RepositoryDeclaration.notAllowed(file: file).notice?.hasPrefix("/a\\u{1B}b/keystow.toml is not") == true)
  }
}
