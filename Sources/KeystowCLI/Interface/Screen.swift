import KeystowCore

/// One of the 16 colors of ANSI.
enum TerminalColor: UInt8, Sendable {
  case black, red, green, yellow, blue, magenta, cyan, white
  case brightBlack, brightRed, brightGreen, brightYellow, brightBlue, brightMagenta, brightCyan, brightWhite
}

/// How a cell is drawn.
struct TextStyle: Equatable, Sendable {
  var foreground: TerminalColor?
  var bold = false
  var dim = false
  var reverse = false

  static let plain = TextStyle()
}

/// The number of cells a scalar takes on a terminal. It is a table of keystow's own, since what `wcwidth` says depends
/// on the locale.
///
/// - 0 for a combining mark, an enclosing mark, a format character (general categories Mn, Me, Cf) and the
///   zero-width joiner.
/// - 2 for the wide and fullwidth ranges: Hangul Jamo 1100–115F, CJK and others 2E80–303E, 3041–33FF, 3400–4DBF,
///   4E00–9FFF, A000–A4CF, AC00–D7A3, F900–FAFF, FE30–FE4F, FF00–FF60, FFE0–FFE6, 1F300–1F64F, 1F900–1F9FF and
///   20000–3FFFD, and for a scalar that is drawn as an emoji by default (Unicode's Emoji_Presentation).
/// - 1 otherwise.
enum CellWidth {
  private static let zeroWidthJoiner: UInt32 = 0x200D
  private static let wideRanges: [ClosedRange<UInt32>] = [
    0x1100...0x115F, 0x2E80...0x303E, 0x3041...0x33FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xA000...0xA4CF,
    0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE4F, 0xFF00...0xFF60, 0xFFE0...0xFFE6, 0x1F300...0x1F64F,
    0x1F900...0x1F9FF, 0x20000...0x3FFFD,
  ]

  /// The width of one scalar.
  static func of(_ scalar: Unicode.Scalar) -> Int {
    switch scalar.properties.generalCategory {
    case .nonspacingMark, .enclosingMark, .format: return 0
    default: break
    }
    if scalar.value == zeroWidthJoiner { return 0 }
    if scalar.properties.isEmojiPresentation { return 2 }
    return wideRanges.contains { $0.contains(scalar.value) } ? 2 : 1
  }

  /// The widths of the scalars of `text` added up.
  static func of(_ text: String) -> Int {
    text.unicodeScalars.reduce(0) { $0 + of($1) }
  }
}

/// A place on the screen: a character with its style.
struct Cell: Equatable, Sendable {
  var character: Character
  var style: TextStyle
  /// Whether the cell is the second half of the wide character before it.
  var isContinuation: Bool

  static let blank = Cell(character: " ", style: .plain, isContinuation: false)
}

/// What is on the screen: a grid of cells, each a character with its style. The cell after a wide character continues
/// it. What is drawn is names, field texts, paths and messages, never a value.
struct Screen: Equatable, Sendable {
  private static let ellipsis: Character = "…"
  private static let horizontal: Character = "─"

  let columns: Int
  let lines: Int
  private var cells: [Cell]

  /// A screen of spaces, every cell plain.
  init(columns: Int, lines: Int) {
    self.columns = max(columns, 0)
    self.lines = max(lines, 0)
    cells = Array(repeating: .blank, count: self.columns * self.lines)
  }

  /// The cell at a position, which is inside the screen.
  func cell(x: Int, y: Int) -> Cell { cells[y * columns + x] }

