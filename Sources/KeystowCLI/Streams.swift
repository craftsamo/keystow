import Foundation
import KeystowCore

/// Where a command writes: its result to standard output, and its messages to standard error.
///
/// A message, a warning or an error never holds a value, so only a reveal command writes one to ``output(_:)``.
public protocol Streams: AnyObject, Sendable {
  /// Writes part of the command's result to standard output.
  func output(_ text: String)

  /// Writes a message, a warning or an error to standard error. A message that cannot be written is dropped.
  func error(_ text: String)
}

/// The process's own standard output and standard error.
public final class StandardStreams: Streams {
  public init() {}

  public func output(_ text: String) {
    FileHandle.standardOutput.write(Data(text.utf8))
  }

  public func error(_ text: String) {
    StandardDescriptors.writeMessage(text)
  }
}
