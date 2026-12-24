import Foundation

/// Finds a command in `PATH` as `execvp` does (decision 0004).
public enum ExecutableSearch {
  /// The bytes that a script which names its interpreter begins with.
  private static let interpreterMark = Array("#!".utf8)
  /// How many bytes of a script macOS reads for its first line.
  private static let interpreterLineLimit = 512
  /// The bytes that end that line: a line feed, and `#`, which begins a comment there.
  private static let interpreterLineEnds: [UInt8] = [UInt8(ascii: "\n"), UInt8(ascii: "#")]
  /// The bytes that part one word of that line from the next.
  private static let blanks: [UInt8] = [UInt8(ascii: " "), UInt8(ascii: "\t")]
  /// The name of the program that finds in `PATH` the interpreter that it is given.
  private static let environmentCommand = Array("env".utf8)
  /// What the name of a shell ends in.
  private static let shellSuffix = Array("sh".utf8)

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

  /// Whether the file at `path`, found as the command `name`, may be a shim, which hands the command on, rather than
  /// the program itself.
  ///
  /// A script, which begins with `#!`, may when a shell runs it, wherever links lead to it. The shims of pyenv, rbenv,
  /// asdf and their like are shell scripts, while `npm`, `poetry`, `bundle` and `aws` are scripts for node, Python and
  /// Ruby. Those are the commands themselves, among the ones that people wrap most, and whole builds run inside them.
  ///
  /// A program may when its links lead to a file of another name, as those of one program that stands for many
  /// commands do. In lower case, neither of two such names is a part of the other, so that `python3` linked to
  /// `python3.13`, and `make` linked to `gmake`, are the program itself.
  public static func mayBeShim(_ path: String, named name: String) -> Bool {
    if let line = interpreterLine(of: path) { return namesShell(line) }
    guard let resolved = Paths.resolved(path) else { return false }
    let target = (resolved as NSString).lastPathComponent.lowercased()
    let command = name.lowercased()
    return target.range(of: command) == nil && command.range(of: target) == nil
  }

  /// Whether `line`, what the first line of a script holds after `#!`, names a shell: the name of its interpreter, or
  /// of the one that it has `env` find, ends in `sh`. The options and assignments that `env` is given name no
  /// interpreter.
  private static func namesShell(_ line: ArraySlice<UInt8>) -> Bool {
    let words = line.split(whereSeparator: { blanks.contains($0) })
    guard let first = words.first else { return false }
    var interpreter = lastPart(of: first)
    if interpreter.elementsEqual(environmentCommand) {
      let named = words.dropFirst().first { $0.first != UInt8(ascii: "-") && !$0.contains(UInt8(ascii: "=")) }
      guard let named else { return false }
      interpreter = lastPart(of: named)
    }
    return interpreter.suffix(shellSuffix.count).elementsEqual(shellSuffix)
  }

  /// What follows the last `/` of `word`, a path.
  private static func lastPart(of word: ArraySlice<UInt8>) -> ArraySlice<UInt8> {
    word.split(separator: UInt8(ascii: "/"), omittingEmptySubsequences: false).last ?? []
  }

  /// What the first line of the script at `path` holds after `#!`; nil when the file is no script or cannot be read.
  /// It is empty when the line does not end within what macOS reads of it, which then does not run the script.
  private static func interpreterLine(of path: String) -> ArraySlice<UInt8>? {
    // `O_NONBLOCK` keeps `open` from waiting on a FIFO, and changes nothing for a regular file.
    let descriptor = open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK)
    guard descriptor >= 0 else { return nil }
    defer { close(descriptor) }
    var start = [UInt8](repeating: 0, count: interpreterLineLimit)
    let count = start.withUnsafeMutableBytes { read(descriptor, $0.baseAddress, $0.count) }
    let bytes = start.prefix(max(count, 0))
    guard bytes.starts(with: interpreterMark) else { return nil }
    let afterMark = bytes.dropFirst(interpreterMark.count)
    guard let end = afterMark.firstIndex(where: { interpreterLineEnds.contains($0) }) else { return [] }
    return afterMark[..<end]
  }

  /// Whether `candidate`, after links, is a regular file that this process may execute.
  private static func isExecutableFile(_ candidate: String) -> Bool {
    var status = stat()
    return stat(candidate, &status) == 0 && status.st_mode & S_IFMT == S_IFREG && access(candidate, X_OK) == 0
  }
}
