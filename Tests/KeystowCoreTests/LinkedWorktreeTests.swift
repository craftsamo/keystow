import Foundation
import KeystowTestSupport
import Testing

@testable import KeystowCore

/// One of the three files that git writes for a linked worktree.
enum WorktreeFile: CaseIterable {
  case gitFile, gitdirFile, commondirFile
}

/// What can be wrong with such a file.
enum WorktreeFileDefect: CaseIterable {
  case fifo, directory, tooLarge, empty, notUTF8, missing
}

@Suite struct LinkedWorktreeTests {
  /// Runs `body` with a repository and a linked worktree made by hand in a throwaway directory.
  private func withWorktree(
    bare: Bool = false, relative: Bool = false, entries: String = "worktrees",
    _ body: (HandMadeWorktree, String) throws -> Void
  ) throws {
    try withTemporaryDirectory { directory throws in
      let made = try HandMadeWorktree.make(in: directory.path, bare: bare, relative: relative, entries: entries)
      try body(made, directory.path)
    }
  }

  private func write(_ text: String, to path: String) throws {
    try FileManager.default.createDirectory(
      atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try Data(text.utf8).write(to: URL(fileURLWithPath: path))
  }

  private func file(_ file: WorktreeFile, of made: HandMadeWorktree) -> String {
    switch file {
    case .gitFile: made.gitFile
    case .gitdirFile: made.gitdirFile
    case .commondirFile: made.commondirFile
    }
  }

  private func listed(_ repository: String) -> LinkedWorktree {
    LinkedWorktree(repository: repository)
  }

  @Test func findsAWorktreeThatItsRepositoryListsWithAbsolutePaths() throws {
    try withWorktree { made, _ throws in
      #expect(try String(contentsOfFile: made.gitFile, encoding: .utf8) == "gitdir: \(made.entry)\n")
      #expect(LinkedWorktree.find(at: made.root) == listed(made.repository))
    }
  }

  @Test func findsAWorktreeThatItsRepositoryListsWithRelativePaths() throws {
    try withWorktree(relative: true) { made, _ throws in
      #expect(try String(contentsOfFile: made.gitFile, encoding: .utf8) == "gitdir: ../repo/.git/worktrees/wt\n")
      #expect(try String(contentsOfFile: made.gitdirFile, encoding: .utf8) == "../../../../wt/.git\n")
      #expect(LinkedWorktree.find(at: made.root) == listed(made.repository))
    }
  }

  @Test(arguments: [false, true])
  func leavesTheWorktreeOfABareRepositoryARootOfItsOwn(relative: Bool) throws {
    try withWorktree(bare: true, relative: relative) { made, _ in
      #expect(made.repository == made.gitDirectory)
      #expect(LinkedWorktree.find(at: made.root) == nil)
    }
  }

  @Test func findsARootThatIsReachedThroughALink() throws {
    try withWorktree { made, base in
      let link = base + "/link"
      try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: made.root)
      #expect(LinkedWorktree.find(at: link) == listed(made.repository))
    }
  }

  @Test func findsEachWorktreeOfARepository() throws {
    try withWorktree { made, base in
      let second = try HandMadeWorktree.make(in: base, name: "second")
      #expect(second.repository == made.repository)
      #expect(LinkedWorktree.find(at: made.root) == listed(made.repository))
      #expect(LinkedWorktree.find(at: second.root) == listed(made.repository))
    }
  }

  @Test func dropsCarriageReturnsAndLineFeedsAtTheEndOfEachFile() throws {
    try withWorktree { made, _ in
      try write("gitdir: \(made.entry)\r\n", to: made.gitFile)
      try write("\(made.gitFile)\r\n\r\n", to: made.gitdirFile)
      try write("../..\r\n", to: made.commondirFile)
      #expect(LinkedWorktree.find(at: made.root) == listed(made.repository))
    }
  }

  @Test func findsNothingWhereGitIsADirectory() throws {
    try withWorktree { made, _ in
      try FileManager.default.removeItem(atPath: made.gitFile)
      try FileManager.default.createDirectory(atPath: made.gitFile, withIntermediateDirectories: true)
      #expect(LinkedWorktree.find(at: made.root) == nil)
      #expect(LinkedWorktree.find(at: made.repository) == nil)
    }
  }

