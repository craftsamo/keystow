import Darwin
import Foundation
import KeystowCore

extension Launch {
  /// Runs the launch of `name` in this process: decides, writes what it has to say to standard error, and replaces
  /// the process with the real command, or exits. It never returns.
  public static func run(name: String) -> Never {
    let entries = environmentPointers()
    let context = LaunchContext(
      name: name, environment: Environment(entries: entries.map(bytes)),
      workingDirectory: FileManager.default.currentDirectoryPath, ownExecutable: ownExecutablePath(),
      place: { ProcessPlace.current() }, arguments: launchArguments(),
      accountHome: { FileManager.default.homeDirectoryForCurrentUser.path },
      makeKeeper: { try SecurityToolPasswordKeeper.login() })
    switch decide(context) {
    case .refuse(let code, let messages):
      write(messages)
      exit(code)
    case .run(let command, let additions, let messages):
      write(messages)
      // The process's own entries go on as they are, pointer for pointer, and each addition follows them. Only an
      // addition whose name the environment holds takes the place of entries, and then they are looked through.
      var environment =
        additions.contains { context.environment[$0.name] != nil }
        ? environmentEntries(entries, setting: additions)
        : entries + additions.map { entry(of: $0) }.map(duplicated)
      environment.append(nil)
      _ = execve(command, CommandLine.unsafeArgv, environment)
      write([cannotBeRun(command)])
      exit(cannotRunCode)
    }
  }

  /// Replaces this process with the program at `command`, started with `arguments`, the first of which is the name
  /// that it goes by, as `keystow run` starts one (decision 0006). Its environment is this process's own, entry for
  /// entry, but that each of `variables` stands in place of every entry of its name. It returns only when the
  /// program cannot be run.
  public static func replaceProcess(
    with command: String, arguments: [String], setting variables: [Injection.Variable]
  ) {
    var environment = environmentEntries(environmentPointers(), setting: variables)
    environment.append(nil)
    var argumentVector: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) }
    argumentVector.append(nil)
    _ = execve(command, argumentVector, environment)
  }

  /// `entries`, an environment, but that each of `variables` stands in place of every entry of its name: the other
  /// entries, as they are, then the variables.
  private static func environmentEntries(
    _ entries: [UnsafeMutablePointer<CChar>?], setting variables: [Injection.Variable]
  ) -> [UnsafeMutablePointer<CChar>?] {
    let names = Set(variables.map { Array($0.name.utf8) })
    let kept = entries.filter { !isEntry(bytes($0), ofOneOf: names) }
    return kept + variables.map { entry(of: $0) }.map(duplicated)
  }

  /// Whether `entry`, an entry of the environment, is the entry of one of `names`: it has an `=`, and the bytes before
  /// the first are one of them. An entry with no `=` is no variable's entry, as `getenv` reads it, and goes on as it is.
  static func isEntry(_ entry: [UInt8], ofOneOf names: Set<[UInt8]>) -> Bool {
    guard let separator = entry.firstIndex(of: UInt8(ascii: "=")) else { return false }
    return names.contains(Array(entry[..<separator]))
  }

  /// The bytes of `variable` as an entry of the environment: its name, `=`, its value and a NUL.
  static func entry(of variable: Injection.Variable) -> [UInt8] {
    Array(variable.name.utf8) + [UInt8(ascii: "=")] + variable.value + [0]
  }

  /// This process's environment, read from the entries that `environ` holds, as a launch reads it, so that a
  /// variable is found by the bytes of its name.
  public static func processEnvironment() -> Environment {
    Environment(entries: environmentPointers().map(bytes))
  }

  /// The entries of this process's environment, as `environ` holds them.
  private static func environmentPointers() -> [UnsafeMutablePointer<CChar>?] {
    var entries: [UnsafeMutablePointer<CChar>?] = []
    var cursor = environ
    while let entry = cursor.pointee {
      entries.append(entry)
      cursor += 1
    }
    return entries
  }

  private static func bytes(_ entry: UnsafeMutablePointer<CChar>?) -> [UInt8] {
    entry.map {
      Array(UnsafeBufferPointer(start: UnsafeRawPointer($0).assumingMemoryBound(to: UInt8.self), count: strlen($0)))
    }
      ?? []
  }

  /// A C string of `bytes`, which end in a NUL, that is never freed: the process is about to be replaced.
  private static func duplicated(_ bytes: [UInt8]) -> UnsafeMutablePointer<CChar>? {
    bytes.withUnsafeBufferPointer { buffer in
      buffer.baseAddress!.withMemoryRebound(to: CChar.self, capacity: buffer.count) { strdup($0) }
    }
  }

  /// What this process was started with after its name, each argument as its bytes.
  private static func launchArguments() -> [[UInt8]] {
    (0..<Int(CommandLine.argc)).dropFirst().map { bytes(CommandLine.unsafeArgv[$0]) }
  }

  /// This executable's path with every link resolved; nil when it cannot be found.
  private static func ownExecutablePath() -> String? {
    var size: UInt32 = 0
    _ = _NSGetExecutablePath(nil, &size)
    var buffer = [CChar](repeating: 0, count: Int(size))
    guard _NSGetExecutablePath(&buffer, &size) == 0 else { return nil }
    return Paths.resolved(String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self))
  }

  /// Writes `messages` to standard error, each followed by a line feed, in one write. Messages that cannot be written
  /// are dropped.
  private static func write(_ messages: [String]) {
    guard !messages.isEmpty else { return }
    StandardDescriptors.writeMessage(messages.map { $0 + "\n" }.joined())
  }
}
