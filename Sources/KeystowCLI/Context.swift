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

  /// Opens the store; nothing is opened until a command calls it.
  public var makeStore: @Sendable () throws -> Store

  public init(
    streams: any Streams, environment: [String: String], input: any InputSource, outputIsTerminal: Bool,
    makeStore: @escaping @Sendable () throws -> Store
  ) {
    self.streams = streams
    self.environment = environment
    self.input = input
    self.outputIsTerminal = outputIsTerminal
    self.makeStore = makeStore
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

  /// The context of the `keystow` process: its own streams, environment and terminal, and the store at the default
  /// path, whose password the login keychain keeps.
  public static func standard() -> Context {
    Context(
      streams: StandardStreams(), environment: ProcessInfo.processInfo.environment, input: StandardInput(),
      outputIsTerminal: isatty(STDOUT_FILENO) == 1,
      makeStore: { try Store(path: defaultStorePath, keeper: try SecurityToolPasswordKeeper.login()) })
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
