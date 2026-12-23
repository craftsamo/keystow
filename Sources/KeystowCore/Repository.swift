import Foundation

/// The repository that a command runs in (decision 0004).
public struct Repository: Equatable, Sendable {
  /// The name of the entry that marks a repository's root. It is a directory, or a file in a linked worktree and a
  /// submodule.
  private static let marker = ".git"

  /// The name of a repository's declaration, at its root.
  private static let declarationName = "keystow.toml"

  /// The repository's root: the nearest directory, from the working directory up, that holds `.git`.
  public let root: String

  /// The repository's declaration, `keystow.toml` at its root. The file need not exist.
  public var declarationFile: String {
    root == "/" ? "/\(Self.declarationName)" : "\(root)/\(Self.declarationName)"
  }

  /// The repository that `workingDirectory`, an absolute path, lies in; nil when no directory from it up to `/`
  /// holds `.git`, or when the path is not absolute. Links are not resolved, and the root is returned as written.
  public static func find(from workingDirectory: String) -> Repository? {
    let slash = UInt8(ascii: "/")
    guard workingDirectory.utf8.first == slash else { return nil }
    // The path is taken apart by bytes: a `/` and a combining character after it are one Character to Swift's text,
    // which would hide a directory, and the root in it, from the search.
    var components = workingDirectory.utf8.split(separator: slash, omittingEmptySubsequences: true)
      .map { String(decoding: $0, as: UTF8.self) }
    while true {
      let directory = components.isEmpty ? "/" : "/" + components.joined(separator: "/")
      let entry = directory == "/" ? "/\(marker)" : "\(directory)/\(marker)"
      var status = stat()
      if lstat(entry, &status) == 0 { return Repository(root: directory) }
      // Any other failure leaves it open whether `.git` is there, so a directory above must not be taken for the root.
      let failure = errno
      guard failure == ENOENT || failure == ENOTDIR, !components.isEmpty else { return nil }
      components.removeLast()
    }
  }
}

/// Where the approvals of a repository's declaration are recorded (decision 0004).
public struct ApprovalPaths: Equatable, Sendable {
  /// The declaration's path under the repository's own path: the root with every link resolved, and the declaration's
  /// name. The file itself is not resolved.
  public let declaration: String

  /// The main worktree of the repository that lists the root as a linked worktree; nil when none does.
  public let repository: String?

  /// The path that `keystow allow` records under: the declaration's path in the main worktree when the root is a
  /// linked worktree that its repository lists, and otherwise the declaration's own path.
  public let recorded: String

  /// The paths under which a record is taken, in the order they are looked up. A linked worktree also takes the
  /// declaration's own path, which keystow 0.1.0 recorded under.
  public let taken: [String]

  init(declaration: String, repository: String?) {
    self.declaration = declaration
    self.repository = repository
    recorded = repository.map { Repository(root: $0).declarationFile } ?? declaration
    taken = recorded == declaration ? [recorded] : [recorded, declaration]
  }
}

extension Repository {
  /// The paths for this root's declaration; nil when the root cannot be resolved, as when it is gone. An approval is of
  /// this repository, so a declaration that is a link is recorded under the repository's own path and not under the file
  /// it leads to, which may be another repository's.
  public func approvalPaths() -> ApprovalPaths? {
    guard let resolved = Paths.resolved(root) else { return nil }
    return ApprovalPaths(
      declaration: Repository(root: resolved).declarationFile, repository: LinkedWorktree.find(at: root)?.repository)
  }
}

/// Paths as the file system resolves them, and the directories keystow makes for its own data.
public enum Paths {
  /// The mode of a directory that keystow creates for its own data: for its user alone.
  public static let ownDirectoryMode: mode_t = 0o700

  /// `path` with every link resolved, as `realpath` gives it; nil when nothing is there.
  public static func resolved(_ path: String) -> String? {
    guard let result = realpath(path, nil) else { return nil }
    defer { free(result) }
    return String(cString: result)
  }

  /// Whether a link stands at `path`, as `lstat` finds it: the link itself, wherever it leads and whether or not
  /// anything is there.
  public static func isLink(_ path: String) -> Bool {
    var status = stat()
    return lstat(path, &status) == 0 && status.st_mode & S_IFMT == S_IFLNK
  }

  /// Creates `directory` and the parents that are missing, each with ``ownDirectoryMode``. It is false when one
  /// cannot be created, or when something that is no directory stands where `directory` belongs.
  public static func createDirectories(_ directory: String) -> Bool {
    var current = directory.hasPrefix("/") ? "" : "."
    for component in directory.split(separator: "/", omittingEmptySubsequences: true) {
      current += "/" + component
      if mkdir(current, ownDirectoryMode) != 0 && errno != EEXIST { return false }
    }
    var status = stat()
    return stat(directory, &status) == 0 && status.st_mode & S_IFMT == S_IFDIR
  }
}
