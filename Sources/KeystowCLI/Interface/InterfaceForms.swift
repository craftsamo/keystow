import KeystowCore

/// The form that covers the panes (decision 0008: "Forms"): its rows, the problem of the focused one, and the keys. It
/// shows no byte of a value, nor its length: the row of the value says only whether something was typed.
extension InterfaceView {
  /// The most cells that a form's frame takes.
  private static let maximumFormWidth = 72

  /// The columns that stay free of a form's frame, on both sides together.
  private static let formMargin = 4

  /// The lines of a form's frame besides its rows: its top and bottom, and the line of the problem or the message.
  private static let formFrameLines = 3

  /// The cells between the edge of a form's frame and its rows, which start with a mark for a problem.
  private static let formPadding = 1

  /// The cells that a form's frame takes on each side.
  private static let formBorder = 1

  /// The most cells that one character takes on a screen.
  private static let widestCharacter = 2

  /// The bottom line while a form is open.
  private static let formKeysText = " enter next  ctrl-s save  ctrl-r reference  esc cancel"

  /// The bottom line while the form of a move is open.
  private static let moveKeysText = " enter save  esc cancel"

  /// What the form's last line says while the change is made.
  private static let savingText = "saving…"

  /// What the form's last line and the bottom line say while a Touch ID dialog waits.
  private static let waitingText = "waiting for Touch ID…"

  /// What starts the text of a field that holds a reference.
  private static let referenceMark = "→ "

  /// What marks the side of a text field's text that is cut.
  private static let cutMark = "…"

  /// What the row of the value says while it takes no key, as another row has a problem.
  private static let lockedValueText = "fix the rows above first"

  /// What the row of the value says when something was typed.
  private static let typedText = "typed"

  /// What the row that adds a field says.
  private static let addFieldText = "+ add a field"

  /// What follows an exposure that the type gives.
  private static let defaultText = "  default"

  /// What a choice shows when none is made.
  private static let noChoiceText = "none"

  /// What the form of `state` draws, and where the cursor goes: in the focused row's text, and `nil` for a row that
  /// holds none, and while the change is made. The bottom line is the form's keys.
  static func drawForm(_ form: ItemForm, of state: InterfaceState, on screen: inout Screen, layout: InterfaceLayout)
    -> (x: Int, y: Int)?
  {
    let rows = form.rows
    let existing = Set(state.snapshot.items.map(\.name))
    let problems = form.problems(
      existing: existing, canSeal: state.canSeal, sealRefusal: state.sealRefusal.message,
      unreadable: state.unreadableNames)
    let valueIsLocked = form.valueIsLocked(existing: existing, canSeal: state.canSeal)
    let visible = max(1, min(rows.count, layout.paneHeight - formFrameLines))
    let width = min(maximumFormWidth, screen.columns - formMargin)
    let height = visible + formFrameLines
    let (x, y) = ((screen.columns - width) / 2, layout.paneTop + (layout.paneHeight - height) / 2)
    screen.fill(x: x, y: y, width: width, height: height, style: .plain)
    screen.frame(x: x, y: y, width: width, height: height, title: formTitle(form.kind), style: .plain)
    let lineX = x + formBorder + formPadding
    let lineWidth = width - 2 * (formBorder + formPadding)
    // The problem of the focused row is drawn in the frame when it fits, and otherwise in the bottom line, whole.
    let problem = problems[form.focus]
    let longProblem = problem.flatMap { CellWidth.of($0) > lineWidth ? $0 : nil }
    let bottom = screen.lines - 1
    screen.fill(x: 0, y: bottom, width: screen.columns, height: 1, style: .plain)
    // What the last key was refused for, or what the store refused the change for, is a line of its own, which the keys
    // give way to, so that it shows whole.
    if state.waitsForTouchID {
      screen.put(waitingText, x: 1, y: bottom, style: TextStyle(dim: true))
    } else if let message = form.message ?? longProblem {
      screen.put(message, x: 1, y: bottom, style: TextStyle(foreground: .red))
    } else {
      screen.put(formKeys(of: form.kind), x: 0, y: bottom)
    }
    let focused = rows.firstIndex(of: form.focus) ?? 0
    let top = max(0, min(focused - visible + 1, rows.count - visible))
    let inputX = x + formBorder + formPadding + keyColumnWidth
    let inputWidth = x + width - formBorder - formPadding - inputX
    var cursor: (x: Int, y: Int)?
    for line in 0..<visible {
      let row = rows[top + line]
      let rowY = y + formBorder + line
      var label = TextStyle.plain
      label.bold = row == form.focus
      if problems[row] != nil {
        screen.put(problemMark, x: x + formBorder, y: rowY, width: 1, style: TextStyle(foreground: .red))
      }
      screen.put(
        formLabel(of: row, in: form), x: x + formBorder + formPadding, y: rowY, width: keyColumnWidth - 1,
        style: label)
      let cursorX = drawInput(
        of: row, in: form, isLocked: valueIsLocked, at: inputX, y: rowY, width: inputWidth, on: &screen)
      if row == form.focus, let cursorX { cursor = (cursorX, rowY) }
    }
    if state.isSaving {
      let text = state.waitsForTouchID ? waitingText : savingText
      screen.put(text, x: lineX, y: y + height - 2, width: lineWidth, style: TextStyle(dim: true))
      return nil
    }
    if let problem, longProblem == nil {
      screen.put(problem, x: lineX, y: y + height - 2, width: lineWidth, style: TextStyle(foreground: .red))
    }
    return cursor
  }

