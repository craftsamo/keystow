import Foundation
import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowCLI

@Suite struct AllowTests {
  private let example = """
    folders = ["acme/web/"]
    required = ["DATABASE_URL"]

    [secrets]
    GITHUB_TOKEN = "acme/GITHUB_TOKEN"
    DATABASE_URL = "acme/dev/DATABASE_URL"

    [settings]
    LOG_LEVEL = "debug"

    [variants.production.secrets]
    DATABASE_URL = "acme/prod/DATABASE_URL"
    """

  /// A repository named `name` under `base`, with `declaration` as its `keystow.toml` when given. `.git` is a file
  /// when `linked`. Returns the root's path.
  @discardableResult
  private func makeRepository(
    _ base: URL, _ name: String = "repo", declaration: String? = nil, linked: Bool = false
  ) throws -> String {
    let root = base.appendingPathComponent(name)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let git = root.appendingPathComponent(".git")
    if linked {
      try Data("gitdir: elsewhere\n".utf8).write(to: git)
    } else {
      try FileManager.default.createDirectory(at: git, withIntermediateDirectories: true)
    }
    if let declaration { try Data(declaration.utf8).write(to: root.appendingPathComponent("keystow.toml")) }
    return root.path
  }

  private func allow(_ home: URL, from directory: String, environment: [String: String] = [:]) -> Run {
    runFinding(
      ["allow"], environment: ["HOME": home.path].merging(environment) { $1 }, home: home.path,
      workingDirectory: directory)
  }

  private func records(_ home: URL, data: String? = nil) -> AllowedDeclarations {
    AllowedDeclarations(directory: (data ?? home.path + "/.local/share") + "/keystow/allowed")
  }

  private func isAllowed(_ records: AllowedDeclarations, _ root: String, _ text: String) -> Bool {
    records.isAllowed(path: Paths.resolved(root + "/keystow.toml")!, content: Array(text.utf8))
  }

  @Test func outsideARepositoryOrWithoutADeclaration() throws {
    try withTemporaryDirectory { home throws in
      let outside = home.appendingPathComponent("plain")
      try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
      // A repository above the temporary directory would make this one fail for the wrong reason.
      if Repository.find(from: outside.path) == nil {
        let result = allow(home, from: outside.path)
        #expect(result.code == 4)
        #expect(result.output.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: home.path + "/.local/share/keystow/allowed"))
      }
      let root = try makeRepository(home)
      #expect(allow(home, from: root).code == 4)
    }
  }

  @Test func aDeclarationThatBreaksARule() throws {
    try withTemporaryDirectory { home throws in
      let root = try makeRepository(home, declaration: "folders = []\nnope = 1\n")
      let result = allow(home, from: root)
      #expect(result.code == 1)
      #expect(result.error.contains("keystow.toml") && result.error.contains("line 2"))
      #expect(!FileManager.default.fileExists(atPath: home.path + "/.local/share/keystow/allowed"))
    }
  }

  @Test func refusedWhileNoRevealIsSet() throws {
    try withTemporaryDirectory { home throws in
      let root = try makeRepository(home, declaration: example)
      let refused = allow(home, from: root, environment: ["KEYSTOW_NO_REVEAL": "1"])
      #expect(refused.code == 8)
      #expect(!FileManager.default.fileExists(atPath: home.path + "/.local/share/keystow/allowed"))
      #expect(allow(home, from: root, environment: ["KEYSTOW_NO_REVEAL": ""]).code == 0)
    }
  }

  @Test func allowsAGoodDeclaration() throws {
    try withTemporaryDirectory { home throws in
      let root = try makeRepository(home, declaration: example)
      let result = allow(home, from: root)
      let file = root + "/keystow.toml"
      let declaration = try Declaration.parse(Array(example.utf8), file: file)
      let lines = AllowCommand.describe(declaration, file: file) + ["keystow: allowed \(Paths.resolved(file)!)"]
      #expect(result.code == 0)
      #expect(result.output.isEmpty)
      #expect(result.error == lines.map { $0 + "\n" }.joined())
      #expect(isAllowed(records(home), root, example))
    }
  }

