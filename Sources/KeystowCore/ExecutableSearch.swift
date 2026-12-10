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

  /// Whether `candidate`, after links, is a regular file that this process may execute.
  private static func isExecutableFile(_ candidate: String) -> Bool {
    var status = stat()
    return stat(candidate, &status) == 0 && status.st_mode & S_IFMT == S_IFREG && access(candidate, X_OK) == 0
  }
}
