import KeystowCLI
import Synchronization

/// Streams that keep what a command writes, so a test can read it back.
final class CapturedStreams: Streams {
  private let captured = Mutex<(output: String, error: String)>((output: "", error: ""))

  /// Everything written to standard output.
  var output: String { captured.withLock { $0.output } }

  /// Everything written to standard error.
  var error: String { captured.withLock { $0.error } }

  func output(_ text: String) {
    captured.withLock { $0.output += text }
  }

  func error(_ text: String) {
    captured.withLock { $0.error += text }
  }
}
