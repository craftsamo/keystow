import Darwin
import KeystowCore

/// The terminal that the interface takes (decision 0008): raw mode, with echo, line editing, the keys that raise
/// signals and flow control off, the alternate screen, a hidden cursor and bracketed pastes. `putBack()` gives all of it
/// back as `init` found it.
///
/// It takes no signal. The loop of the interface hears them through `TerminalEvents`, and puts the terminal back
/// itself before it ends keystow. One thread uses a session at a time.
final class TerminalSession {
  /// The size of the terminal's window, in character cells.
  struct Size: Equatable, Sendable {
    var columns: Int
    var lines: Int
  }

  /// What takes the terminal's alternate screen, cleared and with the cursor at its top, hides the cursor and asks for
  /// bracketed pastes.
  static let takeSequence = "\u{1B}[?1049h\u{1B}[2J\u{1B}[H\u{1B}[?25l\u{1B}[?2004h"

  /// What takes the take sequence back, in reverse: bracketed pastes off, the cursor shown, attributes reset, and the
  /// alternate screen cleared before it is left, so that a terminal which keeps what was on it keeps nothing.
  static let putBackSequence = "\u{1B}[?2004l\u{1B}[0m\u{1B}[?25h\u{1B}[2J\u{1B}[?1049l"

  /// How long a write waits for a terminal that cannot take more, before it tries again.
  private static let writeWaitMilliseconds: Int32 = 100

  private let input: Int32
  private let output: Int32
  private let saved: termios
  private var taken = false

  /// Reads the terminal's settings from `input`; what the session writes goes to `output`. Throws
  /// `KeystowError.terminalNeeded` when the settings cannot be read.
  init(input: Int32, output: Int32) throws {
    var settings = termios()
    guard tcgetattr(input, &settings) == 0 else {
      throw KeystowError.terminalNeeded(reason: "the terminal's settings cannot be read")
    }
    self.input = input
    self.output = output
    saved = settings
  }

  /// Takes the terminal: raw mode, then the alternate screen, cleared, a hidden cursor and bracketed pastes. Does
  /// nothing when it is taken already. Throws `KeystowError.terminalNeeded` when the settings cannot be changed, or do
  /// not read back with echo and canonical mode off; the settings are then as `init` read them.
  func take() throws {
    guard !taken else { return }
    var raw = saved
    raw.c_lflag &= ~tcflag_t(ECHO | ECHONL | ICANON | ISIG | IEXTEN)
    raw.c_iflag &= ~tcflag_t(BRKINT | ICRNL | INPCK | ISTRIP | IXON)
    raw.c_cflag |= tcflag_t(CS8)
    withUnsafeMutableBytes(of: &raw.c_cc) { characters in
      characters[Int(VMIN)] = 1
      characters[Int(VTIME)] = 0
    }
    var applied = termios()
    // The settings change at once rather than after the output drains, which a terminal nobody reads would never do.
    guard tcsetattr(input, TCSANOW, &raw) == 0, tcgetattr(input, &applied) == 0,
      applied.c_lflag & tcflag_t(ECHO | ICANON) == 0
    else {
      restoreSettings()
      throw KeystowError.terminalNeeded(reason: "the terminal's settings cannot be changed")
    }
    tcflush(input, TCIFLUSH)
    taken = true
    write(Self.takeSequence)
  }

  /// Puts everything back as it was, in reverse: bracketed pastes off, the cursor shown, attributes reset, the
  /// alternate screen cleared and left, the settings that `init` read, and input still waiting discarded, so that the
  /// shell never reads it. Does nothing when the terminal is not taken, so it is safe to call twice.
  func putBack() {
    guard taken else { return }
    taken = false
    write(Self.putBackSequence)
    restoreSettings()
    tcflush(input, TCIFLUSH)
  }

  /// The size of the terminal's window. Throws `KeystowError.terminalNeeded` when it cannot be read, or has no
  /// columns or no lines.
  func size() throws -> Size {
    var window = winsize()
    guard ioctl(output, TIOCGWINSZ, &window) == 0, window.ws_col > 0, window.ws_row > 0 else {
      throw KeystowError.terminalNeeded(reason: "the terminal's size cannot be read")
    }
    return Size(columns: Int(window.ws_col), lines: Int(window.ws_row))
  }

  /// Writes all of `bytes` to `output`, trying again after a signal and after a write of a part. It gives up when the
  /// terminal cannot be written to.
  func write(_ bytes: [UInt8]) {
    bytes.withUnsafeBytes { remaining in
      var written = 0
      while written < remaining.count {
        let count = Darwin.write(output, remaining.baseAddress! + written, remaining.count - written)
        if count > 0 {
          written += count
        } else if count < 0, errno == EINTR {
          continue
        } else if count < 0, errno == EAGAIN {
          var waiting = pollfd(fd: output, events: Int16(POLLOUT), revents: 0)
          poll(&waiting, 1, Self.writeWaitMilliseconds)
        } else {
          return
        }
      }
    }
  }

  /// Writes `text` as `write(_: [UInt8])` does.
  func write(_ text: String) {
    write(Array(text.utf8))
  }

  /// Control-Z. Calls `beforeStopping`, where the caller clears the clipboard, puts the terminal back, and then calls
  /// `stop`; when `stop` returns, the process has continued, and the terminal is taken again. Throws what `take()`
  /// throws when it cannot be taken again; the terminal is put back by then, as it was before `stop`, and the
  /// interface ends with it.
  func suspend(beforeStopping: () -> Void, stop: () -> Void = TerminalSession.stopProcess) throws {
    beforeStopping()
    putBack()
    stop()
    try take()
  }

  /// Stops the process as Control-Z does: SIGTSTP with its default action, whatever handler there is, which comes
  /// back once the process continues.
  static func stopProcess() {
    var previous = sigaction()
    var stopping = sigaction()
    stopping.__sigaction_u.__sa_handler = SIG_DFL
    sigemptyset(&stopping.sa_mask)
    sigaction(SIGTSTP, &stopping, &previous)
    var unblocked = sigset_t()
    var previousMask = sigset_t()
    sigemptyset(&unblocked)
    sigaddset(&unblocked, SIGTSTP)
    sigprocmask(SIG_UNBLOCK, &unblocked, &previousMask)
    raise(SIGTSTP)
    sigprocmask(SIG_SETMASK, &previousMask, nil)
    sigaction(SIGTSTP, &previous, nil)
  }

  /// Gives the terminal the settings that `init` read, at once.
  private func restoreSettings() {
    var settings = saved
    tcsetattr(input, TCSANOW, &settings)
  }
}
