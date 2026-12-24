import Foundation
import KeystowCore
import KeystowLaunch
import KeystowTestSupport

/// A file that a sandbox was asked to allow and that is not there.
struct NoSuchFile: Error {}

/// A throwaway directory that stands in for a user's machine: a home with keystow's configuration and data, keystow's
/// own executable, the directory of the links, the directory of the real commands, and a repository.
final class LaunchSandbox {
  private let manager = FileManager.default

  /// The sandbox's directory, which holds the rest.
  let directory: String
  var home: String { directory + "/home" }
  /// The directory of keystow's own executable, an empty file that is never run.
  var prefix: String { directory + "/prefix" }
  /// The directory of the links, one for each wrapped name, that point at keystow's own executable: the `shims`
  /// directory of the home's own data directory, where `keystow link` makes them.
  var shims: String { home + "/.local/share/keystow/shims" }
  /// The directory of the real commands, empty executable files that are never run.
  var bin: String { directory + "/bin" }
  /// The repository, a directory with a `.git`.
  var repo: String { directory + "/repo" }
  /// How often a context asked for the keeper of the store's password.
  var keeperMakes = 0
  /// How often a context asked for the place of the process.
  var placeReads = 0

  init(directory: String) throws {
    self.directory = directory
    for path in [home + "/.config/keystow", home + "/.local/share/keystow", prefix, shims, bin, repo + "/.git"] {
      try manager.createDirectory(atPath: path, withIntermediateDirectories: true)
    }
    manager.createFile(atPath: prefix + "/keystow", contents: Data(), attributes: [.posixPermissions: 0o755])
  }

  /// Makes a linked worktree `name` of ``repo`` by hand, as git writes one, and returns it. Its root lies in the
  /// sandbox's directory, and it holds no declaration.
  func makeLinkedWorktree(named name: String = "wt") throws -> HandMadeWorktree {
    try HandMadeWorktree.make(in: directory, name: name)
  }

  /// Makes the real command `name` in ``bin``, and the link for it in ``shims``.
  func install(_ names: String...) throws {
    for name in names {
      manager.createFile(atPath: bin + "/" + name, contents: Data(), attributes: [.posixPermissions: 0o755])
      try manager.createSymbolicLink(atPath: shims + "/" + name, withDestinationPath: prefix + "/keystow")
    }
  }

  /// Makes a link named `name` in `directory`, which is made when it is missing, that points at keystow's own
  /// executable: a link of another configuration than the home's. The real command in ``bin`` is left as it is.
  func link(_ name: String, in directory: String) throws {
    try manager.createDirectory(atPath: directory, withIntermediateDirectories: true)
    try manager.createSymbolicLink(atPath: directory + "/" + name, withDestinationPath: prefix + "/keystow")
  }

  /// Writes the configuration: `commands` is the text of its `[commands…]` tables, and `store` names the store.
  func configure(_ commands: String, store: TestStore?) throws {
    let storeLine = store.map { "store = \"\($0.path)\"\n" } ?? ""
    try write(storeLine + commands, to: home + "/.config/keystow/config.toml")
  }

  /// Writes the declaration `keystow.toml` in `directory`, and allows it unless `allowed` is false. Returns its path.
  @discardableResult
  func declare(_ text: String, in directory: String? = nil, allowed: Bool = true) throws -> String {
    let file = (directory ?? repo) + "/keystow.toml"
    try write(text, to: file)
    if allowed { try allow(file) }
    return file
  }

  /// Allows the declaration at `file` as it is.
  func allow(_ file: String) throws {
    guard let bytes = try FileContents.read(file), let resolved = Paths.resolved(file) else { throw NoSuchFile() }
    try AllowedDeclarations(directory: home + "/.local/share/keystow/allowed").allow(path: resolved, content: bytes)
  }

  /// Allows the declaration at `file` as it is, under the path that `keystow allow` records under in the repository
  /// that `file` lies in: the repository's own path in a linked worktree.
  func allowInEveryWorktree(_ file: String) throws {
    let root = (file as NSString).deletingLastPathComponent
    guard let bytes = try FileContents.read(file), let recorded = Repository.find(from: root)?.approvalPaths()?.recorded
    else { throw NoSuchFile() }
    try AllowedDeclarations(directory: home + "/.local/share/keystow/allowed").allow(path: recorded, content: bytes)
  }

