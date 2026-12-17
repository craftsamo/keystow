import Darwin

/// A key that the interface acts on, or a paste.
enum Key: Equatable, Sendable {
  /// Printable text, one Unicode scalar as typed. A scalar that is a control character never comes as one.
  case character(Character)
  case enter, tab, backTab, backspace, delete, escape
  case up, down, left, right, home, end, pageUp, pageDown
  /// Control-A to Control-Z, as the lowercase letter, except the keys named above: Control-I is `tab`, Control-M and
  /// Control-J are `enter`, and Control-H is `backspace`.
  case control(Character)
  /// What a bracketed paste brought, as bytes. Whoever receives them owns them, and they may hold a typed value: they
  /// are overwritten when done with.
  case paste([UInt8])
}

/// Turns the bytes of a terminal in raw mode into keys (decision 0008: "Keys"). The terminal is asked for bracketed
/// pastes, so a paste arrives between `ESC[200~` and `ESC[201~`.
///
/// The bytes that wait for what follows them, and the bytes of a paste in progress, may hold part of a typed value:
/// they are overwritten once they have been turned into keys or dropped.
struct KeyDecoder {
  /// How long an Escape waits for the rest of a sequence before it counts as the Escape key.
  static let escapeWait: Duration = .milliseconds(50)

  private static let escape: UInt8 = 0x1B
  private static let pasteEnd: [UInt8] = [escape, 0x5B, 0x32, 0x30, 0x31, 0x7E]

  /// Bytes that are not yet keys: the start of a sequence or character, or the start of the end marker of a paste.
  private var pending: [UInt8] = []
  /// Whether a paste has started and not ended.
  private var pasting = false
  /// What the paste in progress has brought.
  private var pasted: [UInt8] = []

  /// Whether bytes wait for what follows them: an Escape, an unfinished sequence, an unfinished UTF-8 character, or a
  /// paste that has not ended. The loop waits at most `escapeWait` for more, then calls `flush()`, except for an
  /// unfinished paste, which waits for its end however long it takes.
  var isWaiting: Bool { pasting || !pending.isEmpty }

  /// Takes bytes read from the terminal, and returns the keys that they complete.
  mutating func feed(_ bytes: [UInt8]) -> [Key] {
    pending.append(contentsOf: bytes)
    var keys: [Key] = []
    var index = 0
    while index < pending.count {
      let more =
        if pasting {
          readPaste(at: &index, emit: { keys.append($0) })
        } else {
          readKey(at: &index, emit: { keys.append($0) })
        }
      if !more { break }
    }
    let rest = Array(pending[index...])
    Self.wipe(&pending)
    pending = rest
    return keys
  }

  /// What waiting bytes amount to when nothing more came in `escapeWait`: a lone Escape is `.escape`. An unfinished
  /// sequence or UTF-8 character is dropped, and an unfinished paste stays.
  mutating func flush() -> [Key] {
    if pasting { return [] }
    let lone = pending == [Self.escape]
    Self.wipe(&pending)
    pending = []
    return lone ? [.escape] : []
  }

  /// Overwrites and empties everything that the decoder holds, the waiting bytes and a paste in progress, and leaves it
  /// as new. The interface calls it when it ends, and before it stops on Control-Z.
  mutating func discard() {
    Self.wipe(&pending)
    Self.wipe(&pasted)
    pending = []
    pasted = []
    pasting = false
  }

  /// Reads what is at `index` outside a paste, moving `index` past it. Returns false when the bytes there are not all
  /// in yet, leaving `index` at their start.
  private mutating func readKey(at index: inout Int, emit: (Key) -> Void) -> Bool {
    let byte = pending[index]
    switch byte {
    case Self.escape:
      return readEscape(at: &index, emit: emit)
    case 0x0A, 0x0D:
      emit(.enter)
    case 0x09:
      emit(.tab)
    case 0x08, 0x7F:
      emit(.backspace)
    case 0x01...0x1A:
      emit(.control(Character(Unicode.Scalar(byte + 0x60))))
    case 0x00, 0x1C...0x1F:
      break
    case 0x20...0x7E:
      emit(.character(Character(Unicode.Scalar(byte))))
    default:
      return readCharacter(at: &index, emit: emit)
    }
    index += 1
    return true
  }