  /// Writes `text` from column `x` on line `y`, escaped with `DisplayText.escaped` first, in at most `width` cells
  /// (default: to the end of the line). A text that is wider is cut and ends in "…" within the width. A wide character
  /// that does not fit wholly is not drawn half. Returns the cells used. Writing outside the screen draws nothing.
  @discardableResult
  mutating func put(_ text: String, x: Int, y: Int, width: Int? = nil, style: TextStyle = .plain) -> Int {
    guard x >= 0, x < columns, y >= 0, y < lines else { return 0 }
    let room = min(width ?? columns, columns - x)
    guard room > 0 else { return 0 }
    let characters = DisplayText.escaped(text).compactMap { character -> (Character, Int)? in
      let span = Self.width(of: character)
      return span > 0 ? (character, span) : nil
    }
    let fits = characters.reduce(0) { $0 + $1.1 } <= room
    let limit = fits ? room : room - 1
    var used = 0
    for (character, span) in characters {
      if used + span > limit { break }
      set(character, cells: span, x: x + used, y: y, style: style)
      used += span
    }
    if !fits {
      set(Self.ellipsis, cells: 1, x: x + used, y: y, style: style)
      used += 1
    }
    return used
  }

  /// Fills a rectangle with spaces in `style` (for a selected line drawn in reverse, for example). The part of it that
  /// is outside the screen is left out, and a rectangle wholly outside draws nothing.
  mutating func fill(x: Int, y: Int, width: Int, height: Int, style: TextStyle) {
    let (left, right) = (max(x, 0), min(x + width, columns))
    let (top, bottom) = (max(y, 0), min(y + height, lines))
    guard left < right, top < bottom else { return }
    for line in top..<bottom {
      for column in left..<right {
        set(" ", cells: 1, x: column, y: line, style: style)
      }
    }
  }

  /// A frame of rounded corners and lines (╭ ╮ ╰ ╯ ─ │) around a rectangle, with `title` in its top line after "─ "
  /// and before " ─", cut to fit.
  mutating func frame(x: Int, y: Int, width: Int, height: Int, title: String?, style: TextStyle) {
    guard width >= 2, height >= 2, x >= 0, y >= 0, x + width <= columns, y + height <= lines else { return }
    let right = x + width - 1
    let bottom = y + height - 1
    for column in (x + 1)..<right {
      set(Self.horizontal, cells: 1, x: column, y: y, style: style)
      set(Self.horizontal, cells: 1, x: column, y: bottom, style: style)
    }
    for line in (y + 1)..<bottom {
      set("│", cells: 1, x: x, y: line, style: style)
      set("│", cells: 1, x: right, y: line, style: style)
    }
    set("╭", cells: 1, x: x, y: y, style: style)
    set("╮", cells: 1, x: right, y: y, style: style)
    set("╰", cells: 1, x: x, y: bottom, style: style)
    set("╯", cells: 1, x: right, y: bottom, style: style)
    let titleRoom = width - 2 - 4
    guard let title, titleRoom > 0 else { return }
    put("─ ", x: x + 1, y: y, style: style)
    let used = put(title, x: x + 3, y: y, width: titleRoom, style: style)
    put(" ─", x: x + 3 + used, y: y, style: style)
  }

  /// The screen as text, one line per row with trailing spaces removed, for tests and for checking that no value is on
  /// it.
  var text: String {
    (0..<lines).map { line in
      var row = ""
      for column in 0..<columns where !cell(x: column, y: line).isContinuation {
        row.append(cell(x: column, y: line).character)
      }
      while row.last == " " { row.removeLast() }
      return row
    }.joined(separator: "\n")
  }

  /// The cells that `character` takes: at most 2, however many scalars it holds.
  private static func width(of character: Character) -> Int {
    min(CellWidth.of(String(character)), 2)
  }

  /// Draws one character of `cells` cells at a place inside the screen.
  private mutating func set(_ character: Character, cells count: Int, x: Int, y: Int, style: TextStyle) {
    release(x: x, y: y)
    if count == 2 { release(x: x + 1, y: y) }
    cells[y * columns + x] = Cell(character: character, style: style, isContinuation: false)
    if count == 2 { cells[y * columns + x + 1] = Cell(character: " ", style: style, isContinuation: true) }
  }

  /// Blanks the other half of a wide character that the cell at a place is part of, before the cell is overwritten.
  private mutating func release(x: Int, y: Int) {
    let index = y * columns + x
    if cells[index].isContinuation { cells[index - 1] = .blank }
    if x + 1 < columns, cells[index + 1].isContinuation { cells[index + 1] = .blank }
  }
}
