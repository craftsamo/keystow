import Darwin
import KeystowCore

/// A prompt on the terminal that does not echo what is typed (decision 0003).
///
/// Echo is off from before the prompt is written until the terminal is put back. Control-C, Control-\, a hangup or a
/// termination puts the terminal back before ending keystow by the signal, and Control-Z and background reads wait
/// until the prompt is done, so the terminal is never left without echo. After the line, whatever else arrives, as the
/// rest of a paste does, is read and discarded with echo still off, so the shell never runs it.
enum TerminalPrompt {
  /// How long the input must stay quiet after the line: a paste arrives in quick chunks.
  static let quietMilliseconds: Int32 = 200

  /// Asks on the process's terminal, `/dev/tty`, or on standard input and standard error when it has none.
  static func ask(_ message: String) throws -> PromptAnswer {
    let terminal = open("/dev/tty", O_RDWR | O_CLOEXEC)
    guard terminal >= 0 else { return try ask(message, reading: STDIN_FILENO, writing: STDERR_FILENO) }
    defer { close(terminal) }
    return try ask(message, reading: terminal, writing: terminal)
  }

  /// Asks on the terminal `input`, writing the prompt to `output`.
  static func ask(_ message: String, reading input: Int32, writing output: Int32) throws -> PromptAnswer {
    var saved = termios()
    guard tcgetattr(input, &saved) == 0 else {
      throw KeystowError.promptUnavailable(reason: "the terminal's settings cannot be read")
    }
    let signals = SignalGuard(terminal: input, settings: saved)
    defer { signals.release() }
    var quiet = saved
    quiet.c_lflag &= ~tcflag_t(ECHO | ECHONL)
    var applied = termios()
    // The settings change at once rather than after the output drains, which a terminal nobody reads would never do;
    // anything typed before the prompt is discarded.
    guard tcsetattr(input, TCSANOW, &quiet) == 0, tcgetattr(input, &applied) == 0,
      applied.c_lflag & tcflag_t(ECHO) == 0
    else { throw KeystowError.promptUnavailable(reason: "echo cannot be turned off") }
    tcflush(input, TCIFLUSH)
    write(output, message)
    let line = try readLine(input)
    write(output, "\n")
    guard let line else { return .cancelled }
    return try discardsMore(input, quiet) ? .severalLines : .line(line)
  }

  /// One line without its end; `nil` when the input ends before anything is typed.
  private static func readLine(_ input: Int32) throws -> [UInt8]? {
    var line: [UInt8] = []
    var byte: UInt8 = 0
    while true {
      let count = read(input, &byte, 1)
      if count == 1 {
        if byte == UInt8(ascii: "\n") { return line }
        line.append(byte)
      } else if count == 0 {
        return line.isEmpty ? nil : line
      } else if errno != EINTR {
        throw KeystowError.promptUnavailable(reason: "the terminal cannot be read")
      }
    }
  }

  /// Reads and discards whatever arrives until the input stays quiet, with echo still off, and tells whether anything
  /// did. Leaving canonical mode makes a partial line readable too.
  private static func discardsMore(_ input: Int32, _ quiet: termios) throws -> Bool {
    var raw = quiet
    raw.c_lflag &= ~tcflag_t(ICANON)
    withUnsafeMutableBytes(of: &raw.c_cc) { characters in
      characters[Int(VMIN)] = 0
      characters[Int(VTIME)] = 0
    }
    guard tcsetattr(input, TCSANOW, &raw) == 0 else {
      throw KeystowError.promptUnavailable(reason: "the terminal's settings cannot be changed")
    }
    var discarded = false
    var buffer = [UInt8](repeating: 0, count: 4096)
    var waiting = pollfd(fd: input, events: Int16(POLLIN), revents: 0)
    while poll(&waiting, 1, quietMilliseconds) > 0, read(input, &buffer, buffer.count) > 0 {
      discarded = true
    }
    buffer.withUnsafeMutableBytes { _ = memset_s($0.baseAddress, $0.count, 0, $0.count) }
    return discarded
  }

  private static func write(_ output: Int32, _ text: String) {
    let bytes = Array(text.utf8)
    _ = bytes.withUnsafeBytes { Darwin.write(output, $0.baseAddress, $0.count) }
  }
}

/// While a prompt has echo off, puts the terminal back before a signal ends keystow, and holds the signals that would
/// stop it until the prompt is done.
private final class SignalGuard {
  /// The signals that end keystow; a signal the process ignores stays ignored.
  static let ending: [Int32] = [SIGINT, SIGQUIT, SIGTERM, SIGHUP]

  /// The signals that would stop keystow with echo off: Control-Z, and reading or writing from the background.
  static let held: [Int32] = [SIGTSTP, SIGTTIN, SIGTTOU]

  private var installed: [Int32] = []
  private var previousMask = sigset_t()

  init(terminal: Int32, settings: termios) {
    savedDescriptor = terminal
    savedSettings.pointee = settings
    var held = sigset_t()
    sigemptyset(&held)
    for signalNumber in Self.held { sigaddset(&held, signalNumber) }
    sigprocmask(SIG_BLOCK, &held, &previousMask)
    for signalNumber in Self.ending {
      var previous = sigaction()
      sigaction(signalNumber, nil, &previous)
      guard !isIgnored(previous) else { continue }
      previousActions[Int(signalNumber)] = previous
      var action = sigaction()
      action.__sigaction_u.__sa_handler = putBackAndRaise
      sigemptyset(&action.sa_mask)
      sigaction(signalNumber, &action, nil)
      installed.append(signalNumber)
    }
  }

  /// Puts back the terminal, the previous handlers and the signal mask; a held signal arrives after that. Input still
  /// waiting is discarded first, so the shell never reads it.
  func release() {
    putBackTerminal()
    for signalNumber in installed { sigaction(signalNumber, &previousActions[Int(signalNumber)], nil) }
    savedDescriptor = -1
    sigprocmask(SIG_SETMASK, &previousMask, nil)
  }
}

// What the signal handler reads, kept where reading it needs no allocation. Only the prompt sets it, while it reads.
nonisolated(unsafe) private var savedDescriptor: Int32 = -1
nonisolated(unsafe) private let savedSettings = UnsafeMutablePointer<termios>.allocate(capacity: 1)
nonisolated(unsafe) private let previousActions = UnsafeMutablePointer<sigaction>.allocate(capacity: Int(NSIG))

private func isIgnored(_ action: sigaction) -> Bool {
  unsafeBitCast(action.__sigaction_u.__sa_handler, to: Int.self) == 1
}

/// Discards the input still waiting and puts back the terminal's settings, at once: both calls are safe in a signal
/// handler, and neither waits for output to drain.
private func putBackTerminal() {
  guard savedDescriptor >= 0 else { return }
  tcflush(savedDescriptor, TCIFLUSH)
  tcsetattr(savedDescriptor, TCSANOW, savedSettings)
}

private func putBackAndRaise(_ signalNumber: Int32) {
  putBackTerminal()
  sigaction(signalNumber, &previousActions[Int(signalNumber)], nil)
  raise(signalNumber)
}
