import Foundation

/// Finds a command in `PATH` as `execvp` does (decision 0004).
public enum ExecutableSearch {
  /// The first file named `name` that `path`, a value of `PATH`, finds and that `accepts` takes: for each directory
  /// in order, `directory/name` when, after links, it is a regular file that this process may execute. An empty
  /// entry is the working directory, and gives `./name`.
  public static func first(
    named name: String, inPath path: String, where accepts: (String) -> Bool = { _ in true }
  ) -> String? {
    guard !name.isEmpty, !name.contains("/") else { return nil }
    for entry in path.split(separator: ":", omittingEmptySubsequences: false) {
      let directory = entry.isEmpty ? "." : String(entry)
      let candidate = directory.hasSuffix("/") ? directory + name : "\(directory)/\(name)"
      guard isExecutableFile(candidate), accepts(candidate) else { continue }
      return candidate
    }
    return nil
  }

  /// The file that the command `command` names, as `execvp` finds one. With a `/` in it, `command` is a path, taken
  /// from `workingDirectory` when it is relative, and the file is whatever lies there. Without one, it is the first
  /// file of that name that `path`, a value of `PATH`, finds. `nil` when there is none. An empty `workingDirectory`
  /// is none, as ``absolute(_:from:)`` has it.
  public static func file(for command: String, inPath path: String, from workingDirectory: String) -> String? {
    guard command.contains("/") else {
      return first(named: command, inPath: absolute(path, from: workingDirectory))
    }
    guard command.hasPrefix("/") || !workingDirectory.isEmpty else { return nil }
    let base = workingDirectory.hasSuffix("/") ? workingDirectory : workingDirectory + "/"
    let file = command.hasPrefix("/") ? command : base + command
    return FileManager.default.fileExists(atPath: file) ? file : nil
  }

  /// `path`, a value of `PATH`, with each relative entry, and each empty one, put after `workingDirectory`, so that a
  /// search does not depend on the process's own working directory. An empty `workingDirectory` is none, as for a
  /// process whose directory was removed: nothing can be found through such an entry then, and it is left out.
  public static func absolute(_ path: String, from workingDirectory: String) -> String {
    let base = workingDirectory.hasSuffix("/") ? String(workingDirectory.dropLast()) : workingDirectory
    return path.split(separator: ":", omittingEmptySubsequences: false).compactMap { (entry: Substring) -> String? in
      if entry.hasPrefix("/") { return String(entry) }
      guard !workingDirectory.isEmpty else { return nil }
      let relative = entry.hasPrefix("./") ? entry.dropFirst(2) : (entry == "." ? "" : entry[...])
      return relative.isEmpty ? base : base + "/" + relative
    }.joined(separator: ":")
  }

  /// Whether `candidate`, after links, is a regular file that this process may execute.
  private static func isExecutableFile(_ candidate: String) -> Bool {
    var status = stat()
    return stat(candidate, &status) == 0 && status.st_mode & S_IFMT == S_IFREG && access(candidate, X_OK) == 0
  }
}
