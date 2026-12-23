import Darwin
import KeystowCore

/// A prompt on the terminal that does not echo what is typed (decision 0003).
///
/// keystow reads the bytes as they come and edits the line itself, with the keys that the terminal's settings name:
/// macOS holds at most 1,024 bytes of a line that the terminal edits, and drops the rest, Return included. A line that
/// holds a control character other than a tab, as an arrow key adds, is refused. Control-Z takes back what was typed
/// before it, as on a terminal that edits the line.
///
/// Echo is off from before the prompt is written until the terminal is put back. Control-C, Control-\, a hangup or a
/// termination puts the terminal back before ending keystow by the signal, and the stop that Control-Z asks for and
/// background reads wait until the prompt is done, so the terminal is never left without echo. After the line, whatever
/// else arrives, as the rest of a paste does, is read and discarded with echo still off, so the shell never runs it.
enum TerminalPrompt {
  /// How long the input must stay quiet after the line, in the tenths of a second that the terminal counts: a paste
  /// arrives in quick chunks.
  static let quietTenths: cc_t = 2

  /// What takes a terminal to its alternate screen, cleared and with the cursor at its top, as a pager does.
  static let alternateScreen = "\u{1B}[?1049h\u{1B}[2J\u{1B}[H"

  /// Why a prompt cannot be shown on a terminal that does not take the settings that the prompt reads with.
  private static let settingsNotChanged = "the terminal's settings cannot be changed"

  /// Asks on the process's terminal, `/dev/tty`, or on standard input and standard error when it has none. With a
  /// `text`, it shows the text and the prompt on the terminal's alternate screen, and takes that screen away once it
  /// has its answer, so that the text does not stay in the terminal's scrollback.
  static func ask(_ message: String, showing text: String? = nil) throws -> PromptAnswer {
    let terminal = open("/dev/tty", O_RDWR | O_CLOEXEC)
    guard terminal >= 0 else {
      return try ask(message, showing: text, reading: STDIN_FILENO, writing: STDERR_FILENO)
    }
    defer { close(terminal) }
    return try ask(message, showing: text, reading: terminal, writing: terminal)
  }

  /// Asks on the terminal `input`, writing the prompt to `output`, and `text` before it on the alternate screen when
  /// there is one. `stop` is called for each Control-Z, and sends what the terminal would: SIGTSTP to keystow's
  /// process group, which is the one in the foreground.
  static func ask(
    _ message: String, showing text: String? = nil, reading input: Int32, writing output: Int32,
    stoppingWith stop: () -> Void = { _ = kill(0, SIGTSTP) }
  ) throws -> PromptAnswer {
    // A text that is shown once goes to a terminal and nowhere else, and standard error may be a file.
    guard text == nil || isatty(output) == 1 else {
      throw KeystowError.promptUnavailable(
        reason: "what is shown once goes to a terminal, and there is none to write to")
    }
    var saved = termios()
    guard tcgetattr(input, &saved) == 0 else {
      throw KeystowError.promptUnavailable(reason: "the terminal's settings cannot be read")
    }
    let signals = SignalGuard(terminal: input, settings: saved)
    defer { signals.release() }
    var quiet = saved
    // Control-C and Control-\ still send their signals, and Return still arrives as a line feed. Without the extended
    // keys, the terminal does not act on Control-V, Control-O or Control-Y itself.
    quiet.c_lflag &= ~tcflag_t(ECHO | ECHONL | ICANON | IEXTEN)
    withUnsafeMutableBytes(of: &quiet.c_cc) { characters in
      // A read waits for a byte.
      characters[Int(VMIN)] = 1
      characters[Int(VTIME)] = 0
      // Control-Z arrives as a byte, so that keystow knows what was typed before it. A terminal that edits the line
      // drops that, and a part of a value must not be taken for the whole.
      characters[Int(VSUSP)] = EditingKeys.turnedOff
    }
    var applied = termios()
    // The settings change at once rather than after the output drains, which a terminal nobody reads would never do;
    // anything typed before the prompt is discarded.
    guard tcsetattr(input, TCSANOW, &quiet) == 0, tcgetattr(input, &applied) == 0,
      applied.c_lflag & tcflag_t(ECHO) == 0
    else { throw KeystowError.promptUnavailable(reason: "echo cannot be turned off") }
    guard applied.c_lflag & tcflag_t(ICANON) == 0 else {
      throw KeystowError.promptUnavailable(reason: settingsNotChanged)
    }
    tcflush(input, TCIFLUSH)
    if let text {
      // From here until the screen is taken away, a signal that ends keystow takes it away first. What takes it away
      // is read once here, so that a signal handler finds it made.
      _ = mainScreen.utf8CodeUnitCount
      alternateScreenDescriptor = output
      write(output, alternateScreen + text)
    }
    // The alternate screen goes with whatever ends the prompt: its answer, or an error.
    defer { leaveAlternateScreen() }
    write(output, message)
    let keys = EditingKeys(saved)
    let line = try readLine(input, keys, stoppingWith: stop)
    if text == nil { write(output, "\n") }
    guard let line else { return .cancelled }
    if try discardsMore(input, quiet, stoppedBy: keys.stop) { return .severalLines }
    return holdsControlCharacter(line) ? .controlCharacter : .line(line)
  }