  /// What the bottom line says while a form is open.
  private static func formKeys(of kind: ItemForm.Kind) -> String {
    switch kind {
    case .newItem, .newValue, .edit: formKeysText
    case .moveItem, .moveFolder: moveKeysText
    }
  }

  /// The title of a form's frame.
  private static func formTitle(_ kind: ItemForm.Kind) -> String {
    switch kind {
    case .newItem: "new item"
    case .newValue(let name): "new value for \(name)"
    case .edit(let name, _): "edit \(name)"
    case .moveItem(let name): "move \(name)"
    case .moveFolder(let folder): "move \(folder)"
    }
  }

  /// What names a row: the word for it, or for a field that has a row of its own its name. The text of a field with a
  /// name of the person's choosing names the row of what it holds.
  private static func formLabel(of row: RowID, in form: ItemForm) -> String {
    switch row {
    case .name: "name"
    case .type: "type"
    case .exposure: "exposure"
    case .field(let field): field.rawValue
    case .freeKey: "field"
    case .freeText(let id): form.input(of: .freeKey(id))?.text ?? ""
    case .addField: "add field"
    case .value: "value"
    }
  }

  /// The input of a row, from column `x` on line `y` in at most `width` cells. Returns the column where the cursor goes
  /// when the row is focused, which is `nil` for a row that holds no text.
  private static func drawInput(
    of row: RowID, in form: ItemForm, isLocked valueIsLocked: Bool, at x: Int, y: Int, width: Int,
    on screen: inout Screen
  ) -> Int? {
    let isFocused = row == form.focus
    switch row {
    case .type:
      drawChoice(form.type?.rawValue ?? noChoiceText, isFocused: isFocused, at: x, y: y, width: width, on: &screen)
    case .exposure:
      let used = drawChoice(form.exposure.rawValue, isFocused: isFocused, at: x, y: y, width: width, on: &screen)
      if form.exposureIsDefault {
        screen.put(defaultText, x: x + used, y: y, width: max(0, width - used), style: TextStyle(dim: true))
      }
    case .addField:
      screen.put(addFieldText, x: x, y: y, width: width, style: TextStyle(dim: true))
    case .value:
      guard !valueIsLocked else {
        screen.put(lockedValueText, x: x, y: y, width: width, style: TextStyle(dim: true))
        return nil
      }
      let used =
        form.valueInput.isEmpty ? 0 : screen.put(typedText, x: x, y: y, width: width, style: TextStyle(dim: true))
      return x + used
    case .name, .field, .freeKey, .freeText:
      guard let input = form.input(of: row) else { return nil }
      let isReference: Bool
      if case .freeKey = row { isReference = false } else { isReference = form.fieldKind(of: row) == .reference }
      var style = isReference ? TextStyle(foreground: .cyan) : TextStyle.plain
      style.dim = form.isLocked(row)
      let mark = isReference ? screen.put(referenceMark, x: x, y: y, width: width, style: style) : 0
      let room = max(0, width - mark)
      guard isFocused else {
        screen.put(input.text, x: x + mark, y: y, width: room, style: style)
        return nil
      }
      let shown = visiblePart(of: input, room: room)
      screen.put(shown.text, x: x + mark, y: y, width: room, style: style)
      return x + mark + shown.cursor
    }
    return nil
  }

  /// What a text field shows of `input` in `room` cells while it has the focus, and the cells from its start to the
  /// cursor. A text that fits shows whole, and the cursor may stand after its end. Otherwise the part around the cursor
  /// shows, about half of the room before it, with `…` at the side that is cut, so that the cursor stands on the
  /// character it is at.
  private static func visiblePart(of input: TextInput, room: Int) -> (text: String, cursor: Int) {
    let characters = Array(input.text)
    let widths = characters.map { min(CellWidth.of(String($0)), widestCharacter) }
    let (count, cursor) = (characters.count, input.cursor)
    func span(_ from: Int, _ to: Int) -> Int { widths[from..<to].reduce(0, +) }
    // The cells that the characters from `from` up to `to` take with the marks of the cut sides, and the cursor after
    // the end of the text.
    func cost(_ from: Int, _ to: Int) -> Int {
      (from > 0 ? 1 : 0) + span(from, to) + (to < count ? 1 : 0) + (to == count && cursor == count ? 1 : 0)
    }
    var (start, end) = (0, count)
    if cost(start, end) > room {
      start = cursor
      while start > 0, span(start - 1, cursor) <= room / 2 { start -= 1 }
      end = min(cursor + 1, count)
      while end < count, cost(start, end + 1) <= room { end += 1 }
      while start > 0, cost(start - 1, end) <= room { start -= 1 }
    }
    let text = (start > 0 ? cutMark : "") + String(characters[start..<end]) + (end < count ? cutMark : "")
    return (text, (start > 0 ? 1 : 0) + span(start, cursor))
  }

  /// A choice: its `text`, between `‹` and `›` while its row is focused. Returns the cells used.
  @discardableResult
  private static func drawChoice(
    _ text: String, isFocused: Bool, at x: Int, y: Int, width: Int, on screen: inout Screen
  ) -> Int {
    screen.put(isFocused ? "‹ \(text) ›" : text, x: x, y: y, width: width)
  }
}
