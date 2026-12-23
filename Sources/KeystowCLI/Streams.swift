import Darwin
import KeystowCore

/// Where a command writes: its result to standard output, and its messages to standard error.
///
/// A message, a warning or an error never holds a value, so only a reveal command writes one to ``output(_:)``.
public protocol Streams: AnyObject, Sendable {
  /// Writes part of the command's result to standard output. Throws ``KeystowError/outputUnwritable`` when it cannot
  /// be written.
  func output(_ text: String) throws

  /// Writes a message, a warning or an error to standard error. A message that cannot be written is dropped.
  func error(_ text: String)
}

/// The process's own standard output and standard error.
public final class StandardStreams: Streams {
  public init() {}

  /// SIGPIPE is left alone, so a command whose reader has gone, as under `head`, ends by it as any program does.
  public func output(_ text: String) throws {
    guard StandardDescriptors.write(Array(text.utf8), to: STDOUT_FILENO) else { throw KeystowError.outputUnwritable }
  }

  public func error(_ text: String) {
    StandardDescriptors.writeMessage(text)
  }
}
