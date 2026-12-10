import ArgumentParser
import Foundation
import KeystowCore

/// `keystow link`, a write command: makes and removes the links in keystow's `shims` directory, to match the
/// configuration (decision 0004).
struct LinkCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "link",
    abstract: "Make the links for the commands that the configuration wraps.")

  /// The name of keystow's own executable, which the links point at.
  private static let keystowName = "keystow"

  // The reasons this file gives for a path, and for the directory of the links. Each is a fixed phrase.
  private static let notCreated = "cannot be created"
  private static let notWritten = "cannot be written"
  private static let notRemoved = "cannot be removed"

  // The lines this command writes, after `keystow: `. Each names its link, or command, through ``DisplayText``.
  private static func linked(_ name: String) -> String { "linked \(DisplayText.escaped(name))" }
  private static func removed(_ name: String) -> String { "removed \(DisplayText.escaped(name))" }
  private static func unwritable(_ link: String) -> String { "\(DisplayText.escaped(link)): \(notWritten)" }
  private static func unremovable(_ link: String) -> String { "\(DisplayText.escaped(link)): \(notRemoved)" }
  private static func notALink(_ link: String, name: String) -> String {
    "\(DisplayText.escaped(link)): is not a link, so \(DisplayText.escaped(name)) is not wrapped"
  }
  private static func hiddenWarning(_ names: [String], shims: String) -> String {
    let list = names.map(DisplayText.escaped).joined(separator: ", ")
    return
      "warning: PATH does not find keystow's links first for: \(list); put \(DisplayText.escaped(shims)) before the other directories in PATH"
  }

  func run() throws {
    let context = Context.running
    let configuration = try context.configuration()
    let shims = context.directories.shims
    let path = Self.absolute(context.environment["PATH"] ?? "", from: context.workingDirectory)
    let target = try Self.keystowTarget(path: path, shims: shims)
    guard Paths.createDirectories(shims) else {
      throw KeystowError.ownFileFailed(path: shims, reason: Self.notCreated)
    }

    let names = configuration.commands.keys.sorted(by: Self.byBytes)
    let report = { (line: String) in context.streams.error("keystow: \(line)\n") }
    let linksFailed = Self.makeLinks(names, in: shims, to: target, report: report)
    let removalsFailed = Self.removeLinks(except: Set(names), in: shims, report: report)
    Self.warnOfHidden(names, in: shims, path: path, report: report)
    if linksFailed || removalsFailed { throw ExitCode(1) }
  }

  /// The executable that the links point at: the first `keystow` in `path` that is not a link of keystow's own in
  /// `shims`. A directory that does not exist yet matches nothing.
  private static func keystowTarget(path: String, shims: String) throws -> String {
    let existingShims = Paths.resolved(shims)
    guard
      let target = ExecutableSearch.first(
        named: keystowName, inPath: path, where: { !lies(in: existingShims, $0) })
    else { throw KeystowError.noKeystowInPath }
    return target
  }

  /// Makes the link in `shims` for each of `names` that is missing or points elsewhere. It is true when one could
  /// not be made, or when something that is no link stands in its place.
  private static func makeLinks(
    _ names: [String], in shims: String, to target: String, report: (String) -> Void
  ) -> Bool {
    var failed = false
    for name in names {
      let link = shims + "/" + name
      switch kind(of: link) {
      case .none:
        if symlink(target, link) == 0 {
          report(linked(name))
        } else {
          report(unwritable(link))
          failed = true
        }
      case .link:
        if destination(of: link) == target { continue }
        if unlink(link) == 0, symlink(target, link) == 0 {
          report(linked(name))
        } else {
          report(unwritable(link))
          failed = true
        }
      case .other:
        report(notALink(link, name: name))
        failed = true
      }
    }
    return failed
  }

  /// Removes the links in `shims` that no name in `wrapped` asks for. It is true when one could not be removed.
  private static func removeLinks(except wrapped: Set<String>, in shims: String, report: (String) -> Void) -> Bool {
    var failed = false
    let entries = ((try? FileManager.default.contentsOfDirectory(atPath: shims)) ?? []).sorted(by: byBytes)
    for entry in entries where !wrapped.contains(entry) && kind(of: shims + "/" + entry) == .link {
      let link = shims + "/" + entry
      if unlink(link) == 0 {
        report(removed(entry))
      } else {
        report(unremovable(link))
        failed = true
      }
    }
    return failed
  }

  /// Warns of the names whose link in `shims` is not what `path` finds first.
  private static func warnOfHidden(_ names: [String], in shims: String, path: String, report: (String) -> Void) {
    let resolvedShims = Paths.resolved(shims)
    let hidden = names.filter { name in
      guard kind(of: shims + "/" + name) == .link else { return false }
      guard let found = ExecutableSearch.first(named: name, inPath: path) else { return true }
      return !lies(in: resolvedShims, found)
    }
    if !hidden.isEmpty { report(hiddenWarning(hidden, shims: shims)) }
  }

  /// What stands at a path, as `lstat` finds it.
  private enum Kind { case none, link, other }

  private static func kind(of path: String) -> Kind {
    var status = stat()
    guard lstat(path, &status) == 0 else { return .none }
    return status.st_mode & S_IFMT == S_IFLNK ? .link : .other
  }

  /// Where the link at `path` points, as written.
  private static func destination(of path: String) -> String? {
    var buffer = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
    let count = readlink(path, &buffer, buffer.count - 1)
    guard count >= 0 else { return nil }
    return String(decoding: buffer[..<count].map { UInt8(bitPattern: $0) }, as: UTF8.self)
  }

  /// `path`, a value of `PATH`, with each relative entry, and each empty one, put after `workingDirectory`, so that
  /// the search and the links do not depend on the process's own working directory.
  private static func absolute(_ path: String, from workingDirectory: String) -> String {
    let base = workingDirectory.hasSuffix("/") ? String(workingDirectory.dropLast()) : workingDirectory
    return path.split(separator: ":", omittingEmptySubsequences: false).map { entry in
      if entry.hasPrefix("/") { return String(entry) }
      let relative = entry.hasPrefix("./") ? entry.dropFirst(2) : (entry == "." ? "" : entry[...])
      return relative.isEmpty ? base : base + "/" + relative
    }.joined(separator: ":")
  }

  /// Whether the directory of `candidate` is the shims directory, `resolvedShims` once its links are resolved.
  private static func lies(in resolvedShims: String?, _ candidate: String) -> Bool {
    guard let resolvedShims else { return false }
    return Paths.resolved((candidate as NSString).deletingLastPathComponent) == resolvedShims
  }

  /// Whether `left` comes before `right` by their bytes, the order in which names are listed.
  private static func byBytes(_ left: String, _ right: String) -> Bool {
    left.utf8.lexicographicallyPrecedes(right.utf8)
  }
}