  @Test func neverShowsADirectorysNameAsItIsWritten() throws {
    try withTemporaryDirectory { home throws in
      let root = try makeRepository(home, "re\u{1B}[2Kpo", declaration: example)
      let allowed = allow(home, from: root)
      #expect(allowed.code == 0)
      #expect(allowed.error.contains("re\\u{1B}[2Kpo/keystow.toml maps:"))
      try FileManager.default.removeItem(atPath: root + "/keystow.toml")
      let missing = allow(home, from: root)
      #expect(missing.code == 4)
      for result in [allowed, missing] { #expect(!result.error.unicodeScalars.contains("\u{1B}")) }
    }
  }

  @Test(arguments: [false, true])
  func allowsFromBelowAndInALinkedWorktree(linked: Bool) throws {
    try withTemporaryDirectory { home throws in
      let root = try makeRepository(home, declaration: example, linked: linked)
      let below = root + "/a/b"
      try FileManager.default.createDirectory(atPath: below, withIntermediateDirectories: true)
      #expect(allow(home, from: below).code == 0)
      #expect(isAllowed(records(home), root, example))
    }
  }

  @Test func allowingTwiceAndAfterAChange() throws {
    try withTemporaryDirectory { home throws in
      let root = try makeRepository(home, declaration: example)
      #expect(allow(home, from: root).code == 0)
      #expect(allow(home, from: root).code == 0)
      let changed = example + "\n[settings]\nOTHER = \"x\"\n"
      try Data("folders = []\n".utf8).write(to: URL(fileURLWithPath: root + "/keystow.toml"))
      #expect(allow(home, from: root).code == 0)
      #expect(isAllowed(records(home), root, example))
      #expect(isAllowed(records(home), root, "folders = []\n"))
      #expect(!isAllowed(records(home), root, changed))
    }
  }

  @Test func theNextAllowPrunesTheRecordsOfRepositoriesThatAreGone() throws {
    try withTemporaryDirectory { home throws in
      let first = try makeRepository(home, "first", declaration: example)
      let second = try makeRepository(home, "second", declaration: example)
      #expect(allow(home, from: first).code == 0)
      let gone = Paths.resolved(first + "/keystow.toml")!
      try FileManager.default.removeItem(atPath: first)
      #expect(allow(home, from: second).code == 0)
      #expect(!records(home).isAllowed(path: gone, content: Array(example.utf8)))
      #expect(isAllowed(records(home), second, example))
    }
  }

  @Test func theNextAllowKeepsTheRecordOfADeclarationThatWasDeleted() throws {
    try withTemporaryDirectory { home throws in
      let first = try makeRepository(home, "first", declaration: example)
      let second = try makeRepository(home, "second", declaration: example)
      #expect(allow(home, from: first).code == 0)
      let deleted = Paths.resolved(first + "/keystow.toml")!
      try FileManager.default.removeItem(atPath: deleted)
      #expect(allow(home, from: second).code == 0)
      #expect(records(home).isAllowed(path: deleted, content: Array(example.utf8)))
    }
  }

  @Test func inALinkedWorktreeRecordsUnderTheRepositorysPathAndSaysWhere() throws {
    try withTemporaryDirectory { home throws in
      let worktree = try HandMadeWorktree.make(in: home.path)
      let file = worktree.root + "/keystow.toml"
      try Data(example.utf8).write(to: URL(fileURLWithPath: file))
      let result = allow(home, from: worktree.root)
      let declaration = try Declaration.parse(Array(example.utf8), file: file)
      let lines =
        AllowCommand.describe(declaration, file: file) + [
          "keystow: allowed \(file) in every worktree of \(worktree.repository)"
        ]
      #expect(result.code == 0)
      #expect(result.output.isEmpty)
      #expect(result.error == lines.map { $0 + "\n" }.joined())
      #expect(records(home).isAllowed(path: worktree.repository + "/keystow.toml", content: Array(example.utf8)))
      #expect(!isAllowed(records(home), worktree.root, example))
    }
  }

  @Test func inALinkedWorktreeNeverShowsADirectorysNameAsItIsWritten() throws {
    try withTemporaryDirectory { home throws in
      let base = home.path + "/ba\u{1B}[2Kse"
      try FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
      let worktree = try HandMadeWorktree.make(in: base)
      try Data(example.utf8).write(to: URL(fileURLWithPath: worktree.root + "/keystow.toml"))
      let result = allow(home, from: worktree.root)
      #expect(result.code == 0)
      #expect(result.error.hasSuffix(" in every worktree of \(DisplayText.escaped(worktree.repository))\n"))
      #expect(result.error.contains("ba\\u{1B}[2Kse/repo\n"))
      #expect(!result.error.unicodeScalars.contains("\u{1B}"))
    }
  }

  @Test func inTheMainWorktreeSaysWhatItSaidBefore() throws {
    try withTemporaryDirectory { home throws in
      let worktree = try HandMadeWorktree.make(in: home.path)
      let file = worktree.repository + "/keystow.toml"
      try Data(example.utf8).write(to: URL(fileURLWithPath: file))
      let result = allow(home, from: worktree.repository)
      #expect(result.code == 0)
      #expect(result.error.hasSuffix("keystow: allowed \(file)\n"))
      #expect(isAllowed(records(home), worktree.repository, example))
    }
  }

  @Test func aDeclarationAllowedInALinkedWorktreeStaysAllowedAfterALaterAllowElsewherePrunes() throws {
    try withTemporaryDirectory { home throws in
      let worktree = try HandMadeWorktree.make(in: home.path)
      try Data(example.utf8).write(to: URL(fileURLWithPath: worktree.root + "/keystow.toml"))
      #expect(allow(home, from: worktree.root).code == 0)
      let other = try makeRepository(home, "other", declaration: example)
      #expect(allow(home, from: other).code == 0)
      #expect(!FileManager.default.fileExists(atPath: worktree.repository + "/keystow.toml"))
      #expect(records(home).isAllowed(path: worktree.repository + "/keystow.toml", content: Array(example.utf8)))
    }
  }

  @Test func theDataDirectoryMovesTheRecords() throws {
    try withTemporaryDirectory { home throws in
      let root = try makeRepository(home, declaration: example)
      let data = home.path + "/elsewhere"
      #expect(allow(home, from: root, environment: ["XDG_DATA_HOME": data]).code == 0)
      #expect(isAllowed(records(home, data: data), root, example))
      #expect(!isAllowed(records(home), root, example))
    }
  }

  @Test func describesTheExample() throws {
    let declaration = try Declaration.parse(Array(example.utf8), file: "/repo/keystow.toml")
    #expect(
      AllowCommand.describe(declaration, file: "/repo/keystow.toml") == [
        "keystow: /repo/keystow.toml maps:",
        "  folder acme/web/",
        "  secret DATABASE_URL: acme/dev/DATABASE_URL",
        "  secret GITHUB_TOKEN: acme/GITHUB_TOKEN",
        "  setting LOG_LEVEL: \"debug\"",
        "  required DATABASE_URL",
        "  variant production:",
        "    secret DATABASE_URL: acme/prod/DATABASE_URL",
      ])
  }

  @Test func describesEdgeCases() throws {
    let file = "/repo/keystow.toml"
    func describe(_ text: String) throws -> [String] {
      AllowCommand.describe(try Declaration.parse(Array(text.utf8), file: file), file: file)
    }
    #expect(try describe("") == ["keystow: /repo/keystow.toml maps nothing"])
    let escaped = try describe("[settings]\nA = \"x\\u001B[2K\\ny\"\n[variants.b]\n[variants.a.settings]\nB = \"1\"\n")
    #expect(
      escaped == [
        "keystow: /repo/keystow.toml maps:", "  setting A: \"x\\u{1B}[2K\\u{A}y\"",
        "  variant a:", "    setting B: \"1\"", "  variant b:",
      ])
    #expect(escaped.allSatisfy { $0.hasPrefix("keystow:") || $0.hasPrefix("  ") })
  }

  @Test(arguments: [["allow", "extra"], ["allow", "--json"]])
  func takesNoArgumentsOrOptions(arguments: [String]) {
    #expect(run(arguments).code == 2)
  }
}
