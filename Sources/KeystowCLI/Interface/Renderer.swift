/// Turns screens into what the terminal is sent (decision 0008: "Drawing"). It writes only the cells that change, uses
/// the 16 colors of ANSI and none when `NO_COLOR` asks for it, where the selection shows in reverse.
struct Renderer {
  private static let escape = "\u{1B}["
  private static let reset = escape + "0m"
  private static let clear = escape + "2J"
  private static let showCursor = escape + "?25h"
  private static let hideCursor = escape + "?25l"
  private static let brightForegroundBase: UInt8 = 90
  private static let foregroundBase: UInt8 = 30
  private static let firstBright: UInt8 = 8

  private let colors: Bool

  /// `colors` is false when `NO_COLOR` is set and not empty; the caller decides, nothing is read from the environment
  /// here.
  init(colors: Bool) {
    self.colors = colors
  }

  /// The text that takes the terminal from `old` to `new`: everything after a clear when `old` is nil or of another
  /// size; otherwise only the runs of cells that differ, each reached with a cursor position and drawn with SGR
  /// sequences. The cursor ends at `cursor` and is shown when it is given, and hidden otherwise. Styles are reset at the
  /// end.
  func frame(from old: Screen?, to new: Screen, cursor: (x: Int, y: Int)?) -> String {
    var output = ""
    var previous = old
    if previous?.columns != new.columns || previous?.lines != new.lines {
      output += Self.clear
      previous = Screen(columns: new.columns, lines: new.lines)
    }
    var current = TextStyle.plain
    for y in 0..<new.lines {
      var x = 0
      while x < new.columns {
        guard new.cell(x: x, y: y) != previous?.cell(x: x, y: y) else {
          x += 1
          continue
        }
        output += position(x: x, y: y)
        while x < new.columns, new.cell(x: x, y: y) != previous?.cell(x: x, y: y) {
          let cell = new.cell(x: x, y: y)
          x += 1
          if cell.isContinuation { continue }
          let style = effective(cell.style)
          if style != current {
            output += sequences(for: style)
            current = style
          }
          output.append(cell.character)
        }
      }
    }
    if current != .plain { output += Self.reset }
    if let cursor {
      output += position(x: cursor.x, y: cursor.y) + Self.showCursor
    } else {
      output += Self.hideCursor
    }
    return output
  }

  /// The cursor position sequence for a 0-based place.
  private func position(x: Int, y: Int) -> String { Self.escape + "\(y + 1);\(x + 1)H" }

  /// `style` as it is drawn: without its color when there are no colors.
  private func effective(_ style: TextStyle) -> TextStyle {
    var style = style
    if !colors { style.foreground = nil }
    return style
  }

  /// A reset followed by what `style` sets.
  private func sequences(for style: TextStyle) -> String {
    var output = Self.reset
    if style.bold { output += Self.escape + "1m" }
    if style.dim { output += Self.escape + "2m" }
    if style.reverse { output += Self.escape + "7m" }
    if let color = style.foreground {
      let code =
        color.rawValue < Self.firstBright
        ? Self.foregroundBase + color.rawValue
        : Self.brightForegroundBase + color.rawValue - Self.firstBright
      output += Self.escape + "\(code)m"
    }
    return output
  }
}