  /// Reads a sequence that starts with Escape.
  private mutating func readEscape(at index: inout Int, emit: (Key) -> Void) -> Bool {
    guard index + 1 < pending.count else { return false }
    switch pending[index + 1] {
    case 0x5B:
      var end = index + 2
      while end < pending.count, (0x20...0x3F).contains(pending[end]) { end += 1 }
      guard end < pending.count else { return false }
      let final = pending[end]
      guard (0x40...0x7E).contains(final) else {
        index = end
        return true
      }
      let parameters = pending[(index + 2)..<end]
      index = end + 1
      readCSI(final: final, parameters: parameters, emit: emit)
    case 0x4F:
      guard index + 2 < pending.count else { return false }
      if let key = Self.letterKey(pending[index + 2]) { emit(key) }
      index += 3
    default:
      index += 2
    }
    return true
  }

  /// Turns a finished `ESC[` sequence into its key, or starts a paste on `200~`. A sequence that names nothing here is
  /// dropped.
  private mutating func readCSI(final: UInt8, parameters: ArraySlice<UInt8>, emit: (Key) -> Void) {
    guard final == 0x7E else {
      if final == 0x5A {
        emit(.backTab)
      } else if let key = Self.letterKey(final) {
        emit(key)
      }
      return
    }
    let first = parameters.prefix { $0 != 0x3B }.reduce(into: 0) { number, digit in
      if (0x30...0x39).contains(digit) { number = min(number * 10 + Int(digit - 0x30), 1000) }
    }
    switch first {
    case 1, 7: emit(.home)
    case 4, 8: emit(.end)
    case 3: emit(.delete)
    case 5: emit(.pageUp)
    case 6: emit(.pageDown)
    case 200: pasting = true
    default: break
    }
  }

  /// The key that the final byte of an arrow, Home or End sequence names, in the CSI and SS3 forms alike.
  private static func letterKey(_ byte: UInt8) -> Key? {
    switch byte {
    case 0x41: .up
    case 0x42: .down
    case 0x43: .right
    case 0x44: .left
    case 0x48: .home
    case 0x46: .end
    default: nil
    }
  }

  /// Reads one UTF-8 character that starts with a byte of 0x80 or more. An invalid byte is dropped.
  private mutating func readCharacter(at index: inout Int, emit: (Key) -> Void) -> Bool {
    let lead = pending[index]
    let length: Int
    let minimum: UInt32
    switch lead {
    case 0xC2...0xDF: (length, minimum) = (2, 0x80)
    case 0xE0...0xEF: (length, minimum) = (3, 0x800)
    case 0xF0...0xF4: (length, minimum) = (4, 0x10000)
    default:
      index += 1
      return true
    }
    var value = UInt32(lead) & (0xFF >> UInt32(length + 1))
    for offset in 1..<length {
      guard index + offset < pending.count else { return false }
      let next = pending[index + offset]
      guard next & 0xC0 == 0x80 else {
        index += offset
        return true
      }
      value = value << 6 | UInt32(next & 0x3F)
    }
    index += length
    if value >= minimum, let scalar = Unicode.Scalar(value), scalar.properties.generalCategory != .control {
      emit(.character(Character(scalar)))
    }
    return true
  }

  /// Takes what a paste brought, up to its end marker, which ends it. Returns false when what is left is all, or the
  /// start of the end marker.
  private mutating func readPaste(at index: inout Int, emit: (Key) -> Void) -> Bool {
    let marker = Self.pasteEnd
    let count = pending.count
    var start = index
    while start + marker.count <= count, !pending[start...].starts(with: marker) { start += 1 }
    if start + marker.count <= count {
      pasted.append(contentsOf: pending[index..<start])
      index = start + marker.count
      let whole = pasted
      pasted = []
      pasting = false
      emit(.paste(whole))
      return true
    }
    var keep = min(marker.count - 1, count - index)
    while keep > 0, !pending[(count - keep)...].elementsEqual(marker.prefix(keep)) { keep -= 1 }
    pasted.append(contentsOf: pending[index..<(count - keep)])
    index = count - keep
    return false
  }

  /// Overwrites `bytes` with zeros, in a way the compiler may not drop.
  private static func wipe(_ bytes: inout [UInt8]) {
    bytes.withUnsafeMutableBytes { buffer in
      if let base = buffer.baseAddress { _ = memset_s(base, buffer.count, 0, buffer.count) }
    }
  }
}
