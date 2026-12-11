import Foundation
import KeystowCore
import Synchronization

/// What a command runs with: the streams it writes to, its environment, its input and its store. ``CLI`` sets it for
/// the command it runs, so tests can give a command a store and streams of their own.
public struct Context: Sendable {
  public var streams: any Streams
  public var environment: [String: String]
  public var input: any InputSource

  /// Whether standard output is a terminal.
  public var outputIsTerminal: Bool

  /// The directory the command runs in, as an absolute path. The repository it lies in is found from it.
  public var workingDirectory: String

  /// Where keystow finds its configuration and keeps its own data.
  public var directories: Directories

  /// keystow's configuration, read when a command first needs it. `help` and `--version` never ask.
  public var configuration: @Sendable () throws -> Configuration

  /// The store's path, which the configuration may move. `check` reports it even when the store cannot be opened.
  public var storePath: @Sendable () throws -> String

  /// Opens the store; nothing is opened until a command calls it.
  public var makeStore: @Sendable () throws -> Store

  /// Opens a URL in the default browser.
  public var openURL: @Sendable (String) throws -> Void

  /// The Mac's keys of the Touch ID tier, and the approval that using them takes: the Secure Enclave and Touch ID,
  /// but for tests. Nothing is asked of them until a command opens a protected value.
  public var macKeys: @Sendable () -> any MacKeys

  /// The work factor that `backup` seals with: ``AgeFile/workFactor``, but for tests, since a debug build takes half a
  /// minute to seal at it.
  public var backupWorkFactor: Int

  public init(
    streams: any Streams, environment: [String: String], input: any InputSource, outputIsTerminal: Bool,
    workingDirectory: String, directories: Directories, configuration: @escaping @Sendable () throws -> Configuration,
    storePath: @escaping @Sendable () throws -> String, makeStore: @escaping @Sendable () throws -> Store,
    openURL: @escaping @Sendable (String) throws -> Void, macKeys: @escaping @Sendable () -> any MacKeys,
    backupWorkFactor: Int = AgeFile.workFactor
  ) {
    self.streams = streams
    self.environment = environment
    self.input = input
    self.outputIsTerminal = outputIsTerminal
    self.workingDirectory = workingDirectory
    self.directories = directories
    self.configuration = configuration
    self.storePath = storePath
    self.makeStore = makeStore
    self.openURL = openURL
    self.macKeys = macKeys
    self.backupWorkFactor = backupWorkFactor
  }

  /// The Touch ID tier of `store`, with the Mac's keys of this context.
  func protection(of store: Store) -> Protection {
    Protection(store: store, keys: macKeys())
  }

  /// `path` as an absolute path: itself when it begins with `/`, and otherwise the working directory joined to it.
  func absolutePath(_ path: String) -> String {
    path.hasPrefix("/") ? path : workingDirectory + "/" + path
  }

  /// Throws the refusal of a reveal command while `KEYSTOW_NO_REVEAL` is set.
  func refuseWhileNotRevealing() throws {
    if KeystowVariable.isSet(KeystowVariable.noReveal, in: environment) {
      throw KeystowError.refused(reason: "values are not revealed while \(KeystowVariable.noReveal) is set")
    }
  }

  /// The context of the command that is running.
  @TaskLocal static var current: Context?

  /// The context of the command that is running; ``CLI/run(_:context:)`` always sets one.
  static var running: Context {
    guard let current else { preconditionFailure("a command ran outside CLI.run") }
    return current
  }

  /// A context that finds keystow's files through `environment`: its directories, its configuration, read once and
  /// only when a command needs it, and the store at the path the configuration gives, or else at its default path.
  /// `accountHome` gives the account's home directory, `keeper` the keeper of the store's password, and `macKeys`
  /// the Mac's keys of the Touch ID tier.
  public static func finding(
    environment: [String: String], accountHome: @escaping @Sendable () -> String, workingDirectory: String,
    streams: any Streams,
    input: any InputSource, outputIsTerminal: Bool,
    keeper: @escaping @Sendable () throws -> any StorePasswordKeeper,
    openURL: @escaping @Sendable (String) throws -> Void, macKeys: @escaping @Sendable () -> any MacKeys
  ) -> Context {
    let directories = Directories(environment: environment, accountHome: accountHome)
    let remembered = ReadOnce { try Configuration.read(directories) }
    let configuration: @Sendable () throws -> Configuration = { try remembered.value() }
    let storePath: @Sendable () throws -> String = { try configuration().store ?? directories.defaultStorePath }
    return Context(
      streams: streams, environment: environment, input: input, outputIsTerminal: outputIsTerminal,
      workingDirectory: workingDirectory, directories: directories, configuration: configuration, storePath: storePath,
      makeStore: { try Store(path: storePath(), keeper: keeper()) }, openURL: openURL, macKeys: macKeys)
  }

