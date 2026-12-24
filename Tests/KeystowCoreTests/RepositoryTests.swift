import Foundation
import KeystowTestSupport
import Testing

@testable import KeystowCore

@Suite struct RepositoryTests {
  private func make(_ directory: URL, _ relative: String, file: Bool = false) throws {
    let url = directory.appendingPathComponent(relative)
    if file {
      try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Data("gitdir: elsewhere\n".utf8).write(to: url)
    } else {
      try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
  }

  @Test func findsFromTheRootAndFromBelow() throws {
    try withTemporaryDirectory { directory in
      try make(directory, ".git")
      try make(directory, "a/b")
      let root = directory.path
      #expect(Repository.find(from: root) == Repository(root: root))
      #expect(Repository.find(from: root + "/a/b") == Repository(root: root))
    }
  }

  @Test func aGitFileCounts() throws {
    try withTemporaryDirectory { directory in
      try make(directory, ".git", file: true)
      try make(directory, "sub")
      #expect(Repository.find(from: directory.path + "/sub") == Repository(root: directory.path))
    }
  }

  @Test func theNearestWins() throws {
    try withTemporaryDirectory { directory in
      try make(directory, ".git")
      try make(directory, "inner/.git")
      try make(directory, "inner/deep")
      let inner = directory.path + "/inner"
      #expect(Repository.find(from: inner + "/deep") == Repository(root: inner))
    }
  }

  @Test(arguments: ["\u{200D}", "\u{301}", "\u{FE0F}"])
  func aCombiningCharacterAfterASlashHidesNoDirectory(mark: String) throws {
    try withTemporaryDirectory { directory in
      try make(directory, ".git")
      try make(directory, "inner/.git")
      try make(directory, "inner/\(mark)web/deep")
      let inner = directory.path + "/inner"
      #expect(Repository.find(from: inner + "/" + mark + "web") == Repository(root: inner))
      #expect(Repository.find(from: inner + "/" + mark + "web/deep") == Repository(root: inner))
    }
  }

  @Test func aDirectoryWhoseGitCannotBeLookedUpEndsTheSearch() throws {
    try withTemporaryDirectory { directory in
      try make(directory, ".git")
      let tooLong = String(repeating: "a", count: 300)
      #expect(Repository.find(from: directory.path + "/" + tooLong) == nil)
    }
  }

  @Test func noneGivesNil() throws {
    try withTemporaryDirectory { directory in
      try make(directory, "a")
      let found = Repository.find(from: directory.path + "/a")
      // A repository above the temporary directory is not this test's business; only the one inside is.
      #expect(found == nil || !found!.root.hasPrefix(directory.path))
    }
  }

  @Test func aRelativeOrEmptyPathGivesNil() {
    #expect(Repository.find(from: "relative/path") == nil)
    #expect(Repository.find(from: "") == nil)
  }

  @Test func theRootIsReturnedAsWritten() throws {
    try withTemporaryDirectory { directory in
      try make(directory, ".git")
      let root = directory.path
      #expect(Repository.find(from: root + "/")?.root == root)
    }
  }

  @Test func theDeclarationLiesAtTheRoot() {
    #expect(Repository(root: "/repo").declarationFile == "/repo/keystow.toml")
    #expect(Repository(root: "/").declarationFile == "/keystow.toml")
  }

  @Test func aPlainRootRecordsUnderItsOwnResolvedPath() throws {
    try withTemporaryDirectory { directory in
      try make(directory, ".git")
      try Data("x".utf8).write(to: directory.appendingPathComponent("keystow.toml"))
      let own = try #require(Paths.resolved(directory.path + "/keystow.toml"))
      let paths = Repository(root: directory.path).approvalPaths()
      #expect(paths == ApprovalPaths(declaration: own, repository: nil))
      #expect(paths?.repository == nil)
      #expect(paths?.recorded == own)
      #expect(paths?.taken == [own])
    }
  }

  @Test func aLinkedWorktreeRecordsUnderTheRepositorysPathAndAlsoTakesItsOwn() throws {
    try withTemporaryDirectory { directory in
      let worktree = try HandMadeWorktree.make(in: directory.path)
      try Data("x".utf8).write(to: URL(fileURLWithPath: worktree.root + "/keystow.toml"))
      let paths = try #require(Repository(root: worktree.root).approvalPaths())
      #expect(paths.declaration == worktree.root + "/keystow.toml")
      #expect(paths.repository == worktree.repository)
      #expect(paths.recorded == worktree.repository + "/keystow.toml")
      #expect(paths.taken == [worktree.repository + "/keystow.toml", worktree.root + "/keystow.toml"])
    }
  }

  @Test func theWorktreeOfABareRepositoryRecordsUnderItsOwnPathAlone() throws {
    try withTemporaryDirectory { directory in
      let worktree = try HandMadeWorktree.make(in: directory.path, bare: true)
      try Data("x".utf8).write(to: URL(fileURLWithPath: worktree.root + "/keystow.toml"))
      let paths = try #require(Repository(root: worktree.root).approvalPaths())
      #expect(paths.repository == nil)
      #expect(paths.recorded == worktree.root + "/keystow.toml")
      #expect(paths.taken == [worktree.root + "/keystow.toml"])
    }
  }

  @Test func aDirectoryThatOnlyNamesAnEntryRecordsUnderItsOwnPath() throws {
    try withTemporaryDirectory { directory in
      let worktree = try HandMadeWorktree.make(in: directory.path)
      let forged = worktree.repository + "-forged"
      try FileManager.default.createDirectory(atPath: forged, withIntermediateDirectories: true)
      try worktree.claim(at: forged)
      try Data("x".utf8).write(to: URL(fileURLWithPath: forged + "/keystow.toml"))
      let paths = try #require(Repository(root: forged).approvalPaths())
      #expect(paths.repository == nil)
      #expect(paths.taken == [paths.declaration])
    }
  }

  @Test func aRepositoryAtTheTopOfTheFileSystemRecordsUnderOneSlash() {
    let paths = ApprovalPaths(declaration: "/wt/keystow.toml", repository: "/")
    #expect(paths.recorded == "/keystow.toml")
    #expect(paths.taken == ["/keystow.toml", "/wt/keystow.toml"])
  }

  @Test func aRootWithoutADeclarationHasPathsAndARootThatIsGoneHasNone() throws {
    try withTemporaryDirectory { directory in
      try make(directory, ".git")
      let root = try #require(Paths.resolved(directory.path))
      #expect(Repository(root: directory.path).approvalPaths()?.declaration == root + "/keystow.toml")
      let worktree = try HandMadeWorktree.make(in: directory.path)
      #expect(Repository(root: worktree.root).approvalPaths()?.declaration == worktree.root + "/keystow.toml")
      #expect(Repository(root: directory.path + "/gone").approvalPaths() == nil)
    }
  }

  @Test func aDeclarationThatIsALinkRecordsUnderTheRepositorysOwnPath() throws {
    try withTemporaryDirectory { directory in
      try make(directory, "repo/.git")
      try Data("x".utf8).write(to: directory.appendingPathComponent("elsewhere.toml"))
      let root = try #require(Paths.resolved(directory.path + "/repo"))
      try FileManager.default.createSymbolicLink(
        atPath: root + "/keystow.toml", withDestinationPath: directory.path + "/elsewhere.toml")
      let paths = try #require(Repository(root: root).approvalPaths())
      #expect(paths.declaration == root + "/keystow.toml")
      #expect(paths.recorded == root + "/keystow.toml")
      #expect(paths.taken == [root + "/keystow.toml"])
    }
  }

  @Test func aDeclarationThatIsALinkInALinkedWorktreeRecordsUnderTheRepositorysPath() throws {
    try withTemporaryDirectory { directory in
      let worktree = try HandMadeWorktree.make(in: directory.path)
      try Data("x".utf8).write(to: directory.appendingPathComponent("elsewhere.toml"))
      try FileManager.default.createSymbolicLink(
        atPath: worktree.root + "/keystow.toml", withDestinationPath: directory.path + "/elsewhere.toml")
      let paths = try #require(Repository(root: worktree.root).approvalPaths())
      #expect(paths.declaration == worktree.root + "/keystow.toml")
      #expect(paths.recorded == worktree.repository + "/keystow.toml")
      #expect(paths.taken == [worktree.repository + "/keystow.toml", worktree.root + "/keystow.toml"])
    }
  }

  @Test func resolvedFollowsALink() throws {
    try withTemporaryDirectory { directory in
      try make(directory, "target")
      let link = directory.appendingPathComponent("link").path
      try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: directory.path + "/target")
      let target = Paths.resolved(directory.path + "/target")
      #expect(target != nil)
      #expect(Paths.resolved(link) == target)
    }
  }

