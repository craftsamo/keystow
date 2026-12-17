import KeystowCore

/// The parts of the interface that cover the tree and the item, or the whole screen (decision 0008): the list of keys,
/// the list of problems, a message of several lines, and the message that the terminal is too small.
extension InterfaceView {
  /// What a terminal that is too small shows.
  private static let tooSmallText = "the terminal is too small"

  /// The bottom line while the list of keys shows.
  private static let helpClosesText = " ↑ ↓ scroll  any other key closes"

  /// The bottom line while the list of problems shows.
  private static let problemsKeysText = " enter go to the item  esc close"

  /// What a problem's line starts with, which the list of problems leaves out.
  private static let problemPrefix = "problem: "

  /// What the box of a removal says when no item refers to the item.
  private static let noReferrersText = "no item refers to it"

  /// What the box of a removal says before the items that refer to the item.
  private static let referrersText = "referred to by:"

  /// What the box of a removal and the bottom line offer.
  private static let removalKeysText = "y remove  n cancel"

  /// What the bottom line says while the item is being removed.
  private static let removingText = " removing…"

  /// What the last line of the box of a message says while lines are hidden above or below.
  private static let moreText = "↑ ↓ more"

  /// The title of the box that a message of several lines shows in.
  private static let messageBoxTitle = "messages"

  /// The gap between the two columns of the list of keys.
  private static let columnGap = 2

  /// The blank cells between a box's frame and its text, on each side.
  private static let margin = 1

  /// The least width of a box, so that its title shows.
  private static let minimumOverlayWidth = 20

  /// The cells that the frame of a box takes in its top line besides the title: its corners, and the marks next to it.
  private static let titleFrameCells = 6

  /// The lines of a box's frame, its top and its bottom.
  private static let boxFrameLines = 2

  /// The lines of the box of a removal that the items leave no room for: the first line, the blank line and the keys.
  private static let removalFixedLines = 3

  /// Each key that works now, and what it does.
  private static let keys: [(key: String, does: String)] = [
    ("↑ ↓  k j", "moves in the tree, or in the item"),
    ("Page Up  Page Down", "moves by a page"),
    ("Home  End", "goes to the top, or the bottom"),
    ("→  l", "opens a folder"),
    ("←  h", "closes a folder, or goes to the folder above"),
    ("Tab", "goes between the tree and the item"),
    ("Enter", "opens a folder or shows the item; goes to the item of a problem"),
    ("Escape", "goes back, ends a filter, closes a list"),
    ("/", "narrows the tree to the names that hold the text"),
    ("/  then Enter", "keeps the filter"),
    ("/  then Escape", "clears the filter"),
    ("c", "lists the problems that check finds"),
    ("n", "stores a new item"),
    ("v", "gives the item a new value"),
    ("e", "changes the item's fields, references and exposure"),
    ("m", "renames the item, or the folder with every item under it"),
    ("d", "removes the item, once you confirm it"),
    ("y", "copies the item's value to the clipboard, after a touch"),
    ("o", "opens the item's url in the browser"),
    ("r", "reads the store again"),
    ("?", "lists every key"),
    ("q", "leaves the interface"),
    ("Control-C", "leaves the interface from anywhere"),
    ("Control-Z", "stops keystow; fg brings it back"),
  ]

  /// How many lines the list of keys has, so that the loop can call `state.limitHelpScroll(to:)`.
  static var helpLines: Int { keys.count }

  /// The screen of a terminal that is too small: nothing but the message, in the middle.
  static func drawTooSmall(on screen: inout Screen) {
    screen.fill(x: 0, y: 0, width: screen.columns, height: screen.lines, style: .plain)
    let width = min(CellWidth.of(tooSmallText), screen.columns)
    screen.put(tooSmallText, x: (screen.columns - width) / 2, y: screen.lines / 2, width: width)
  }

  /// The overlay of `state`, over the panes, and the bottom line that goes with it.
  static func drawOverlay(_ state: InterfaceState, on screen: inout Screen, layout: InterfaceLayout) {
    let bottom = screen.lines - 1
    screen.fill(x: 0, y: bottom, width: screen.columns, height: 1, style: .plain)
    switch state.overlay {
    case .help(let offset)?:
      let rows = keys.map { ($0.key, $0.does) }
      drawBox(title: "keys", rows: rows, selected: nil, offset: offset, on: &screen, layout: layout)
      screen.put(helpClosesText, x: 0, y: bottom)
    case .problems(let selected)?:
      let rows = state.snapshot.problems.map { problem -> (String, String) in
        let line = problem.line
        return (line.hasPrefix(problemPrefix) ? String(line.dropFirst(problemPrefix.count)) : line, "")
      }
      drawBox(title: "problems", rows: rows, selected: selected, offset: 0, on: &screen, layout: layout)
      screen.put(problemsKeysText, x: 0, y: bottom)
    case nil:
      break
    }
  }

