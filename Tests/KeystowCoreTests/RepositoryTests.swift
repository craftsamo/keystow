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