  /// Writes `text` to `path`, creating its directory.
  func write(_ text: String, to path: String) throws {
    try manager.createDirectory(
      atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try Data(text.utf8).write(to: URL(fileURLWithPath: path))
  }

  /// Writes `text` to `path` as an executable file.
  func writeExecutable(_ text: String, to path: String) throws {
    try write(text, to: path)
    try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
  }

  /// The context of a launch of `name`: `environment` is added to `HOME` and a `PATH` of the links, then the real
  /// commands. The command is called with `arguments` by a process at `place`. The keeper is made from `keeper`; when
  /// it is nil, making it fails.
  func context(
    _ name: String, environment: [String: String] = [:], workingDirectory: String? = nil,
    arguments: [[UInt8]] = [], place: String = launchPlace, knowsItself: Bool = true,
    keeper: (any StorePasswordKeeper)? = nil
  ) -> LaunchContext {
    LaunchContext(
      name: name, environment: Environment(["HOME": home, "PATH": "\(shims):\(bin)"].merging(environment) { $1 }),
      workingDirectory: workingDirectory ?? repo,
      ownExecutable: knowsItself ? Paths.resolved(prefix + "/keystow") : nil,
      place: {
        self.placeReads += 1
        return place
      }, arguments: arguments,
      accountHome: { self.home },
      makeKeeper: {
        self.keeperMakes += 1
        guard let keeper else { throw KeystowError.storeUnavailable(reason: "no keeper here") }
        return keeper
      })
  }
}

/// The value of an item that a test adds; it is plainly fake.
let fakeValue = "not-a-real-value-1"

/// The place that the context of a launch gives its process, unless a test changes it.
let launchPlace = "3"

extension TestStore {
  /// Adds the item `name` holding `text`, with `exposure`.
  func addItem(_ name: String, _ text: String = fakeValue, exposure: Exposure = .inject) throws {
    try open().add(ItemName(name), value: SecretValue(Array(text.utf8)), document: ItemDocument(exposure: exposure))
  }
}

/// Runs `body` with a new sandbox, and removes it when `body` returns or throws.
func withLaunchSandbox<Result>(_ body: (LaunchSandbox) throws -> Result) throws -> Result {
  try withTemporaryDirectory { directory throws in try body(LaunchSandbox(directory: directory.path)) }
}

/// What a launch says of a name that has no entry, after the name.
let notInConfiguration =
  "is not in keystow's configuration, so nothing is passed; run keystow link to remove its link"

/// Runs `body` with a sandbox that wraps `gh`, and a store that its configuration can name.
func withGhSandbox(_ body: (LaunchSandbox, TestStore) throws -> Void) throws {
  try withTestStore { store throws in
    try withLaunchSandbox { sandbox throws in
      try sandbox.install("gh")
      try body(sandbox, store)
    }
  }
}

/// What a decision holds, for tests to compare.
extension LaunchDecision {
  /// The command to run; nil for a refusal.
  var command: String? {
    if case .run(let command, _, _) = self { command } else { nil }
  }

  /// The exit code of a refusal; nil when the command runs.
  var code: Int32? {
    if case .refuse(let code, _) = self { code } else { nil }
  }

  /// The variables added, in order, `KEYSTOW_LAUNCH` and `KEYSTOW_PASSED` included, and `KEYSTOW_STARTED`, which
  /// every command that runs gets, left out.
  private var addedVariables: [Injection.Variable] {
    guard case .run(_, let additions, _) = self else { return [] }
    return additions.filter { $0.name != KeystowVariable.started }
  }

  /// The value of `KEYSTOW_STARTED` as text; nil for a refusal.
  var started: String? {
    guard case .run(_, let additions, _) = self else { return nil }
    let note = additions.first { $0.name == KeystowVariable.started }
    return note.map { String(decoding: $0.value, as: UTF8.self) }
  }

  /// The marks that a launch leaves, which no declaration passes.
  private static let marks = [KeystowVariable.launch, KeystowVariable.passed]

  /// Every variable added but `KEYSTOW_STARTED`, by name, with its value as text, `KEYSTOW_LAUNCH` and
  /// `KEYSTOW_PASSED` included.
  var allAdditions: [String: String] {
    Dictionary(uniqueKeysWithValues: addedVariables.map { ($0.name, String(decoding: $0.value, as: UTF8.self)) })
  }

  /// The names of every variable added but `KEYSTOW_STARTED`, in order, `KEYSTOW_LAUNCH` and `KEYSTOW_PASSED`
  /// included.
  var allAdditionNames: [String] { addedVariables.map(\.name) }

  /// The variables the declarations pass, by name, with their values as text: ``allAdditions`` without the marks
  /// that a launch leaves.
  var additions: [String: String] { allAdditions.filter { !Self.marks.contains($0.key) } }

  /// The names of the variables the declarations pass, in order.
  var additionNames: [String] { allAdditionNames.filter { !Self.marks.contains($0) } }

  /// The lines to write.
  var messages: [String] {
    switch self {
    case .run(_, _, let messages), .refuse(_, let messages): messages
    }
  }
}