  /// The box that asks whether to remove the item `name`, over the panes: the items that refer to it, which `rm` leaves
  /// pointing at nothing, and the keys. Names that do not fit are left out, with how many.
  static func drawRemoval(
    of name: ItemName, in state: InterfaceState, on screen: inout Screen, layout: InterfaceLayout
  ) {
    let referrers = (try? ItemDetails.of(name, among: state.snapshot.items))?.referredBy ?? []
    let room = max(1, layout.visibleRows - removalFixedLines)
    var rows = [(referrers.isEmpty ? noReferrersText : referrersText, "")]
    let shown = referrers.count > room ? room - 1 : referrers.count
    rows += referrers.prefix(shown).map { ($0.rawValue, "") }
    if shown < referrers.count { rows.append(("and \(referrers.count - shown) more", "")) }
    rows += [("", ""), (removalKeysText, "")]
    let bottom = screen.lines - 1
    screen.fill(x: 0, y: bottom, width: screen.columns, height: 1, style: .plain)
    drawBox(title: "remove \(name)?", rows: rows, selected: nil, offset: 0, on: &screen, layout: layout)
    if state.isSaving {
      screen.put(removingText, x: 0, y: bottom, style: TextStyle(dim: true))
    } else {
      screen.put(" " + removalKeysText, x: 0, y: bottom)
    }
  }

  /// The most that the box of `message` scrolls at `visibleRows` lines, which are all it has: none when its lines fit,
  /// and otherwise the hidden ones, less the line that says that there are some.
  static func messageScrollLimit(of message: InterfaceMessage?, visibleRows: Int) -> Int {
    guard let count = message?.lines.count, count > visibleRows else { return 0 }
    return count - (visibleRows - 1)
  }

  /// The box over the panes that says what a change said in several lines, one on each line, cut to the width of the
  /// box. Where the lines do not fit, those from line `scroll` on show, and the last line of the box says `↑ ↓ more`.
  /// It stays until a key that does not scroll it.
  static func drawMessageBox(
    _ message: InterfaceMessage, scroll: Int, on screen: inout Screen, layout: InterfaceLayout
  ) {
    let fits = message.lines.count <= layout.visibleRows
    let start = fits ? 0 : min(scroll, messageScrollLimit(of: message, visibleRows: layout.visibleRows))
    var rows = message.lines.map { ($0, "") }
    if !fits { rows = Array(rows[start..<(start + layout.visibleRows - 1)]) + [(moreText, "")] }
    drawBox(
      title: messageBoxTitle, rows: rows, selected: nil, offset: 0, dimsLast: !fits, on: &screen, layout: layout)
  }

  /// A frame in the middle of the panes that lists `rows`: a text, and where the second is not empty, a second text in
  /// a column of its own. The row `selected` is drawn in reverse. Rows that do not fit are cut off at the bottom, or at
  /// the top when the selected one would not show; with none selected the list starts at the row `offset`.
  private static func drawBox(
    title: String, rows: [(String, String)], selected: Int?, offset: Int, dimsLast: Bool = false,
    on screen: inout Screen, layout: InterfaceLayout
  ) {
    let firstWidth = rows.map { CellWidth.of($0.0) }.max() ?? 0
    let hasSecond = rows.contains { !$0.1.isEmpty }
    let secondWidth = rows.map { CellWidth.of($0.1) }.max() ?? 0
    let contentWidth = firstWidth + (hasSecond ? columnGap + secondWidth : 0)
    // The title shows whole where it can: the frame takes 6 cells besides it.
    let width = min(
      screen.columns, max(minimumOverlayWidth, contentWidth + 2 * (margin + 1), CellWidth.of(title) + titleFrameCells))
    let visible = max(0, min(rows.count, layout.visibleRows))
    let height = visible + boxFrameLines
    let x = (screen.columns - width) / 2
    let y = layout.paneTop + (layout.paneHeight - height) / 2
    screen.fill(x: x, y: y, width: width, height: height, style: .plain)
    screen.frame(x: x, y: y, width: width, height: height, title: title, style: .plain)
    let top = max(0, min(selected.map { $0 - visible + 1 } ?? offset, rows.count - visible))
    let innerWidth = width - 2
    for line in 0..<visible {
      let index = top + line
      let row = y + 1 + line
      var style = TextStyle.plain
      style.dim = dimsLast && index == rows.count - 1
      if index == selected {
        style.reverse = true
        screen.fill(x: x + 1, y: row, width: innerWidth, height: 1, style: style)
      }
      let used = screen.put(rows[index].0, x: x + 1 + margin, y: row, width: innerWidth - 2 * margin, style: style)
      guard hasSecond else { continue }
      let secondX = x + 1 + margin + max(used, firstWidth) + columnGap
      screen.put(rows[index].1, x: secondX, y: row, width: x + 1 + innerWidth - margin - secondX, style: style)
    }
  }
}
