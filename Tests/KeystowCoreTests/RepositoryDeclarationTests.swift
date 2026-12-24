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

  /// The main worktree of a repository and two linked ones made by hand, each with the declaration `text` as it has it
  /// after a checkout, and the records of what is allowed. Nothing is allowed yet.
  private struct Worktrees {
    let main: Repository
    let first: Repository
    let second: Repository
    let allowed: AllowedDeclarations
    let firstEntry: HandMadeWorktree
  }

  private func inWorktrees(_ body: (Worktrees) throws -> Void) throws {
    try withTemporaryDirectory { directory throws in
      let first = try HandMadeWorktree.make(in: directory.path, name: "first")
      let second = try HandMadeWorktree.make(in: directory.path, name: "second")
      for root in [first.repository, first.root, second.root] {
        try Data(text.utf8).write(to: URL(fileURLWithPath: root + "/keystow.toml"))
      }
      try body(
        Worktrees(
          main: Repository(root: first.repository), first: Repository(root: first.root),
          second: Repository(root: second.root),
          allowed: AllowedDeclarations(directory: directory.path + "/allowed"), firstEntry: first))
    }
  }

  private func isDeclared(_ repository: Repository, _ allowed: AllowedDeclarations) throws -> Bool {
    try RepositoryDeclaration.find(in: repository, allowed: allowed).declaration != nil
  }

  @Test func takesADeclarationOfEachWorktreeThatIsAllowedInTheMainWorktree() throws {
    try inWorktrees { worktrees in
      try worktrees.allowed.allow(path: worktrees.main.declarationFile, content: Array(text.utf8))
      #expect(try isDeclared(worktrees.main, worktrees.allowed))
      #expect(try isDeclared(worktrees.first, worktrees.allowed))
      #expect(try isDeclared(worktrees.second, worktrees.allowed))
    }
  }

  @Test func takesADeclarationOfTheMainAndOfEveryOtherWorktreeThatIsAllowedInALinkedOne() throws {
    try inWorktrees { worktrees in
      let recorded = try #require(worktrees.first.approvalPaths()).recorded
      #expect(recorded == worktrees.main.declarationFile)
      try worktrees.allowed.allow(path: recorded, content: Array(text.utf8))
      #expect(try isDeclared(worktrees.first, worktrees.allowed))
      #expect(try isDeclared(worktrees.main, worktrees.allowed))
      #expect(try isDeclared(worktrees.second, worktrees.allowed))
    }
  }

  @Test func leavesOutAChangedDeclarationInEachWorktree() throws {
    try inWorktrees { worktrees in
      try worktrees.allowed.allow(path: worktrees.main.declarationFile, content: Array(text.utf8))
      for repository in [worktrees.main, worktrees.first, worktrees.second] {
        try Data((text + "B = \"b\"\n").utf8).write(to: URL(fileURLWithPath: repository.declarationFile))
        let found = try RepositoryDeclaration.find(in: repository, allowed: worktrees.allowed)
        #expect(found == .notAllowed(file: repository.declarationFile))
      }
    }
  }

  @Test func stillTakesARecordUnderALinkedWorktreesOwnPath() throws {
    try inWorktrees { worktrees in
      let own = try #require(worktrees.first.approvalPaths()).declaration
      try worktrees.allowed.allow(path: own, content: Array(text.utf8))
      #expect(try isDeclared(worktrees.first, worktrees.allowed))
      #expect(try !isDeclared(worktrees.second, worktrees.allowed))
      #expect(try !isDeclared(worktrees.main, worktrees.allowed))
    }
  }

  @Test func takesNoRecordForADirectoryThatOnlyNamesAWorktreesEntry() throws {
    try inWorktrees { worktrees in
      try worktrees.allowed.allow(path: worktrees.main.declarationFile, content: Array(text.utf8))
      let forged = worktrees.main.root + "-forged"
      try FileManager.default.createDirectory(atPath: forged, withIntermediateDirectories: true)
      try worktrees.firstEntry.claim(at: forged)
      let repository = Repository(root: forged)
      try Data(text.utf8).write(to: URL(fileURLWithPath: repository.declarationFile))
      let found = try RepositoryDeclaration.find(in: repository, allowed: worktrees.allowed)
      #expect(found == .notAllowed(file: repository.declarationFile))
    }
  }

  @Test func takesNoRecordUnderTheMainWorktreeForARootThatTheEntryNoLongerNames() throws {
    try inWorktrees { worktrees in
      try worktrees.allowed.allow(path: worktrees.main.declarationFile, content: Array(text.utf8))
      try FileManager.default.removeItem(atPath: worktrees.firstEntry.gitdirFile)
      #expect(try !isDeclared(worktrees.first, worktrees.allowed))
      #expect(try isDeclared(worktrees.second, worktrees.allowed))
    }
  }

  @Test func borrowsNoApprovalOfADeclarationThatIsALinkThroughEntriesAmongTheFilesOfItsTarget() throws {
    try withTemporaryDirectory { directory throws in
      let base = try #require(Paths.resolved(directory.path))
      let (root, worktree) = (base + "/P", base + "/W")
      for path in [root + "/.git", root + "/config/worktrees/x", worktree] {
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
      }
      try Data(text.utf8).write(to: URL(fileURLWithPath: root + "/config/keystow.toml"))
      try FileManager.default.createSymbolicLink(
        atPath: root + "/keystow.toml", withDestinationPath: "config/keystow.toml")
      let allowed = AllowedDeclarations(directory: base + "/allowed")
      let recorded = try #require(Repository(root: root).approvalPaths()).recorded
      #expect(recorded == root + "/keystow.toml")
      try allowed.allow(path: recorded, content: Array(text.utf8))
      #expect(try isDeclared(Repository(root: root), allowed))

      try Data("\(worktree)/.git\n".utf8).write(to: URL(fileURLWithPath: root + "/config/worktrees/x/gitdir"))
      try Data("../..\n".utf8).write(to: URL(fileURLWithPath: root + "/config/worktrees/x/commondir"))
      try Data("gitdir: \(root)/config/worktrees/x\n".utf8).write(to: URL(fileURLWithPath: worktree + "/.git"))
      try Data(text.utf8).write(to: URL(fileURLWithPath: worktree + "/keystow.toml"))

      let borrowing = Repository(root: worktree)
      #expect(LinkedWorktree.find(at: worktree) == nil)
      #expect(
        try RepositoryDeclaration.find(in: borrowing, allowed: allowed) == .notAllowed(file: borrowing.declarationFile))
    }
  }

  @Test func borrowsNoApprovalOfAnotherRepositoryThroughADeclarationThatIsALinkToItsFile() throws {
    try withTemporaryDirectory { directory throws in
      let base = try #require(Paths.resolved(directory.path))
      let (first, second) = (Repository(root: base + "/first"), Repository(root: base + "/second"))
      for repository in [first, second] {
        try FileManager.default.createDirectory(
          atPath: repository.root + "/.git", withIntermediateDirectories: true)
      }
      try write(text, to: first.declarationFile)
      try FileManager.default.createSymbolicLink(
        atPath: second.declarationFile, withDestinationPath: first.declarationFile)
      let allowed = AllowedDeclarations(directory: base + "/allowed")
      let recorded = try #require(first.approvalPaths()).recorded
      try allowed.allow(path: recorded, content: Array(text.utf8))
      #expect(try isDeclared(first, allowed))
      #expect(
        try RepositoryDeclaration.find(in: second, allowed: allowed) == .notAllowed(file: second.declarationFile))

      try allowed.allow(path: try #require(second.approvalPaths()).recorded, content: Array(text.utf8))
      #expect(try isDeclared(second, allowed))

      try write(text + "B = \"b\"\n", to: first.declarationFile)
      for repository in [first, second] {
        #expect(
          try RepositoryDeclaration.find(in: repository, allowed: allowed)
            == .notAllowed(file: repository.declarationFile))
      }
    }
  }

  @Test func borrowsNoApprovalOfAnotherRepositoryThroughALinkInALinkedWorktree() throws {
    try withTemporaryDirectory { directory throws in
      let worktree = try HandMadeWorktree.make(in: directory.path)
      let base = try #require(Paths.resolved(directory.path))
      let other = Repository(root: base + "/other")
      try FileManager.default.createDirectory(atPath: other.root + "/.git", withIntermediateDirectories: true)
      try write(text, to: other.declarationFile)
      let linked = Repository(root: worktree.root)
      try FileManager.default.createSymbolicLink(
        atPath: linked.declarationFile, withDestinationPath: other.declarationFile)
      let allowed = AllowedDeclarations(directory: base + "/allowed")
      try allowed.allow(path: try #require(other.approvalPaths()).recorded, content: Array(text.utf8))
      #expect(try isDeclared(other, allowed))
      #expect(
        try RepositoryDeclaration.find(in: linked, allowed: allowed) == .notAllowed(file: linked.declarationFile))
    }
  }

  @Test func writesTheFileInTheNoticesEscaped() {
    let file = "/a\u{1B}b/keystow.toml"
    #expect(RepositoryDeclaration.unreadable(file: file).notice?.hasPrefix("/a\\u{1B}b/keystow.toml cannot") == true)
    #expect(RepositoryDeclaration.notAllowed(file: file).notice?.hasPrefix("/a\\u{1B}b/keystow.toml is not") == true)
  }
}