  @Test func resolvedGivesNilForNothing() throws {
    try withTemporaryDirectory { directory in
      #expect(Paths.resolved(directory.path + "/missing") == nil)
    }
  }

  @Test func aLinkIsALinkWhereverItLeads() throws {
    try withTemporaryDirectory { directory in
      try make(directory, "target", file: true)
      let manager = FileManager.default
      try manager.createSymbolicLink(atPath: directory.path + "/link", withDestinationPath: directory.path + "/target")
      try manager.createSymbolicLink(
        atPath: directory.path + "/dangling", withDestinationPath: directory.path + "/none")
      #expect(Paths.isLink(directory.path + "/link"))
      #expect(Paths.isLink(directory.path + "/dangling"))
    }
  }

  @Test func nothingButALinkIsALink() throws {
    try withTemporaryDirectory { directory in
      try make(directory, "file", file: true)
      try make(directory, "folder")
      #expect(!Paths.isLink(directory.path + "/file"))
      #expect(!Paths.isLink(directory.path + "/folder"))
      #expect(!Paths.isLink(directory.path + "/missing"))
    }
  }

  @Test func createsADirectoryAndItsParentsForItsUserAlone() throws {
    try withTemporaryDirectory { directory throws in
      let made = directory.path + "/a/b/c"
      #expect(Paths.createDirectories(made))
      #expect(Paths.createDirectories(made))
      for path in [made, directory.path + "/a"] {
        let mode = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
        #expect(mode == 0o700)
      }
      try Data().write(to: URL(fileURLWithPath: directory.path + "/file"))
      #expect(!Paths.createDirectories(directory.path + "/file"))
      #expect(!Paths.createDirectories(directory.path + "/file/below"))
    }
  }
}
