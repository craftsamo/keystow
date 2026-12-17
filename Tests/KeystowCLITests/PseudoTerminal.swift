import Darwin

/// What the suites that run on a pseudo-terminal share: a test types on its primary side, and the code under test
/// takes the secondary side. No pseudo-terminal could be opened.
struct NoPseudoTerminal: Error {}

/// Runs `body` with a new pseudo-terminal: its primary side, and its secondary side that a session takes. Both close
/// afterwards.
func withPseudoTerminal(_ body: (_ primary: Int32, _ secondary: Int32) throws -> Void) throws {
  var primary: Int32 = -1
  var secondary: Int32 = -1
  guard openpty(&primary, &secondary, nil, nil, nil) == 0 else { throw NoPseudoTerminal() }
  defer {
    close(primary)
    close(secondary)
  }
  try body(primary, secondary)
}

/// Types `text`'s first `count` bytes on the primary side, and returns what was written.
func write(_ primary: Int32, _ text: String, _ count: Int) -> Int {
  Array(text.utf8).withUnsafeBytes { Darwin.write(primary, $0.baseAddress, count) }
}

/// The terminal's settings as they are now.
func settings(_ terminal: Int32) -> termios {
  var settings = termios()
  tcgetattr(terminal, &settings)
  return settings
}

/// What the primary side shows, read until `marker` appears or the terminal stays quiet for a while.
func shownText(_ primary: Int32, until marker: String?) -> String {
  var shown: [UInt8] = []
  var buffer = [UInt8](repeating: 0, count: 1024)
  var waiting = pollfd(fd: primary, events: Int16(POLLIN), revents: 0)
  while poll(&waiting, 1, marker == nil ? 100 : 5_000) > 0 {
    let count = read(primary, &buffer, buffer.count)
    guard count > 0 else { break }
    shown += buffer[0..<count]
    if let marker, String(decoding: shown, as: UTF8.self).contains(marker) { break }
  }
  return String(decoding: shown, as: UTF8.self)
}

/// How many bytes wait unread on the secondary side, partial lines included.
func unreadBytes(_ secondary: Int32) -> Int {
  var settings = termios()
  tcgetattr(secondary, &settings)
  var raw = settings
  raw.c_lflag &= ~tcflag_t(ICANON)
  withUnsafeMutableBytes(of: &raw.c_cc) { characters in
    characters[Int(VMIN)] = 0
    characters[Int(VTIME)] = 0
  }
  tcsetattr(secondary, TCSANOW, &raw)
  defer { tcsetattr(secondary, TCSANOW, &settings) }
  var buffer = [UInt8](repeating: 0, count: 8192)
  return max(0, read(secondary, &buffer, buffer.count))
}
