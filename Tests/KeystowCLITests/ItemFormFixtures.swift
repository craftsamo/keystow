@testable import KeystowCLI

extension String {
  /// How many times `piece` is in the text, none of them overlapping.
  func occurrences(of piece: String) -> Int {
    split(separator: piece, omittingEmptySubsequences: false).count - 1
  }

  /// Every piece of the text of at least `length` characters, the whole text among them: what a screen must not hold
  /// of a value.
  func pieces(atLeast length: Int = 3) -> [String] {
    let characters = Array(self)
    return (length...max(length, characters.count)).flatMap { size in
      characters.indices.dropLast(size - 1).map { String(characters[$0..<($0 + size)]) }
    }
  }
}

extension ItemForm {
  /// Moves the focus to `row` with Up and Down.
  mutating func moveFocus(to row: RowID) {
    while let at = rows.firstIndex(of: focus), let target = rows.firstIndex(of: row), at != target {
      _ = handle(target > at ? .down : .up)
    }
  }

  /// Types `text` into the focused row, a character at a time.
  mutating func typeText(_ text: String) {
    for character in text { _ = handle(.character(character)) }
  }

  /// Types `text` into `row`.
  mutating func fill(_ row: RowID, with text: String) {
    moveFocus(to: row)
    typeText(text)
  }
}