  /// One line without its end, edited with `keys`; `nil` when it is closed with nothing in it, or when the terminal is
  /// gone, so that a line which was cut off is never taken for a whole one. `stop` is called for each Control-Z.
  private static func readLine(_ input: Int32, _ keys: EditingKeys, stoppingWith stop: () -> Void) throws -> [UInt8]? {
    var line: [UInt8] = []
    var byte: UInt8 = 0
    while true {
      let count = read(input, &byte, 1)
      if count == 1 {
        switch byte {
        case keys.stop:
          line.removeAll()
          stop()
        case UInt8(ascii: "\n"): return line
        case keys.endOfFile: return line.isEmpty ? nil : line
        case keys.erase: eraseCharacter(&line)
        case keys.kill: line.removeAll()
        case keys.wordErase: eraseWord(&line)
        default: line.append(byte)
        }
      } else if count == 0 {
        return nil
      } else if errno != EINTR {
        throw KeystowError.promptUnavailable(reason: "the terminal cannot be read")
      }
    }
  }

  /// Removes the last character whole: its UTF-8 continuation bytes, and the byte that leads them.
  private static func eraseCharacter(_ line: inout [UInt8]) {
    while let byte = line.popLast(), byte & 0xC0 == 0x80 {}
  }

  /// Removes the spaces and tabs at the end, and then everything back to the space or tab before them, as the terminal
  /// does.
  private static func eraseWord(_ line: inout [UInt8]) {
    while let byte = line.last, isBlank(byte) { line.removeLast() }
    while let byte = line.last, !isBlank(byte) { line.removeLast() }
  }

  private static func isBlank(_ byte: UInt8) -> Bool {
    byte == UInt8(ascii: " ") || byte == UInt8(ascii: "\t")
  }

  /// Whether `line` holds a control character other than a tab.
  private static func holdsControlCharacter(_ line: [UInt8]) -> Bool {
    let firstPrintable = UInt8(ascii: " ")
    let tab = UInt8(ascii: "\t")
    let delete: UInt8 = 0x7F
    return line.contains { (byte: UInt8) -> Bool in (byte < firstPrintable && byte != tab) || byte == delete }
  }