  @Test func findsNothingWhereThereIsNoGit() throws {
    try withWorktree { made, base in
      try FileManager.default.removeItem(atPath: made.gitFile)
      #expect(LinkedWorktree.find(at: made.root) == nil)
      #expect(LinkedWorktree.find(at: base + "/missing") == nil)
    }
  }

  @Test func doesNotFollowAGitFileThatIsALink() throws {
    try withWorktree { made, base in
      let other = base + "/other"
      try FileManager.default.createDirectory(atPath: other, withIntermediateDirectories: true)
      try FileManager.default.createSymbolicLink(atPath: other + "/.git", withDestinationPath: made.gitFile)
      #expect(LinkedWorktree.find(at: made.root) == listed(made.repository))
      #expect(LinkedWorktree.find(at: other) == nil)
    }
  }

  @Test func findsNothingForADirectoryThatOnlyNamesTheEntryOfAnotherOne() throws {
    try withWorktree { made, base in
      let forged = base + "/forged"
      try FileManager.default.createDirectory(atPath: forged, withIntermediateDirectories: true)
      try made.claim(at: forged)
      #expect(LinkedWorktree.find(at: forged) == nil)
      #expect(LinkedWorktree.find(at: made.root) == listed(made.repository))
    }
  }

  @Test func findsNothingForADirectoryThatNamesTheEntryOfAnotherOneWithRelativePaths() throws {
    try withWorktree(relative: true) { made, base in
      let forged = base + "/forged"
      try FileManager.default.createDirectory(atPath: forged, withIntermediateDirectories: true)
      try made.claim(at: forged, relative: true)
      #expect(LinkedWorktree.find(at: forged) == nil)
    }
  }

  @Test func findsNothingWhenTheEntryIsNotInADirectoryNamedWorktrees() throws {
    try withWorktree(entries: "elsewhere") { made, _ in
      #expect(LinkedWorktree.find(at: made.root) == nil)
    }
  }

  @Test func findsNothingWhenCommondirLeadsToAnotherRepository() throws {
    try withWorktree { made, base in
      try FileManager.default.createDirectory(atPath: base + "/unrelated/.git", withIntermediateDirectories: true)
      try write("../../../unrelated/.git\n", to: made.commondirFile)
      #expect(LinkedWorktree.find(at: made.root) == nil)
    }
  }

  @Test func findsNothingWhenCommondirLeadsToTheEntryItself() throws {
    try withWorktree { made, _ in
      try write(".\n", to: made.commondirFile)
      #expect(LinkedWorktree.find(at: made.root) == nil)
    }
  }

  @Test func leavesASubmoduleARootOfItsOwn() throws {
    try withTemporaryDirectory { directory throws in
      let base = try #require(Paths.resolved(directory.path))
      try FileManager.default.createDirectory(
        atPath: base + "/super/.git/modules/sub", withIntermediateDirectories: true)
      try write("gitdir: ../.git/modules/sub\n", to: base + "/super/sub/.git")
      #expect(LinkedWorktree.find(at: base + "/super/sub") == nil)
    }
  }

  @Test func findsNothingWhenTheEntryNamesSomethingBesideADotGitFile() throws {
    try withWorktree { made, _ in
      try write(made.root + "/other\n", to: made.gitdirFile)
      #expect(LinkedWorktree.find(at: made.root) == nil)
    }
  }

  @Test func findsNothingWhenTheEntryNamesADotGitFileOfAnotherDirectory() throws {
    try withWorktree { made, base in
      try FileManager.default.createDirectory(atPath: base + "/moved", withIntermediateDirectories: true)
      try write(base + "/moved/.git\n", to: made.gitdirFile)
      #expect(LinkedWorktree.find(at: made.root) == nil)
    }
  }

