@testable import KeystowCLI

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
