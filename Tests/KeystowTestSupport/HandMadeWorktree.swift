import Foundation
import KeystowCore

/// A repository with a linked worktree beside it, made by hand with the files that git writes for one, as
/// `research/worktrees` shows them. No git runs.
public struct HandMadeWorktree {
  /// What stands in the way of making a worktree.
  public struct NotMade: Error {
    public init() {}
  }

  /// The repository's directory: the main worktree, or the directory of a bare repository, whose worktrees no
  /// repository lists as keystow reads it. Every link is resolved.
  public let repository: String

  /// The repository's git directory: `.git` in the main worktree, or the bare repository's directory.
  public let gitDirectory: String

  /// The directory in `gitDirectory` that the repository keeps for the worktree.
  public let entry: String

  /// The linked worktree's root, which holds a `.git` file.
  public let root: String

  /// The `.git` file at the worktree's root.
  public var gitFile: String { root + "/.git" }

  /// The file in the entry that names the worktree's `.git` file.
  public var gitdirFile: String { entry + "/gitdir" }

  /// The file in the entry that leads to the repository's git directory.
  public var commondirFile: String { entry + "/commondir" }

  /// Makes the repository and the worktree `name` under `base`, which exists; another call with the same `base` adds a
  /// worktree to the same repository. `bare` makes a bare repository, `relative` writes the paths as `git worktree add
  /// --relative-paths` does, and `entries` names the directory of the git directory that holds the entries.
  public static func make(
    in base: String, name: String = "wt", bare: Bool = false, relative: Bool = false, entries: String = "worktrees"
  ) throws -> HandMadeWorktree {
    guard let base = Paths.resolved(base) else { throw NotMade() }
    let repository = base + (bare ? "/bare.git" : "/repo")
    let gitDirectory = bare ? repository : repository + "/.git"
    let made = HandMadeWorktree(
      repository: repository, gitDirectory: gitDirectory, entry: "\(gitDirectory)/\(entries)/\(name)",
      root: "\(base)/\(name)")
    try FileManager.default.createDirectory(atPath: made.entry, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(atPath: made.root, withIntermediateDirectories: true)
    try made.claim(at: made.root, relative: relative)
    let backPath = relative ? relativePath(from: made.entry, to: made.gitFile) : made.gitFile
    try Data((backPath + "\n").utf8).write(to: URL(fileURLWithPath: made.gitdirFile))
    try Data("../..\n".utf8).write(to: URL(fileURLWithPath: made.commondirFile))
    return made
  }

  /// Writes the `.git` file of `directory`, which exists, so that it names this worktree's entry. A directory that has
  /// no entry of its own and is made to name this one is what a repository does not list.
  public func claim(at directory: String, relative: Bool = false) throws {
    let entryPath = relative ? Self.relativePath(from: directory, to: entry) : entry
    try Data("gitdir: \(entryPath)\n".utf8).write(to: URL(fileURLWithPath: directory + "/.git"))
  }

  /// The path to `target` from `directory`, both absolute and with every link resolved.
  private static func relativePath(from directory: String, to target: String) -> String {
    let from = directory.split(separator: "/")
    let to = target.split(separator: "/")
    var shared = 0
    while shared < from.count, shared < to.count, from[shared] == to[shared] { shared += 1 }
    return (Array(repeating: "..", count: from.count - shared) + to[shared...].map(String.init)).joined(
      separator: "/")
  }
}
