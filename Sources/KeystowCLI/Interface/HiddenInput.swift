import KeystowCore

/// The bytes of a value that is typed or pasted, shown as nothing (decision 0008: "The value"). It is never a String,
/// never shows a character or a length, and tells only whether something was typed. It prints, dumps and reflects as
/// `<value>`.
///
/// The bytes are one `SecretBytes`, which only this input holds: they are overwritten when they shrink, when they grow
/// into new storage, when the value is emptied and by `wipe()`. A copy of the input shares the buffer until one of them
/// changes it, and then takes a buffer of its own; `wipe()` overwrites the shared one. What stays out of reach is named
/// at `wipe()`.
struct HiddenInput: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
  /// Why a paste of several lines is refused. `set NAME` stands where the command that takes the value goes, for the
  /// caller to fill in.
  static let severalLinesRefusal = "a value of several lines comes on standard input: keystow set NAME"
  /// Why a paste of more than `KeyDecoder.pasteLimit` bytes is refused.
  static let tooLargeRefusal = "the paste is too large for a value"
  /// What is wrong with a value that bytes no key could be made of were typed into, as `refusal` says it.
  static let invalidRefusal = "holds a character that a value cannot hold"

  private static let lineFeed = UInt8(ascii: "\n")
  private static let carriageReturn = UInt8(ascii: "\r")

  private var bytes = SecretBytes()

  /// Whether bytes that no key could be made of, or a paste that was not text, came since the value was last emptied.
  /// They are dropped, so the value is not what was typed and cannot be saved.
  private var holdsDropped = false

  /// Whether nothing was typed, which is all the field shows. A value that dropped bytes is not empty until it is.
  var isEmpty: Bool { bytes.isEmpty && !holdsDropped }

  /// What is wrong with the value as typed, when something is: it dropped bytes. An empty value is not named here.
  var refusal: String? { holdsDropped ? Self.invalidRefusal : nil }

  var description: String { "<value>" }
  var debugDescription: String { "<value>" }
  var customMirror: Mirror { Mirror(self, children: [:]) }

  /// Changes the value by `key`. A printable character appends its UTF-8 bytes. Backspace removes the last whole
  /// character, and Control-U empties the value and its refusal.
  ///
  /// A paste is appended whole, but for the line ending that ends it, when it is its only one: LF, CR or CRLF. A paste
  /// with any other line break, and one that is too large, are refused and nothing is appended. A paste that holds a NUL
  /// or is not UTF-8, and `.invalid`, mark the value as refused until Control-U or `wipe()` empties it; Backspace does
  /// not, as what was dropped cannot be told from what remains. Any other key is `.ignored`.
  ///
  /// A paste's buffer is the input's from the moment it is given: it is wiped once its bytes are copied, or refused.
  mutating func handle(_ key: Key) -> InputResult {
    switch key {
    case .character(let character):
      append(character.utf8)
    case .backspace:
      removeLastCharacter()
    case .control("u"):
      wipe()
    case .paste(let pasted):
      return take(pasted)
    case .pasteTooLarge:
      return .refused(Self.tooLargeRefusal)
    case .invalid:
      holdsDropped = true
    default:
      return .ignored
    }
    return .taken
  }

  /// The value, checked as `set` checks it: not empty, no NUL character, UTF-8. It is a copy of the bytes, so `wipe()`
  /// leaves it as it is.
  func value() throws -> SecretValue {
    guard !holdsDropped else { throw KeystowError.valueRefused(reason: Self.invalidRefusal) }
    return try bytes.secretValue()
  }

  /// A copy of the bytes in a buffer of its own, which the caller owns and wipes, for a change that stores them while the
  /// input keeps its value. It is not checked: the thread that stores makes the value of it, as `set` does.
  func copyOfBytes() throws -> SecretBytes {
    guard !holdsDropped else { throw KeystowError.valueRefused(reason: Self.invalidRefusal) }
    return bytes.withBytes { SecretBytes(copying: $0) }
  }

  /// Overwrites every byte that the value held, and empties it and its refusal.
  ///
  /// What may remain in memory is what Swift made of the bytes outside the buffer. `value()` and `copyOfBytes()` hand
  /// out copies that are the caller's to keep, and a `SecretValue` cannot be overwritten. The decoder's pending bytes,
  /// and the bytes that the terminal was read into, are the decoder's and the loop's; a copy that was made on the way,
  /// and the pages that freed memory leaves behind, are beyond what Swift lets a program reach.
  mutating func wipe() {
    bytes.wipe()
    holdsDropped = false
  }

  /// Takes what a paste brought, and wipes it.
  private mutating func take(_ pasted: SecretBytes) -> InputResult {
    defer { pasted.wipe() }
    return pasted.withBytes { buffer -> InputResult in
      var end = buffer.count
      if buffer.last == Self.lineFeed {
        end -= 1
        if end > 0, buffer[end - 1] == Self.carriageReturn { end -= 1 }
      } else if buffer.last == Self.carriageReturn {
        end -= 1
      }
      let body = buffer[..<end]
      guard !body.contains(where: { $0 == Self.lineFeed || $0 == Self.carriageReturn }) else {
        return .refused(Self.severalLinesRefusal)
      }
      guard !body.contains(0), SecretValue.isValidUTF8(body) else {
        holdsDropped = true
        return .taken
      }
      append(body)
      return .taken
    }
  }

  /// Appends `added` to a buffer that this input alone holds.
  private mutating func append(_ added: some Collection<UInt8>) {
    own()
    bytes.append(contentsOf: added)
  }

  /// Removes the bytes of the last character, each overwritten as it goes.
  private mutating func removeLastCharacter() {
    let length = bytes.withBytes { buffer in
      var length = 0
      while let last = buffer.dropLast(length).last {
        length += 1
        if last & 0xC0 != 0x80 { break }
      }
      return length
    }
    own()
    bytes.removeLast(length)
  }

  /// Takes a buffer of its own when a copy of this input shares the buffer, so that a change is not seen by the copy.
  private mutating func own() {
    if !isKnownUniquelyReferenced(&bytes) { bytes = bytes.withBytes { SecretBytes(copying: $0) } }
  }
}
