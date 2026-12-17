import Darwin
import KeystowCore

/// The bytes of a value that is typed or pasted, shown as nothing (decision 0008: "The value"). It is never a String,
/// never shows a character or a length, and tells only whether something was typed. It prints, dumps and reflects as
/// `<value>`.
///
/// What it holds is overwritten when it shrinks, when it grows into new storage, when it is emptied and by `wipe()`.
/// What stays out of its reach is named at `wipe()`.
struct HiddenInput: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
  /// Why a paste of several lines is refused. `NAME` stands where the item's name goes, for the caller to fill in.
  static let severalLinesRefusal = "a value of several lines comes on standard input: keystow set NAME"
  /// Why a paste of more than `KeyDecoder.pasteLimit` bytes is refused.
  static let tooLargeRefusal = "the paste is too large for a value"
  /// What is wrong with a value that bytes no key could be made of were typed into, as `refusal` says it.
  static let invalidRefusal = "holds a character that a value cannot hold"

  /// The least room that the first byte reserves, so that a short value is not moved over and over as it grows.
  private static let minimumCapacity = 256

  private static let lineFeed = UInt8(ascii: "\n")
  private static let carriageReturn = UInt8(ascii: "\r")

  /// The bits of a UTF-8 byte that say whether it continues a character, and what they hold when it does.
  private static let continuationMask: UInt8 = 0xC0
  private static let continuationBits: UInt8 = 0x80

  private var bytes: [UInt8] = []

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
  /// A paste's bytes belong to the key, and the caller passes them on: they are overwritten once copied, in the storage
  /// that every copy of the array shares, so a copy that the caller kept reads as zeros.
  mutating func handle(_ key: Key) -> InputResult {
    switch key {
    case .character(let character):
      append(String(character).utf8)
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
    return try SecretValue(bytes.withUnsafeBufferPointer { Array($0) })
  }

  /// Overwrites every byte that the value held, and empties it and its refusal.
  ///
  /// What may remain in memory is what Swift made of the bytes outside this array. A typed character passes as a
  /// Character and a String before it is appended. `value()` hands out a copy that is the caller's to keep, and
  /// `SecretValue`'s own checks build a String of it, which is freed and not overwritten. The decoder's buffers, and a
  /// paste's bytes before they reach the form, are overwritten by the decoder and by `handle(_:)` as far as they are
  /// theirs, but a copy that was made on the way, and the pages that freed memory leaves behind, are beyond what Swift
  /// lets a program reach.
  mutating func wipe() {
    Self.overwrite(&bytes)
    bytes = []
    holdsDropped = false
  }

  /// Takes what a paste brought, and overwrites it.
  private mutating func take(_ pasted: [UInt8]) -> InputResult {
    defer { Self.overwriteShared(pasted) }
    var end = pasted.count
    if pasted.last == Self.lineFeed {
      end -= 1
      if end > 0, pasted[end - 1] == Self.carriageReturn { end -= 1 }
    } else if pasted.last == Self.carriageReturn {
      end -= 1
    }
    let body = pasted[..<end]
    guard !body.contains(where: { $0 == Self.lineFeed || $0 == Self.carriageReturn }) else {
      return .refused(Self.severalLinesRefusal)
    }
    guard !body.contains(0), Self.isUTF8(body) else {
      holdsDropped = true
      return .taken
    }
    append(body)
    return .taken
  }

  /// Appends `added`, moving to new storage first when it would not fit, so that the old storage is overwritten and not
  /// left behind by the array's own growth.
  private mutating func append<Added: Collection>(_ added: Added) where Added.Element == UInt8 {
    if bytes.count + added.count > bytes.capacity {
      var grown: [UInt8] = []
      grown.reserveCapacity(max(bytes.count + added.count, bytes.capacity * 2, Self.minimumCapacity))
      grown.append(contentsOf: bytes)
      Self.overwrite(&bytes)
      bytes = grown
    }
    bytes.append(contentsOf: added)
  }

  /// Removes the bytes of the last character, each overwritten as it goes.
  private mutating func removeLastCharacter() {
    while let last = bytes.last {
      bytes[bytes.count - 1] = 0
      bytes.removeLast()
      if last & Self.continuationMask != Self.continuationBits { break }
    }
  }

  private static func isUTF8(_ bytes: ArraySlice<UInt8>) -> Bool {
    var iterator = bytes.makeIterator()
    var parser = Unicode.UTF8.ForwardParser()
    while true {
      switch parser.parseScalar(from: &iterator) {
      case .valid: continue
      case .error: return false
      case .emptyInput: return true
      }
    }
  }

  /// Overwrites `bytes` with zeros, in a way the compiler may not drop. The array is this value's own, so the writes
  /// are made in place.
  private static func overwrite(_ bytes: inout [UInt8]) {
    bytes.withUnsafeMutableBytes { buffer in
      if let base = buffer.baseAddress { _ = memset_s(base, buffer.count, 0, buffer.count) }
    }
  }

  /// Overwrites the storage that `bytes` shares with every copy of it, which a mutation through the array could not
  /// reach, since it would copy the storage first. The storage of an array that Swift made on the heap is writable.
  private static func overwriteShared(_ bytes: [UInt8]) {
    bytes.withUnsafeBytes { buffer in
      guard let base = buffer.baseAddress, buffer.count > 0 else { return }
      _ = memset_s(UnsafeMutableRawPointer(mutating: base), buffer.count, 0, buffer.count)
    }
  }
}
