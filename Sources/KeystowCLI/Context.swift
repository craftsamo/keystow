import Foundation
import KeystowCore

/// What a command runs with: the streams it writes to, its environment, its input and its store. ``CLI`` sets it for
/// the command it runs, so tests can give a command a store and streams of their own.
public struct Context: Sendable {
  public var streams: any Streams
  public var environment: [String: String]
  public var input: any InputSource

  /// Whether standard output is a terminal.
  public var outputIsTerminal: Bool

  /// The store's path, which `check` reports even when the store cannot be opened.
  public var storePath: String

  /// Opens the store; nothing is opened until a command calls it.
  public var makeStore: @Sendable () throws -> Store

  /// Opens a URL in the default browser.
  public var openURL: @Sendable (String) throws -> Void

  public init(
    streams: any Streams, environment: [String: String], input: any InputSource, outputIsTerminal: Bool,
    storePath: String, makeStore: @escaping @Sendable () throws -> Store,
    openURL: @escaping @Sendable (String) throws -> Void
  ) {
    self.streams = streams
    self.environment = environment
    self.input = input
    self.outputIsTerminal = outputIsTerminal
    self.storePath = storePath
    self.makeStore = makeStore
    self.openURL = openURL
  }

  /// The context of the command that is running.
  @TaskLocal static var current: Context?

  /// The context of the command that is running; ``CLI/run(_:context:)`` always sets one.
  static var running: Context {
    guard let current else { preconditionFailure("a command ran outside CLI.run") }
    return current
  }

  /// The store's default path (decision 0002).
  public static var defaultStorePath: String {
    FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Application Support/keystow/keystow.keychain-db").path
  }

  /// The context of the `keystow` process: its own streams, environment and terminal, the store at the default path,
  /// whose password the login keychain keeps, and macOS's `open` command for URLs.
  public static func standard() -> Context {
    Context(
      streams: StandardStreams(), environment: ProcessInfo.processInfo.environment, input: StandardInput(),
      outputIsTerminal: isatty(STDOUT_FILENO) == 1, storePath: defaultStorePath,
      makeStore: { try Store(path: defaultStorePath, keeper: try SecurityToolPasswordKeeper.login()) },
      openURL: openInBrowser)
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

/// Where a command reads a value: standard input, or a prompt on the terminal.
public protocol InputSource: AnyObject, Sendable {
  /// Whether standard input is a terminal.
  var isTerminal: Bool { get }

  /// Everything on standard input, up to its end.
  func readAll() throws -> [UInt8]

  /// Asks for one line on the terminal, without echoing it.
  func prompt(_ message: String) throws -> PromptAnswer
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
}
