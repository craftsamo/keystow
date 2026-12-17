/// What an input did with a key.
enum InputResult: Equatable, Sendable {
  /// The input took the key, as an edit or a move of its cursor, even when nothing changed.
  case taken
  /// The key is not the input's: whoever holds the input acts on it, as a form moves on at Enter.
  case ignored
  /// The input took the key and refused it, for this reason, which is shown to the person. Nothing changed.
  case refused(String)
}

/// One line of text with a cursor, edited by keys (decision 0008: "Forms"). It touches no terminal.
struct TextInput: Equatable, Sendable {
  /// Why a paste of several lines, or one that is too large, is refused.
  static let oneLineRefusal = "a field holds one line"
  /// Why a paste with a control character, or bytes that no key could be made of, is refused.
  static let controlCharacterRefusal = "a field holds no control character"

  /// The text typed so far.
  private(set) var text: String

  /// Where the cursor stands, counted in Characters from the start of `text`: from 0 to its length.
  private(set) var cursor: Int

  /// An input that holds `text`, with the cursor at its end.
  init(_ text: String = "") {
    self.text = text
    cursor = text.count
  }

  var isEmpty: Bool { text.isEmpty }

  /// Changes the input by `key`. Printable characters insert at the cursor; Backspace and Delete remove the character
  /// before and at it; the arrows, Home, End, Control-A and Control-E move it; Control-U empties the line. A paste of one
  /// line, whose single trailing newline is dropped, inserts its text. A paste of several lines or with a control
  /// character, one that is too large and bytes that no key could be made of are refused, and the text stays as it was.
  /// A paste's buffer is wiped whatever is done with it. Any other key is `.ignored`.
  mutating func handle(_ key: Key) -> InputResult {
    switch key {
    case .character(let character):
      insert(String(character))
    case .backspace:
      guard cursor > 0 else { break }
      cursor -= 1
      text.remove(at: index(cursor))
    case .delete:
      guard cursor < text.count else { break }
      text.remove(at: index(cursor))
    case .left:
      cursor = max(0, cursor - 1)
    case .right:
      cursor = min(text.count, cursor + 1)
    case .home, .control("a"):
      cursor = 0
    case .end, .control("e"):
      cursor = text.count
    case .control("u"):
      text = ""
      cursor = 0
    case .paste(let bytes):
      return paste(bytes)
    case .pasteTooLarge:
      return .refused(Self.oneLineRefusal)
    case .invalid:
      return .refused(Self.controlCharacterRefusal)
    default:
      return .ignored
    }
    return .taken
  }

  /// Inserts what a paste brought: one line with no control character, and a single newline after it, which is
  /// dropped. The paste's buffer is wiped once it is read, as the text of a field is shown but a paste may have been
  /// meant for a value.
  private mutating func paste(_ bytes: SecretBytes) -> InputResult {
    defer { bytes.wipe() }
    guard var pasted = bytes.withBytes({ String(validating: $0, as: UTF8.self) }) else {
      return .refused(Self.controlCharacterRefusal)
    }
    if pasted.last?.isNewline == true { pasted.removeLast() }
    guard !pasted.contains(where: \.isNewline) else { return .refused(Self.oneLineRefusal) }
    guard !pasted.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else {
      return .refused(Self.controlCharacterRefusal)
    }
    insert(pasted)
    return .taken
  }

  /// Inserts `string` at the cursor and moves the cursor past it. A scalar that joins the character before it adds no
  /// character, so the cursor moves by what the count of characters grew by.
  private mutating func insert(_ string: String) {
    let before = text.count
    text.insert(contentsOf: string, at: index(cursor))
    cursor += text.count - before
  }

  private func index(_ offset: Int) -> String.Index {
    text.index(text.startIndex, offsetBy: offset)
  }
}
