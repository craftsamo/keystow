import Foundation
import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowLaunch

/// What a launch in a linked worktree takes of an approval (decision 0004). Every store and every sandbox here is a
/// throwaway one.
@Suite struct LaunchWorktreeTests {
  private let declaration = "[settings]\nFROM_REPO = \"yes\"\n"

  private func decide(_ sandbox: LaunchSandbox, _ store: TestStore, in directory: String) throws -> LaunchDecision {
    try sandbox.configure("[commands.gh]\n", store: store)
    return Launch.decide(sandbox.context("gh", workingDirectory: directory, keeper: store.keeper))
  }

  private func notAllowed(_ file: String) -> [String] {
    ["keystow: \(file) is not allowed, so it is left out; run keystow allow to allow it"]
  }

  @Test func passesWhatTheRepositoryDeclaresInAWorktreeOnceItIsAllowedInTheMainWorktree() throws {
    try withGhSandbox { sandbox, store in
      let worktree = try sandbox.makeLinkedWorktree()
      try sandbox.declare(declaration)
      try sandbox.declare(declaration, in: worktree.root, allowed: false)
      let decision = try decide(sandbox, store, in: worktree.root)
      #expect(decision.additions == ["FROM_REPO": "yes"])
      #expect(decision.messages.isEmpty)
    }
  }

  @Test func passesWhatTheRepositoryDeclaresInEveryWorktreeOnceItIsAllowedInOne() throws {
    try withGhSandbox { sandbox, store in
      let first = try sandbox.makeLinkedWorktree(named: "first")
      let second = try sandbox.makeLinkedWorktree(named: "second")
      try sandbox.allowInEveryWorktree(try sandbox.declare(declaration, in: first.root, allowed: false))
      try sandbox.declare(declaration, in: second.root, allowed: false)
      try sandbox.declare(declaration, allowed: false)
      for directory in [first.root, second.root, sandbox.repo] {
        #expect(try decide(sandbox, store, in: directory).additions == ["FROM_REPO": "yes"])
      }
    }
  }

  @Test func leavesOutADeclarationOfAWorktreeWhoseContentDiffers() throws {
    try withGhSandbox { sandbox, store in
      let worktree = try sandbox.makeLinkedWorktree()
      try sandbox.declare(declaration)
      let file = try sandbox.declare(declaration + "OTHER = \"x\"\n", in: worktree.root, allowed: false)
      let decision = try decide(sandbox, store, in: worktree.root)
      #expect(decision.additions.isEmpty)
      #expect(decision.messages == notAllowed(file))
    }
  }

  @Test func passesNothingInADirectoryThatOnlyClaimsToBeAWorktree() throws {
    try withGhSandbox { sandbox, store in
      let worktree = try sandbox.makeLinkedWorktree()
      try sandbox.declare(declaration)
      let claiming = sandbox.directory + "/claiming"
      try FileManager.default.createDirectory(atPath: claiming, withIntermediateDirectories: true)
      try worktree.claim(at: claiming)
      let file = try sandbox.declare(declaration, in: claiming, allowed: false)
      let decision = try decide(sandbox, store, in: claiming)
      #expect(decision.additions.isEmpty)
      #expect(decision.messages == notAllowed(file))
    }
  }

  @Test func stillTakesARecordUnderAWorktreesOwnPath() throws {
    try withGhSandbox { sandbox, store in
      let worktree = try sandbox.makeLinkedWorktree()
      try sandbox.declare(declaration, in: worktree.root)
      #expect(try decide(sandbox, store, in: worktree.root).additions == ["FROM_REPO": "yes"])
    }
  }
}
