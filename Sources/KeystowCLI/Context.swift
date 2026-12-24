import Foundation
import KeystowCore
import KeystowLaunch
import Synchronization

/// What a command runs with: the streams it writes to, its environment, its input and its store. ``CLI`` sets it for
/// the command it runs, so tests can give a command a store and streams of their own.
public struct Context: Sendable {
  public var streams: any Streams
  public var environment: Environment
  public var input: any InputSource

  /// Whether standard output is a terminal.
  public var outputIsTerminal: Bool

  /// The directory the command runs in, as an absolute path, or an empty text when that directory was removed. The
  /// repository it lies in is found from it.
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

  /// Replaces the process with the program at a path, started with arguments of which the first is the name that it
  /// goes by, and with variables set in its environment in place of what it holds under their names. It throws when
  /// the program cannot be run, and returns only in a test, which starts none.
  public var replaceProcess: ProcessReplacement

  /// The work factor that `backup` seals with: ``AgeFile/workFactor``, but for tests, since a debug build takes half a
  /// minute to seal at it.
  public var backupWorkFactor: Int

  /// The terminal that `keystow` with no command takes, when ``input`` and ``outputIsTerminal`` say that it is at one:
  /// standard input and standard output, but for tests, which point it at a pseudo-terminal.
  public var interfaceTerminal: InterfaceTerminal

  /// Where the interface copies a value to: the general pasteboard, once AppKit is loaded for it, but for tests, which
  /// record what is written in its place. Nothing is loaded until a value is copied.
  var clipboard: @Sendable () -> any Clipboard = { PasteboardClipboard.shared }

  public init(
    streams: any Streams, environment: Environment, input: any InputSource, outputIsTerminal: Bool,
    workingDirectory: String, directories: Directories, configuration: @escaping @Sendable () throws -> Configuration,
    storePath: @escaping @Sendable () throws -> String, makeStore: @escaping @Sendable () throws -> Store,
    openURL: @escaping @Sendable (String) throws -> Void, macKeys: @escaping @Sendable () -> any MacKeys,
    replaceProcess: @escaping ProcessReplacement, backupWorkFactor: Int = AgeFile.workFactor,
    interfaceTerminal: InterfaceTerminal = .standard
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
    self.replaceProcess = replaceProcess
    self.backupWorkFactor = backupWorkFactor
    self.interfaceTerminal = interfaceTerminal
  }

  /// Whether `TERM` names a terminal that has an alternate screen: it is set, and is not `dumb`.
  var hasAlternateScreen: Bool {
    let name = environment["TERM"] ?? ""
    return !name.isEmpty && name != Self.dumbTerminal
  }

  /// The name that a terminal gives itself when it can do nothing but print.
  private static let dumbTerminal = "dumb"

  /// The Touch ID tier of `store`, with the Mac's keys of this context.
  func protection(of store: Store) -> Protection {
    Protection(store: store, keys: macKeys())
  }

  /// `path` as an absolute path: itself when it begins with `/`, and otherwise the working directory joined to it. In a
  /// working directory that was removed, which has no path, it is `path` as it is, and no file is found there.
  func absolutePath(_ path: String) -> String {
    path.hasPrefix("/") || workingDirectory.isEmpty ? path : workingDirectory + "/" + path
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
  /// `accountHome` gives the account's home directory, `keeper` the keeper of the store's password, `macKeys` the
  /// Mac's keys of the Touch ID tier, and `replaceProcess` starts the command of `run`.
  public static func finding(
    environment: Environment, accountHome: @escaping @Sendable () -> String, workingDirectory: String,
    streams: any Streams,
    input: any InputSource, outputIsTerminal: Bool,
    keeper: @escaping @Sendable () throws -> any StorePasswordKeeper,
    openURL: @escaping @Sendable (String) throws -> Void, macKeys: @escaping @Sendable () -> any MacKeys,
    replaceProcess: @escaping ProcessReplacement, interfaceTerminal: InterfaceTerminal = .standard
  ) -> Context {
    let directories = Directories(environment: environment, accountHome: accountHome)
    let remembered = ReadOnce { try Configuration.read(directories) }
    let configuration: @Sendable () throws -> Configuration = { try remembered.value() }
    let storePath: @Sendable () throws -> String = { try configuration().store ?? directories.defaultStorePath }
    return Context(
      streams: streams, environment: environment, input: input, outputIsTerminal: outputIsTerminal,
      workingDirectory: workingDirectory, directories: directories, configuration: configuration, storePath: storePath,
      makeStore: { try Store(path: storePath(), keeper: keeper()) }, openURL: openURL, macKeys: macKeys,
      replaceProcess: replaceProcess, interfaceTerminal: interfaceTerminal)
  }

  /// The context of the `keystow` process: its own streams, environment and terminal, the configuration and the store
  /// it names, whose password the login keychain keeps, macOS's `open` command for URLs, the Mac's Secure Enclave
  /// and Touch ID, and `execve` for the command of `run`. The login keychain is looked for only when the store asks
  /// for its password, as in a launch, so a store that is unlocked already needs none.
  public static func standard() -> Context {
    finding(
      environment: Launch.processEnvironment(),
      accountHome: { FileManager.default.homeDirectoryForCurrentUser.path },
      workingDirectory: FileManager.default.currentDirectoryPath, streams: StandardStreams(),
      input: StandardInput(), outputIsTerminal: isatty(STDOUT_FILENO) == 1,
      keeper: { DeferredPasswordKeeper { try SecurityToolPasswordKeeper.login() } }, openURL: openInBrowser,
      macKeys: { SecureEnclaveKeys() },
      replaceProcess: { command, arguments, variables in
        Launch.replaceProcess(with: command, arguments: arguments, setting: variables)
        // Only a program that could not be run leaves this process to say so.
        throw ProcessNotReplaced()
      })
  }

  /// The arguments of macOS's `open` for `url`. `-u` opens it as a URL even when a file at the same relative path
  /// exists, so a file a repository holds can never start in its place.
  static func openArguments(_ url: String) -> [String] {
    ["-u", url]
  }

  /// Opens `url`, which a field holds and so is no secret, with macOS's `open` command, from the root directory. What
  /// `open` writes goes nowhere: it would land on the screen of the interface, which draws on the same terminal, and the
  /// command reports a failure by its exit status, which `openFailed` is made from.
  private static func openInBrowser(_ url: String) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    process.arguments = openArguments(url)
    process.currentDirectoryURL = URL(fileURLWithPath: "/")
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    do {
      try process.run()
    } catch {
      throw KeystowError.openFailed
    }
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw KeystowError.openFailed }
  }
}

/// The descriptors of the terminal that the interface takes: where it reads keys, and where it draws and asks the size.
public struct InterfaceTerminal: Sendable {
  public var input: Int32
  public var output: Int32

  public init(input: Int32, output: Int32) {
    self.input = input
    self.output = output
  }

  /// Standard input and standard output.
  public static let standard = InterfaceTerminal(input: STDIN_FILENO, output: STDOUT_FILENO)
}

/// What replaces the process with a program: the program's path, its arguments, the first of which is the name that
/// it goes by, and the variables to set in its environment.
public typealias ProcessReplacement =
  @Sendable (_ command: String, _ arguments: [String], _ variables: [Injection.Variable]) throws -> Void

/// The program that was to replace the process could not be run.
public struct ProcessNotReplaced: Error {
  public init() {}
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
  /// One line that holds a control character other than a tab, as an arrow key adds. It was discarded.
  case controlCharacter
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
