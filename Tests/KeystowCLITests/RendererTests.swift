import Testing

@testable import KeystowCLI

@Suite struct RendererTests {
  private static let csi = "\u{1B}["

  private func screen(_ rows: String...) -> Screen {
    var screen = Screen(columns: 8, lines: rows.count)
    for (y, row) in rows.enumerated() { screen.put(row, x: 0, y: y) }
    return screen
  }

  @Test func aFullFrameStartsWithAClearAndHoldsEveryCharacter() {
    let output = Renderer(colors: true).frame(from: nil, to: screen("ab", " c"), cursor: nil)
    #expect(output.hasPrefix(Self.csi + "2J"))
    for character in ["a", "b", "c"] { #expect(output.contains(character)) }
    let other = Renderer(colors: true).frame(from: screen("ab"), to: screen("ab", "cd"), cursor: nil)
    #expect(other.hasPrefix(Self.csi + "2J"))
  }

  @Test func aChangedCellIsReachedWithOneMove() {
    let new = screen("abc", "def")
    let output = Renderer(colors: true).frame(from: screen("abc", "dxf"), to: new, cursor: nil)
    #expect(output == Self.csi + "2;2H" + "e" + Self.csi + "?25l")
  }

  @Test func anUnchangedScreenGivesOnlyTheCursor() {
    let renderer = Renderer(colors: true)
    #expect(renderer.frame(from: screen("abc"), to: screen("abc"), cursor: nil) == Self.csi + "?25l")
    #expect(
      renderer.frame(from: screen("abc"), to: screen("abc"), cursor: (x: 2, y: 0))
        == Self.csi + "1;3H" + Self.csi + "?25h")
  }

  @Test func colorsAreSentWhenOn() {
    var new = Screen(columns: 4, lines: 1)
    new.put("r", x: 0, y: 0, style: TextStyle(foreground: .red))
    new.put("b", x: 1, y: 0, style: TextStyle(foreground: .brightBlue, bold: true))
    let output = Renderer(colors: true).frame(from: nil, to: new, cursor: nil)
    #expect(output.contains(Self.csi + "31m" + "r"))
    #expect(output.contains(Self.csi + "1m" + Self.csi + "94m" + "b"))
    #expect(output.hasSuffix(Self.csi + "0m" + Self.csi + "?25l"))
  }

  @Test func noColorKeepsReverseAndDropsTheColor() {
    var new = Screen(columns: 6, lines: 1)
    new.put("ab", x: 0, y: 0, style: TextStyle(foreground: .green, reverse: true))
    new.put("cd", x: 2, y: 0, style: TextStyle(foreground: .red, reverse: true))
    let output = Renderer(colors: false).frame(from: nil, to: new, cursor: nil)
    #expect(output.contains(Self.csi + "7m" + "abcd"))
    #expect(!output.contains(Self.csi + "3"))
    #expect(!output.contains(Self.csi + "9"))
  }

  @Test func aWideCharacterIsDrawnOnce() {
    var new = Screen(columns: 4, lines: 1)
    new.put("鍵a", x: 0, y: 0)
    let output = Renderer(colors: true).frame(from: nil, to: new, cursor: nil)
    #expect(output == Self.csi + "2J" + Self.csi + "1;1H" + "鍵a" + Self.csi + "?25l")
  }
}