  /// The context of the `keystow` process: its own streams, environment and terminal, the configuration and the store
  /// it names, whose password the login keychain keeps, macOS's `open` command for URLs, and the Mac's Secure
  /// Enclave and Touch ID.
  public static func standard() -> Context {
    finding(
      environment: ProcessInfo.processInfo.environment,
      accountHome: { FileManager.default.homeDirectoryForCurrentUser.path },
      workingDirectory: FileManager.default.currentDirectoryPath, streams: StandardStreams(),
      input: StandardInput(), outputIsTerminal: isatty(STDOUT_FILENO) == 1,
      keeper: { try SecurityToolPasswordKeeper.login() }, openURL: openInBrowser, macKeys: { SecureEnclaveKeys() })
  }

  /// The arguments of macOS's `open` for `url`. `-u` opens it as a URL even when a file at the same relative path
  /// exists, so a file a repository holds can never start in its place.
  static func openArguments(_ url: String) -> [String] {
    ["-u", url]
  }

  /// Opens `url`, which a field holds and so is no secret, with macOS's `open` command, from the root directory.
  private static func openInBrowser(_ url: String) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    process.arguments = openArguments(url)
    process.currentDirectoryURL = URL(fileURLWithPath: "/")
    do {
      try process.run()
    } catch {
      throw KeystowError.openFailed
    }
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw KeystowError.openFailed }
  }
}

/// The configuration, read on the first call that succeeds and kept afterwards. A failure is not kept.
private final class ReadOnce: Sendable {
  private let read: @Sendable () throws -> Configuration
  private let kept = Mutex<Configuration?>(nil)

  init(_ read: @escaping @Sendable () throws -> Configuration) {
    self.read = read
  }

  func value() throws -> Configuration {
    if let configuration = kept.withLock({ $0 }) { return configuration }
    let configuration = try read()
    return kept.withLock { kept in
      if let existing = kept { return existing }
      kept = configuration
      return configuration
    }
  }
}

/// Where a command reads a value: standard input, or a prompt on the terminal.
public protocol InputSource: AnyObject, Sendable {
  /// Whether standard input is a terminal.
  var isTerminal: Bool { get }

  /// Everything on standard input, up to its end.
  func readAll() throws -> [UInt8]

  /// Asks for one line on the terminal, without echoing it.
  func prompt(_ message: String) throws -> PromptAnswer

  /// Shows `text` on the terminal's alternate screen, as a pager shows its text, asks for one line under it without
  /// echoing it, and takes the screen away, so that `text` does not stay in the terminal's scrollback.
  func show(_ text: String, prompt message: String) throws -> PromptAnswer
}

/// What a hidden prompt received.
public enum PromptAnswer: Sendable, Equatable {
  /// One line, without its end.
  case line([UInt8])
  /// The prompt was closed with no input.
  case cancelled
  /// More than one line arrived at once, as when a value with several lines is pasted. The rest was discarded, so
  /// the shell never runs it.
  case severalLines
}

/// The process's standard input and its terminal.
public final class StandardInput: InputSource {
  public init() {}

  public var isTerminal: Bool { isatty(STDIN_FILENO) == 1 }

  public func readAll() throws -> [UInt8] {
    do {
      return try FileHandle.standardInput.readToEnd().map(Array.init) ?? []
    } catch {
      throw KeystowError.valueRefused(reason: "cannot be read from standard input")
    }
  }

  public func prompt(_ message: String) throws -> PromptAnswer {
    try TerminalPrompt.ask(message)
  }

  public func show(_ text: String, prompt message: String) throws -> PromptAnswer {
    try TerminalPrompt.ask(message, showing: text)
  }
}
