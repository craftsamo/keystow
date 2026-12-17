import KeystowCore

/// Draws the interface's state on a screen of cells (decision 0008). It writes nothing to the terminal; the loop hands
/// the screen to the renderer.
enum InterfaceView {
  /// The cells of the key column of the item's pane, which the value column follows, and of the labels of a form's rows.
  static let keyColumnWidth = 13

  /// The cells that a row of the tree keeps at its right end for the item's type.
  private static let typeColumnWidth = 12

  /// The bottom line while no message and no filter takes its place.
  private static let keysLine =
    " / filter  n new  v value  e edit  m move  d remove  y copy  o open  c check  r reload  ? keys  q quit"

  /// The unit that the bottom line counts a copied value's time in.
  private static let secondsUnit = "s"

  /// The bottom line until the first read of the store arrives.
  private static let readingText = " reading the store…"

  /// The start of the bottom line while the filter is typed, before its text.
  private static let filterPrompt = " filter: "

  /// What the bottom line says after the filter's text while it is typed.
  private static let filterHint = "  enter keep  esc clear"

  /// What the item's pane says for an item that this version cannot read.
  private static let unreadableItem = "this version of keystow cannot read this item"

  /// What a row of the tree shows in place of the type of an item that is not readable.
  private static let unreadableType = "unreadable"

  /// What marks, at the left edge of the tree, a row whose item has a problem, and a row of a form that has one.
  static let problemMark = "!"

  /// The cells that a row's folder marker or its blank takes, with the space after it.
  private static let markerWidth = 2

  /// The cells that a row of the tree is indented by for each folder above it.
  private static let indentWidth = 2

  /// The fewest cells that a name keeps when the marker next to it is given room first.
  private static let minimumCutWidth = 4

  /// The cells between the edge of the item's pane and its text, the frame included.
  private static let itemPadding = 2

  /// One line of the item's pane: a key and the parts of its value, each in its own style, which start at `column`.
  private struct ItemLine {
    var key: String
    var parts: [(text: String, style: TextStyle)]
    var column = keyColumnWidth

    init(key: String, parts: [(text: String, style: TextStyle)]) {
      self.key = key
      self.parts = parts
    }

    init(key: String, text: String) {
      self.init(key: key, parts: [(text, .plain)])
    }
  }

  /// The screen for `state` at `size`, and where the cursor goes: while the filter is typed, at the end of its text in
  /// the bottom line, and while a form is open, in the text of the row that has the focus; `nil` otherwise. `home` is
  /// the home directory, written `~` at the start of the store's path.
  static func draw(_ state: InterfaceState, size: TerminalSession.Size, home: String?) -> (
    screen: Screen, cursor: (x: Int, y: Int)?
  ) {
    var screen = Screen(columns: size.columns, lines: size.lines)
    let layout = InterfaceLayout(size: size)
    guard !layout.isTooSmall else {
      drawTooSmall(on: &screen)
      return (screen, nil)
    }
    drawTopLine(state, home: home, on: &screen)
    if let form = state.form {
      let cursor = drawForm(form, of: state, on: &screen, layout: layout)
      return (screen, cursor)
    }
    if let name = state.removal {
      drawRemoval(of: name, in: state, on: &screen, layout: layout)
      return (screen, nil)
    }
    if state.overlay != nil {
      drawOverlay(state, on: &screen, layout: layout)
      return (screen, nil)
    }
    if layout.isSideBySide || !state.showsItem { drawTree(state, layout: layout, on: &screen) }
    if layout.isSideBySide || state.showsItem { drawItem(state, layout: layout, on: &screen) }
    let cursor = drawBottomLine(state, on: &screen)
    if let message = state.message, message.lines.count > 1 {
      drawMessageBox(message, scroll: state.messageScroll, on: &screen, layout: layout)
    }
    return (screen, cursor)
  }

  /// How many lines the selected item's pane needs, so that the loop can call `state.limitItemScroll(to:)`.
  static func itemLines(_ state: InterfaceState) -> Int {
    content(of: state).count
  }

  // MARK: Top line

  /// The top line: the name, the store's path, its state, and in red how many problems `check` finds. Until the store
  /// is read, the name alone.
  private static func drawTopLine(_ state: InterfaceState, home: String?, on screen: inout Screen) {
    let snapshot = state.snapshot
    var bold = TextStyle.plain
    bold.bold = true
    var x = screen.put(" keystow ", x: 0, y: 0, style: bold)
    guard !state.isReading else { return }
    let stateText = "  " + snapshot.state.rawValue
    let problemsText = snapshot.problems.isEmpty ? "" : "  ! \(snapshot.problems.count)"
    // The path is cut first: the state and the number of problems are what the line is read for.
    let pathRoom = screen.columns - x - CellWidth.of(stateText) - CellWidth.of(problemsText)
    x += screen.put(displayPath(snapshot.path, home: home), x: x, y: 0, width: max(0, pathRoom))
    x += screen.put(stateText, x: x, y: 0)
    screen.put(problemsText, x: x, y: 0, style: TextStyle(foreground: .red))
  }

