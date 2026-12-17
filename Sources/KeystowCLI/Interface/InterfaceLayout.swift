/// Where the parts of the interface go on a terminal of a given size (decision 0008: "What it shows"): the tree and the
/// item side by side from 80 columns, one at a time below that, and too small below 40 columns or 10 lines.
struct InterfaceLayout: Equatable, Sendable {
  /// The fewest columns that the interface draws in.
  static let minimumColumns = 40

  /// The fewest lines that the interface draws in.
  static let minimumLines = 10

  /// The fewest columns that show the tree and the item side by side.
  static let sideBySideColumns = 80

  /// The least width of the tree when it stands beside the item.
  static let minimumTreeWidth = 30

  /// The share of the columns that the tree takes beside the item, as a fraction: two fifths.
  private static let treeShare = (numerator: 2, denominator: 5)

  /// The lines that are not the panes: the top line and the bottom line.
  private static let linesOutsidePanes = 2

  /// The lines of a pane's frame, its top and its bottom.
  private static let frameLines = 2

  /// Whether the terminal is too small for anything but the message that says so.
  let isTooSmall: Bool

  /// Whether the tree and the item stand side by side, and not one at a time. It is false when the terminal is too small.
  let isSideBySide: Bool

  /// The columns of the tree's pane, its frame included: all of them when one pane shows at a time.
  let treeWidth: Int

  /// The first column of the item's pane: 0 when one pane shows at a time.
  let itemX: Int

  /// The columns of the item's pane, its frame included: all of them when one pane shows at a time.
  let itemWidth: Int

  /// The line of the panes' top: line 0 is the top line.
  let paneTop = 1

  /// The lines of a pane, its frame included.
  let paneHeight: Int

  /// The lines of a pane inside its frame.
  let visibleRows: Int

  /// The layout for a terminal of `size`.
  init(size: TerminalSession.Size) {
    isTooSmall = size.columns < Self.minimumColumns || size.lines < Self.minimumLines
    isSideBySide = !isTooSmall && size.columns >= Self.sideBySideColumns
    treeWidth =
      isSideBySide
      ? max(Self.minimumTreeWidth, size.columns * Self.treeShare.numerator / Self.treeShare.denominator)
      : size.columns
    itemX = isSideBySide ? treeWidth : 0
    itemWidth = size.columns - itemX
    paneHeight = max(0, size.lines - Self.linesOutsidePanes)
    visibleRows = max(0, paneHeight - Self.frameLines)
  }
}