  /// Reads and discards whatever arrives until the input stays quiet, with echo still off, and tells whether anything
  /// did. `stop` is the key for Control-Z, which the terminal takes itself again, so that one right after Return is no
  /// further input.
  private static func discardsMore(_ input: Int32, _ quiet: termios, stoppedBy stop: cc_t?) throws -> Bool {
    var raw = quiet
    // The terminal's own timer waits for the quiet, since poll(2) does not: on macOS it answers at once for
    // `/dev/tty`, with POLLNVAL, so a paste that comes in pieces would go on to the shell.
    withUnsafeMutableBytes(of: &raw.c_cc) { characters in
      // A read gives what has come, and nothing once the input stayed quiet.
      characters[Int(VMIN)] = 0
      characters[Int(VTIME)] = quietTenths
      if let stop { characters[Int(VSUSP)] = stop }
    }
    guard tcsetattr(input, TCSANOW, &raw) == 0 else {
      throw KeystowError.promptUnavailable(reason: settingsNotChanged)
    }
    var discarded = false
    var buffer = [UInt8](repeating: 0, count: 4096)
    while true {
      let count = read(input, &buffer, buffer.count)
      if count > 0 {
        discarded = true
      } else if count == 0 || errno != EINTR {
        break
      }
    }
    buffer.withUnsafeMutableBytes { _ = memset_s($0.baseAddress, $0.count, 0, $0.count) }
    return discarded
  }

  private static func write(_ output: Int32, _ text: String) {
    let bytes = Array(text.utf8)
    _ = bytes.withUnsafeBytes { Darwin.write(output, $0.baseAddress, $0.count) }
  }
}

/// The keys that edit a line, as the terminal's settings name them; `nil` for one that is turned off.
private struct EditingKeys {
  /// What the settings hold for a key that is turned off: `_POSIX_VDISABLE`, which Swift does not import.
  static let turnedOff: cc_t = 0xFF

  let erase: UInt8?
  let kill: UInt8?
  let wordErase: UInt8?
  let endOfFile: UInt8?
  let stop: UInt8?

  init(_ settings: termios) {
    let key = { (index: Int32) -> UInt8? in
      let character: cc_t = withUnsafeBytes(of: settings.c_cc) { $0[Int(index)] }
      return character == Self.turnedOff ? nil : character
    }
    erase = key(VERASE)
    kill = key(VKILL)
    // As in the terminal, a word is erased only where the extended keys are on.
    wordErase = settings.c_lflag & tcflag_t(IEXTEN) != 0 ? key(VWERASE) : nil
    endOfFile = key(VEOF)
    // Control-Z stops only where the terminal's keys send signals.
    stop = settings.c_lflag & tcflag_t(ISIG) != 0 ? key(VSUSP) : nil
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
/// Where the alternate screen is shown while a prompt shows one, and -1 otherwise.
nonisolated(unsafe) private var alternateScreenDescriptor: Int32 = -1
/// What clears the alternate screen and brings the terminal's main screen back, as it was.
private let mainScreen: StaticString = "\u{1B}[2J\u{1B}[?1049l"

func isIgnored(_ action: sigaction) -> Bool {
  unsafeBitCast(action.__sigaction_u.__sa_handler, to: Int.self) == 1
}

/// Takes the alternate screen away when a prompt shows one, cleared first, so that a terminal which keeps what was
/// on it keeps nothing. The one call is safe in a signal handler, and its text needs no allocation.
private func leaveAlternateScreen() {
  guard alternateScreenDescriptor >= 0 else { return }
  mainScreen.withUTF8Buffer { _ = Darwin.write(alternateScreenDescriptor, $0.baseAddress, $0.count) }
  alternateScreenDescriptor = -1
}

/// Takes the alternate screen away, discards the input still waiting and puts back the terminal's settings, at once:
/// each call is safe in a signal handler, and none waits for output to drain.
private func putBackTerminal() {
  guard savedDescriptor >= 0 else { return }
  leaveAlternateScreen()
  tcflush(savedDescriptor, TCIFLUSH)
  tcsetattr(savedDescriptor, TCSANOW, savedSettings)
}

private func putBackAndRaise(_ signalNumber: Int32) {
  putBackTerminal()
  sigaction(signalNumber, &previousActions[Int(signalNumber)], nil)
  raise(signalNumber)
}