  /// `path` with `home` at its start written `~`.
  private static func displayPath(_ path: String, home: String?) -> String {
    guard var home, !home.isEmpty else { return path }
    while home.count > 1, home.hasSuffix("/") { home.removeLast() }
    if path == home { return "~" }
    return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
  }

  // MARK: Tree

  /// The tree's pane: its frame, and the rows from `state.treeTop` on, or the reason that there are none.
  private static func drawTree(_ state: InterfaceState, layout: InterfaceLayout, on screen: inout Screen) {
    let title = state.filter.isEmpty ? "items" : "items (filter: \(state.filter))"
    screen.frame(
      x: 0, y: layout.paneTop, width: layout.treeWidth, height: layout.paneHeight, title: title, style: .plain)
    let rows = state.rows
    let inner = (x: 1, width: layout.treeWidth - 2)
    guard !rows.isEmpty else {
      screen.put(
        emptyTreeText(state), x: inner.x + 1, y: layout.paneTop + 1, width: inner.width - 1,
        style: TextStyle(dim: true))
      return
    }
    let hasKeys = !layout.isSideBySide || state.focus == .tree
    let selected = state.selectedRow
    for line in 0..<layout.visibleRows {
      let index = state.treeTop + line
      guard index < rows.count else { break }
      var base = TextStyle.plain
      if index == selected {
        base.reverse = hasKeys
        base.bold = !hasKeys
        screen.fill(x: inner.x, y: layout.paneTop + 1 + line, width: inner.width, height: 1, style: base)
      }
      drawRow(rows[index], y: layout.paneTop + 1 + line, inner: inner, base: base, on: &screen)
    }
  }

  /// Why the tree has no rows.
  private static func emptyTreeText(_ state: InterfaceState) -> String {
    if state.isReading { return "" }
    if !state.filter.isEmpty { return "no item matches" }
    return state.snapshot.state == .unavailable ? "the store is unavailable" : "no items yet"
  }

  /// One row of the tree on line `y`, in `base` style: the last part of its name, indented by its depth, and for an item
  /// its type at the right end, where there is room.
  private static func drawRow(
    _ row: TreeRow, y: Int, inner: (x: Int, width: Int), base: TextStyle, on screen: inout Screen
  ) {
    let rightEdge = inner.x + inner.width
    let nameX = inner.x + 1 + indentWidth * row.depth
    switch row {
    case .folder(let folder, _, let isOpen):
      var style = base
      style.bold = true
      let name = folder.path.split(separator: "/").last.map(String.init) ?? ""
      screen.put("\(isOpen ? "▾" : "▸") \(name)/", x: nameX, y: y, width: rightEdge - nameX, style: style)
    case .item(let name, _, let type, let isReadable, let hasProblem):
      if hasProblem {
        var style = base
        style.foreground = .red
        screen.put(problemMark, x: inner.x, y: y, width: 1, style: style)
      }
      let itemX = nameX + markerWidth
      let last = name.rawValue.split(separator: "/").last.map(String.init) ?? ""
      let typeText = isReadable ? type?.rawValue : unreadableType
      let reservedX = typeText.flatMap { reservedTypeStart($0, itemX: itemX, rightEdge: rightEdge) }
      let used = screen.put(
        last, x: itemX, y: y, width: reservedX.map { $0 - 1 - itemX } ?? rightEdge - itemX, style: base)
      guard let typeText else { return }
      let typeX = reservedX ?? itemX + used + 1
      var style = base
      style.dim = true
      screen.put(typeText, x: typeX, y: y, width: rightEdge - typeX, style: style)
    }
  }

  /// Where the type of an item starts in its row, kept free of the name, which is cut first: in the column of types
  /// when the name keeps `minimumCutWidth` cells before it, and otherwise at the right end, as far left as the type
  /// needs. `nil` when the row is too narrow for either, and the name goes first.
  private static func reservedTypeStart(_ typeText: String, itemX: Int, rightEdge: Int) -> Int? {
    let column = rightEdge - typeColumnWidth
    if column - 1 - itemX >= minimumCutWidth { return column }
    let own = rightEdge - min(CellWidth.of(typeText), typeColumnWidth)
    return own - 1 - itemX >= minimumCutWidth ? own : nil
  }

  // MARK: Item

