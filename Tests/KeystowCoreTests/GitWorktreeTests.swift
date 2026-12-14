import Foundation
import KeystowTestSupport
import Testing

@testable import KeystowCore

/// The worktrees that git itself makes, where the Mac has the developer tools. Every directory here is a throwaway
/// one, and git reads no configuration of the user.
@Suite(.enabled(if: ThrowawayGit.toolsAreInstalled)) struct GitWorktreeTests {
  private let text = "[settings]\nA = \"a\"\n"

  private func write(_ text: String, to path: String) throws {
    try Data(text.utf8).write(to: URL(fileURLWithPath: path))
  }

  private func makeWorktree(_ git: ThrowawayGit, of repository: String, relative: Bool = false) throws -> String {
    let worktree = git.base + "/wt"
    try git.run(
      ["-C", repository, "worktree", "add", "--quiet"] + (relative ? ["--relative-paths"] : []) + [
        "-b", "one", worktree,
      ])
    return worktree
  }

  private func checkFindsTheRepository(relative: Bool) throws {
    try withThrowawayGit { git in
      let repository = try git.makeRepository()
      let worktree = try makeWorktree(git, of: repository, relative: relative)
      #expect(try String(contentsOfFile: worktree + "/.git", encoding: .utf8).hasPrefix("gitdir: "))
      #expect(LinkedWorktree.find(at: worktree) == LinkedWorktree(repository: repository))
    }
  }

  @Test func findsTheRepositoryOfAWorktreeThatGitMadeWithAbsolutePaths() throws {
    try checkFindsTheRepository(relative: false)
  }

  @Test(.enabled(if: ThrowawayGit.supportsRelativePaths))
  func findsTheRepositoryOfAWorktreeThatGitMadeWithRelativePaths() throws {
    try checkFindsTheRepository(relative: true)
  }

  @Test func leavesTheWorktreeOfABareRepositoryARootOfItsOwn() throws {
    try withThrowawayGit { git in
      let repository = try git.makeRepository()
      let bare = git.base + "/bare.git"
      try git.run(["clone", "--quiet", "--bare", repository, bare])
      let worktree = git.base + "/bwt"
      try git.run(["-C", bare, "worktree", "add", "--quiet", "-b", "three", worktree])
      try write(text, to: worktree + "/keystow.toml")
      #expect(LinkedWorktree.find(at: worktree) == nil)
      let paths = try #require(Repository(root: worktree).approvalPaths())
      #expect(paths.repository == nil)
      #expect(paths.taken == [worktree + "/keystow.toml"])
    }
  }

  @Test func leavesARepositoryWhoseGitDirectoryLiesApartAndItsWorktreesRootsOfTheirOwn() throws {
    try withThrowawayGit { git in
      let repository = try git.makeRepository(gitDirectory: git.base + "/apart")
      let worktree = git.base + "/wt"
      try git.run(["-C", repository, "worktree", "add", "--quiet", "-b", "one", worktree])
      try write(text, to: repository + "/keystow.toml")
      try write(text, to: worktree + "/keystow.toml")
      #expect(LinkedWorktree.find(at: repository) == nil)
      #expect(LinkedWorktree.find(at: worktree) == nil)

      let allowed = AllowedDeclarations(directory: git.base + "/allowed")
      let main = Repository(root: repository)
      let linked = Repository(root: worktree)
      try allowed.allow(path: main.declarationFile, content: Array(text.utf8))
      #expect(try RepositoryDeclaration.find(in: main, allowed: allowed).declaration != nil)
      #expect(try RepositoryDeclaration.find(in: linked, allowed: allowed) == .notAllowed(file: linked.declarationFile))
    }
  }

  @Test func findsNoRepositoryForTheMainWorktree() throws {
    try withThrowawayGit { git in
      let repository = try git.makeRepository()
      #expect(LinkedWorktree.find(at: repository) == nil)
    }
  }

  @Test func allowsInAWorktreeWhatIsAllowedInTheMainWorktree() throws {
    try withThrowawayGit { git in
      let repository = try git.makeRepository()
      let worktree = try makeWorktree(git, of: repository)
      try write(text, to: repository + "/keystow.toml")
      try write(text, to: worktree + "/keystow.toml")
      let allowed = AllowedDeclarations(directory: git.base + "/allowed")
      let main = Repository(root: repository)
      let linked = Repository(root: worktree)
      #expect(try RepositoryDeclaration.find(in: linked, allowed: allowed) == .notAllowed(file: linked.declarationFile))

      try allowed.allow(path: main.declarationFile, content: Array(text.utf8))
      #expect(try RepositoryDeclaration.find(in: linked, allowed: allowed).declaration != nil)
    }
  }

  @Test func doesNotAllowInADirectoryThatOnlyNamesTheEntryOfAWorktree() throws {
    try withThrowawayGit { git in
      let repository = try git.makeRepository()
      _ = try makeWorktree(git, of: repository)
      let forged = git.base + "/forged"
      try FileManager.default.createDirectory(atPath: forged, withIntermediateDirectories: true)
      try write("gitdir: \(repository)/.git/worktrees/wt\n", to: forged + "/.git")
      try write(text, to: repository + "/keystow.toml")
      try write(text, to: forged + "/keystow.toml")
      let allowed = AllowedDeclarations(directory: git.base + "/allowed")
      try allowed.allow(path: Repository(root: repository).declarationFile, content: Array(text.utf8))

      #expect(try git.run(["-C", forged, "rev-parse", "--show-toplevel"]).hasPrefix(forged))
      #expect(LinkedWorktree.find(at: forged) == nil)
      let linked = Repository(root: forged)
      #expect(try RepositoryDeclaration.find(in: linked, allowed: allowed) == .notAllowed(file: linked.declarationFile))
    }
  }
}