  @Test(arguments: [true, false])
  func findsNothingWhenARootThatHoldsGitHasTheEntriesOfAWorktreeAmongItsOwnFiles(directory: Bool) throws {
    try withTemporaryDirectory { temporary throws in
      let base = try #require(Paths.resolved(temporary.path))
      let (root, worktree) = (base + "/P", base + "/W")
      if directory {
        try FileManager.default.createDirectory(atPath: root + "/.git", withIntermediateDirectories: true)
      } else {
        try write("gitdir: elsewhere\n", to: root + "/.git")
      }
      try write(worktree + "/.git\n", to: root + "/worktrees/x/gitdir")
      try write("../..\n", to: root + "/worktrees/x/commondir")
      try write("gitdir: \(root)/worktrees/x\n", to: worktree + "/.git")
      #expect(LinkedWorktree.find(at: worktree) == nil)
    }
  }

  @Test func findsNothingWhenTheGitDirectoryIsNotNamedDotGit() throws {
    try withTemporaryDirectory { temporary throws in
      let base = try #require(Paths.resolved(temporary.path))
      let (git, worktree) = (base + "/P/git", base + "/W")
      try write(worktree + "/.git\n", to: git + "/worktrees/x/gitdir")
      try write("../..\n", to: git + "/worktrees/x/commondir")
      try write("gitdir: \(git)/worktrees/x\n", to: worktree + "/.git")
      #expect(LinkedWorktree.find(at: worktree) == nil)
    }
  }

  @Test func findsNothingWhenTheGitFileLacksThePrefix() throws {
    try withWorktree { made, _ in
      for text in ["\(made.entry)\n", "gitdir:\(made.entry)\n", "GITDIR: \(made.entry)\n", "gitdir: \n", "gitdir: "] {
        try write(text, to: made.gitFile)
        #expect(LinkedWorktree.find(at: made.root) == nil)
      }
    }
  }

  @Test(arguments: WorktreeFile.allCases)
  func findsNothingWhenAFileHoldsANulByte(which: WorktreeFile) throws {
    try withWorktree { made, _ in
      let path = file(which, of: made)
      try write(try String(contentsOfFile: path, encoding: .utf8) + "\0", to: path)
      #expect(LinkedWorktree.find(at: made.root) == nil)
    }
  }

  @Test(arguments: WorktreeFile.allCases, WorktreeFileDefect.allCases)
  func makesARootOfItsOwnWhenAFileCannotBeRead(which: WorktreeFile, defect: WorktreeFileDefect) throws {
    try withWorktree { made, _ in
      #expect(LinkedWorktree.find(at: made.root) == listed(made.repository))
      let path = file(which, of: made)
      let valid = try String(contentsOfFile: path, encoding: .utf8)
      try FileManager.default.removeItem(atPath: path)
      switch defect {
      case .fifo: #expect(mkfifo(path, 0o600) == 0)
      case .directory: try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false)
      case .tooLarge: try write(valid + String(repeating: "\n", count: 4096), to: path)
      case .empty: try write("", to: path)
      case .notUTF8: try Data([0xFF, 0xFE, 0x0A]).write(to: URL(fileURLWithPath: path))
      case .missing: break
      }
      #expect(LinkedWorktree.find(at: made.root) == nil)
    }
  }

  @Test(arguments: WorktreeFile.allCases)
  func makesARootOfItsOwnWhenAFileIsALinkToAFileWithTheRightContent(which: WorktreeFile) throws {
    try withWorktree { made, base in
      #expect(LinkedWorktree.find(at: made.root) == listed(made.repository))
      let path = file(which, of: made)
      let target = base + "/target"
      try write(try String(contentsOfFile: path, encoding: .utf8), to: target)
      try FileManager.default.removeItem(atPath: path)
      try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: target)
      #expect(LinkedWorktree.find(at: made.root) == nil)
    }
  }

  @Test func readsAFileOfTheLargestSize() throws {
    try withWorktree { made, _ in
      try write("../..\n" + String(repeating: "\n", count: 4096 - "../..\n".utf8.count), to: made.commondirFile)
      #expect(try FileManager.default.attributesOfItem(atPath: made.commondirFile)[.size] as? Int == 4096)
      #expect(LinkedWorktree.find(at: made.root) == listed(made.repository))
    }
  }
}
