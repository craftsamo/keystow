import Foundation

/// The repository that lists a directory as one of its linked git worktrees (decision 0004).
public struct LinkedWorktree: Equatable, Sendable {
  /// The name of the entry that marks a root: a file in a linked worktree, and the name of the git directory that a
  /// linked worktree's repository lies in. A bare repository, or a git directory that lies apart from its main
  /// worktree, is not named so, and its worktrees are roots of their own.
  private static let marker = ".git"

  /// What the root's `.git` file says before the path of the worktree's entry.
  private static let entryPrefix = "gitdir: "

  /// The name of the directory of a git directory that holds the entries of its linked worktrees.
  private static let entriesName = "worktrees"

  /// The files of an entry: the one that leads to the repository's git directory, and the one that names the worktree's
  /// `.git` file back.
  private static let commonDirectoryFile = "commondir"
  private static let backFile = "gitdir"

  /// The largest of the three files that is read, in bytes. Git writes a path to each, so a file beyond this is no
  /// worktree's.
  private static let readLimit = 4096

  /// The bytes that end a line, which git drops from the end of what it reads from these files.
  private static let lineEndings = [UInt8(ascii: "\n"), UInt8(ascii: "\r")]

  /// The repository's directory with every link resolved: the main worktree, which holds the repository's git
  /// directory, named `.git`.
  public let repository: String

  /// The linked worktree at `root`, a directory that holds `.git`; nil unless the three files that git writes for a
  /// linked worktree show that its repository lists `root`. It never throws and runs no git.
  public static func find(at root: String) -> LinkedWorktree? {
    let gitFile = path(root, marker)
    guard isRegularFile(gitFile), let pointer = text(of: gitFile), pointer.hasPrefix(entryPrefix),
      pointer.utf8.count > entryPrefix.utf8.count, let resolvedRoot = Paths.resolved(root),
      let entry = Paths.resolved(absolute(String(pointer.dropFirst(entryPrefix.count)), from: root)),
      name(of: parent(of: entry)) == entriesName
    else { return nil }

    let gitDirectory = parent(of: parent(of: entry))
    guard name(of: gitDirectory) == marker, let common = text(of: path(entry, commonDirectoryFile)),
      Paths.resolved(absolute(common, from: entry)) == gitDirectory,
      let back = text(of: path(entry, backFile)),
      let directory = directory(ofGitFile: absolute(back, from: entry)),
      Paths.resolved(directory) == resolvedRoot
    else { return nil }
    return LinkedWorktree(repository: parent(of: gitDirectory))
  }

  /// `name` in `directory`.
  private static func path(_ directory: String, _ name: String) -> String {
    directory == "/" ? "/" + name : directory + "/" + name
  }

  /// `path` as written when it is absolute, and otherwise taken from `base`.
  private static func absolute(_ path: String, from base: String) -> String {
    path.hasPrefix("/") ? path : self.path(base, path)
  }

  private static func parent(of path: String) -> String {
    (path as NSString).deletingLastPathComponent
  }

  private static func name(of path: String) -> String {
    (path as NSString).lastPathComponent
  }

  /// The directory of the `.git` file at `path`; nil when the path does not end in `/.git`.
  private static func directory(ofGitFile path: String) -> String? {
    let suffix = "/" + marker
    guard path.hasSuffix(suffix) else { return nil }
    let directory = String(path.dropLast(suffix.count))
    return directory.isEmpty ? "/" : directory
  }

  /// Whether `path` is a regular file and no link.
  private static func isRegularFile(_ path: String) -> Bool {
    var status = stat()
    return lstat(path, &status) == 0 && status.st_mode & S_IFMT == S_IFREG
  }

  /// The text of the file at `path` without the line endings at its end; nil when it is no regular file, is a link,
  /// is too large, is not UTF-8, holds a NUL byte or holds nothing.
  private static func text(of path: String) -> String? {
    guard var bytes = try? FileContents.read(path, maximumSize: readLimit, followsLinks: false) else { return nil }
    while let last = bytes.last, lineEndings.contains(last) { bytes.removeLast() }
    guard !bytes.isEmpty, !bytes.contains(0) else { return nil }
    return String(validating: bytes, as: UTF8.self)
  }
}