  /// The item's pane: its frame, and the lines of `content(of:)` from `state.itemScroll` on.
  private static func drawItem(_ state: InterfaceState, layout: InterfaceLayout, on screen: inout Screen) {
    screen.frame(
      x: layout.itemX, y: layout.paneTop, width: layout.itemWidth, height: layout.paneHeight,
      title: itemTitle(state), style: .plain)
    let lines = content(of: state)
    let x = layout.itemX + itemPadding
    let width = layout.itemWidth - 2 * itemPadding
    for row in 0..<layout.visibleRows {
      let index = state.itemScroll + row
      guard index < lines.count else { break }
      let y = layout.paneTop + 1 + row
      let line = lines[index]
      screen.put(line.key, x: x, y: y, width: min(keyColumnWidth - 1, width))
      var column = line.column
      for (index, part) in line.parts.enumerated() where column < width {
        let room = width - column
        let partRoom = index == 0 ? roomBeforeTheMarkers(of: line, in: room) : room
        column += screen.put(part.text, x: x + column, y: y, width: partRoom, style: part.style)
      }
    }
  }

  /// The cells that the first part of `line` takes out of `room`, leaving the parts after it, such as `missing`, their
  /// own cells as long as it keeps `minimumCutWidth` of them.
  private static func roomBeforeTheMarkers(of line: ItemLine, in room: Int) -> Int {
    let markers = line.parts.dropFirst().reduce(0) { $0 + CellWidth.of($1.text) }
    return room - markers >= minimumCutWidth ? room - markers : room
  }

  /// The title of the item's pane: the name of the selected item or the path of the selected folder.
  private static func itemTitle(_ state: InterfaceState) -> String? {
    switch state.selected {
    case .item(let name)?: name.rawValue
    case .folder(let folder)?: folder.description
    case nil: nil
    }
  }

  /// The lines of the selected item's pane: what `show` prints, with a folder's path and size for a folder.
  private static func content(of state: InterfaceState) -> [ItemLine] {
    if let details = state.selectedDetails { return content(of: details) }
    guard case .folder(let folder)? = state.selected else { return [] }
    let count = state.snapshot.items.filter { folder.contains($0.name) }.count
    return [ItemLine(key: "folder", text: folder.description), ItemLine(key: "items", text: String(count))]
  }

  /// The lines for an item: its exposure, its fields (the well-known ones first, then the others by key), and after a
  /// blank line what refers to it and when it was created and modified.
  private static func content(of details: ItemDetails) -> [ItemLine] {
    guard let document = details.item.document else {
      var line = ItemLine(key: "", text: unreadableItem)
      line.column = 0
      return [line]
    }
    var lines = [ItemLine(key: "exposure", text: document.exposure.rawValue)]
    let wellKnown = WellKnownField.allCases.map(FieldKey.init)
    let freeForm = document.fields.keys.filter { $0.wellKnown == nil }.sorted()
    for key in wellKnown + freeForm {
      switch document.fields[key] {
      case .text(let text)?:
        lines.append(ItemLine(key: key.rawValue, text: text))
      case .reference(let target)?:
        var parts: [(text: String, style: TextStyle)] = [("→ \(target)", TextStyle(foreground: .cyan))]
        if !details.existing.contains(target) { parts.append(("  missing", TextStyle(foreground: .red))) }
        lines.append(ItemLine(key: key.rawValue, parts: parts))
      case nil:
        break
      }
    }
    var trailing: [ItemLine] = []
    for (index, name) in details.referredBy.enumerated() {
      trailing.append(ItemLine(key: index == 0 ? "referred by" : "", text: name.rawValue))
    }
    if let created = details.item.created {
      trailing.append(ItemLine(key: "created", text: JSONOutput.timestamp(created)))
    }
    if let modified = details.item.modified {
      trailing.append(ItemLine(key: "modified", text: JSONOutput.timestamp(modified)))
    }
    if !trailing.isEmpty { lines.append(ItemLine(key: "", parts: [])) }
    return lines + trailing
  }

  // MARK: Bottom line

  /// Draws the bottom line and returns where the cursor goes, when the filter is typed. In its place, while a copy
  /// waits for its dialog it says so, and while a copied value is held it says which, and how many seconds are left.
  private static func drawBottomLine(_ state: InterfaceState, on screen: inout Screen) -> (x: Int, y: Int)? {
    let y = screen.lines - 1
    if state.isReading {
      screen.put(readingText, x: 0, y: y, style: TextStyle(dim: true))
      return nil
    }
    // A message of several lines is a box over the panes, and the keys stay in the bottom line.
    if let message = state.message, message.lines.count == 1 {
      screen.put(message.text, x: 1, y: y, style: TextStyle(foreground: message.isError ? .red : nil))
      return nil
    }
    guard !state.isFiltering else {
      let end = screen.put(filterPrompt + state.filter, x: 0, y: y)
      screen.put(filterHint, x: end, y: y, style: TextStyle(dim: true))
      return (min(end, screen.columns - 1), y)
    }
    if state.isCopying {
      screen.put(waitingText, x: 1, y: y, style: TextStyle(dim: true))
    } else if let held = state.held {
      screen.put("copied \(held.name) · clears in \(state.secondsToClear) \(secondsUnit)", x: 1, y: y)
    } else {
      screen.put(keysLine, x: 0, y: y)
    }
    return nil
  }
}
