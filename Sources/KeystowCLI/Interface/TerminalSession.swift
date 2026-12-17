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

  /// How long all of one write may take, whatever the terminal does with it: a terminal that is stopped, or a window
  /// nobody reads, never takes the interface's output, and the interface must still end.
  static let defaultWriteTimeout: Duration = .seconds(2)

  /// The most that one call of `write(2)` is given, so that a terminal with room for a little takes it at once.
  private static let writeChunk = 1024

  /// How long all of one write may take. Always `defaultWriteTimeout`, except in a test that cannot wait for it.
  var writeTimeout: Duration = TerminalSession.defaultWriteTimeout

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
  /// not read back with echo and canonical mode off, or when the sequence cannot be written to the terminal in time;
  /// the terminal is then put back as `init` read it, as far as it can be.
  func take() throws {
    guard !taken else { return }
    try takeAgain()
  }

  /// Takes the terminal as `take()` does, even when it is taken already. A process that was stopped by SIGSTOP, which
  /// nothing can catch, comes back to a terminal that the shell may have changed meanwhile, in its settings and in
  /// the screen it shows, so the loop applies the raw mode and the take sequence again after a continue. Throws as
  /// `take()` does; a terminal whose settings cannot be changed keeps what it was, and one that cannot be written to
  /// is left, and is no longer taken.
  func takeAgain() throws {
    var raw = saved
    raw.c_lflag &= ~tcflag_t(ECHO | ECHONL | ICANON | ISIG | IEXTEN)
    raw.c_iflag &= ~tcflag_t(IGNBRK | BRKINT | PARMRK | ISTRIP | INLCR | IGNCR | ICRNL | INPCK | IXON | IXOFF)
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
    guard write(Self.takeSequence) else {
      taken = false
      leave()
      throw KeystowError.terminalNeeded(reason: "the terminal cannot be written to")
    }
    taken = true
  }

  /// Puts everything back as it was: the settings that `init` read, and input still waiting discarded, so that the
  /// shell never reads it, and then, in reverse, bracketed pastes off, the cursor shown, attributes reset and the
  /// alternate screen cleared and left. The settings come first and need no output to move, so that a terminal that
  /// takes no output still gets them back; the sequence is written as far as the terminal takes it in time. Does
  /// nothing when the terminal is not taken, so it is safe to call twice.
  func putBack() {
    guard taken else { return }
    taken = false
    leave()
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

  /// Writes all of `bytes` to `output`, trying again after a signal and after a write of a part, and tells whether it
  /// did. The whole write has `writeTimeout`: it waits for room in the terminal with `poll(2)` before each write of at
  /// most `writeChunk` bytes, and stops at the deadline or at any error other than a signal or a full terminal. A
  /// terminal that takes some of a chunk and holds the rest back can still keep one `write(2)` waiting for it, as the
  /// descriptor is not changed to non-blocking: it is the user's, and other programs share it. The interface may ignore
  /// the result when it draws; `take()` and `putBack()` do not.
  @discardableResult
  func write(_ bytes: [UInt8]) -> Bool {
    let deadline = ContinuousClock.now + writeTimeout
    return bytes.withUnsafeBytes { remaining in
      var written = 0
      while written < remaining.count {
        guard waitUntilWritable(deadline) else { return false }
        let count = Darwin.write(
          output, remaining.baseAddress! + written, min(remaining.count - written, Self.writeChunk))
        if count > 0 {
          written += count
        } else if count < 0, errno == EINTR || errno == EAGAIN {
          continue
        } else {
          return false
        }
      }
      return true
    }
  }

  /// Writes `text` as `write(_: [UInt8])` does.
  @discardableResult
  func write(_ text: String) -> Bool {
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

  /// Gives back the settings, discards what waits on the input, and writes the put-back sequence as far as the
  /// terminal takes it in time.
  private func leave() {
    restoreSettings()
    tcflush(input, TCIFLUSH)
    write(Self.putBackSequence)
  }

  /// Waits until `output` has room, or fails at `deadline`. A descriptor that reports an error counts as ready, so that
  /// the write finds the error out.
  private func waitUntilWritable(_ deadline: ContinuousClock.Instant) -> Bool {
    var waiting = pollfd(fd: output, events: Int16(POLLOUT), revents: 0)
    while true {
      let ready = poll(&waiting, 1, PollTimeout.milliseconds(until: deadline))
      if ready > 0 { return true }
      if ready == 0 || errno != EINTR { return false }
    }
  }
}
