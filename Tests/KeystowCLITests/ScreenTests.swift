import Testing

@testable import KeystowCLI

@Suite struct ScreenTests {
  private func screen(_ columns: Int = 12, _ lines: Int = 3) -> Screen { Screen(columns: columns, lines: lines) }

  @Test func widthsFollowTheTable() {
    #expect(CellWidth.of("a") == 1)
    #expect(CellWidth.of("鍵") == 2)
    #expect(CellWidth.of("\u{301}") == 0)
    #expect(CellWidth.of("\u{200D}") == 0)
    #expect(CellWidth.of("鍵の名前") == 8)
    #expect(CellWidth.of("e\u{301}") == 1)
  }

  @Test func asciiIsPutWhereAsked() {
    var screen = screen()
    #expect(screen.put("abc", x: 2, y: 1) == 3)
    #expect(screen.text == "\n  abc\n")
    #expect(screen.cell(x: 2, y: 1).character == "a")
  }

  @Test func aLongTextIsCutWithAnEllipsis() {
    var screen = screen(10, 1)
    #expect(screen.put("abcdefghij", x: 0, y: 0, width: 6) == 6)
    #expect(screen.text == "abcde…")
    #expect(screen.put("abcdefghijkl", x: 4, y: 0) == 6)
    #expect(screen.text == "abcdabcde…")
  }

  @Test func wideCharactersTakeTwoCellsAndAreNotHalved() {
    var screen = screen(10, 1)
    #expect(screen.put("鍵の名前", x: 0, y: 0) == 8)
    #expect(screen.cell(x: 1, y: 0).isContinuation)
    #expect(screen.text == "鍵の名前")
    var cut = self.screen(8, 1)
    #expect(cut.put("鍵の名前", x: 0, y: 0, width: 6) == 5)
    #expect(cut.text == "鍵の…")
    var edge = self.screen(3, 1)
    #expect(edge.put("a鍵", x: 0, y: 0) == 3)
    #expect(edge.text == "a鍵")
    var last = self.screen(3, 1)
    #expect(last.put("鍵", x: 2, y: 0) == 1)
    #expect(last.text == "  …")
  }

  @Test func aCombiningMarkTakesNoCell() {
    var screen = screen(6, 1)
    #expect(screen.put("e\u{301}x", x: 0, y: 0) == 2)
    #expect(screen.cell(x: 1, y: 0).character == "x")
  }

  @Test func controlAndDirectionCharactersAreDrawnEscaped() {
    var screen = screen(40, 1)
    screen.put("a\u{1B}b\u{202E}c", x: 0, y: 0)
    #expect(screen.text == "a\\u{1B}b\\u{202E}c")
  }

  @Test func writingOutsideDrawsNothing() {
    var screen = screen(4, 2)
    #expect(screen.put("x", x: -1, y: 0) == 0)
    #expect(screen.put("x", x: 4, y: 0) == 0)
    #expect(screen.put("x", x: 0, y: 2) == 0)
    #expect(screen.put("x", x: 0, y: 0, width: 0) == 0)
    #expect(screen.put("abcdef", x: 2, y: 1) == 2)
    #expect(screen.text == "\n  a…")
  }

  @Test func overwritingHalfOfAWideCharacterBlanksTheOtherHalf() {
    var screen = screen(4, 1)
    screen.put("鍵", x: 0, y: 0)
    screen.put("x", x: 1, y: 0)
    #expect(screen.text == " x")
  }

  @Test func anEmojiTakesTwoCells() {
    #expect(CellWidth.of("\u{1F680}") == 2)
    #expect(CellWidth.of("🚀鍵") == 4)
    #expect(CellWidth.of("a\u{1F680}") == 3)
    // A text-presentation scalar stays one cell, and a variation selector takes none.
    #expect(CellWidth.of("\u{00A9}") == 1)
    #expect(CellWidth.of("\u{FE0F}") == 0)
  }

  @Test func anEmojiIsPutNextToAWideCharacterAndCutAtTheRightEdge() {
    var screen = screen(4, 1)
    #expect(screen.put("🚀鍵", x: 0, y: 0) == 4)
    #expect(screen.cell(x: 1, y: 0).isContinuation && screen.cell(x: 3, y: 0).isContinuation)
    #expect(screen.text == "🚀鍵")
    var cut = self.screen(3, 1)
    #expect(cut.put("🚀鍵", x: 0, y: 0) == 3)
    #expect(cut.text == "🚀…")
    var edge = self.screen(4, 1)
    #expect(edge.put("🚀", x: 3, y: 0) == 1)
    #expect(edge.text == "   …")
    var next = self.screen(5, 1)
    #expect(next.put("鍵🚀", x: 0, y: 0) == 4)
    #expect(next.text == "鍵🚀")
  }

  @Test func overwritingHalfOfAnEmojiBlanksTheOtherHalf() {
    var screen = screen(4, 1)
    screen.put("🚀", x: 0, y: 0)
    screen.put("x", x: 1, y: 0)
    #expect(screen.text == " x")
    #expect(!screen.cell(x: 1, y: 0).isContinuation)
    var first = self.screen(4, 1)
    first.put("🚀", x: 0, y: 0)
    first.put("x", x: 0, y: 0)
    #expect(first.text == "x")
    #expect(first.cell(x: 1, y: 0) == .blank)
  }

  @Test func fillLeavesOutWhatIsOffTheScreen() {
    let reverse = TextStyle(reverse: true)
    var screen = screen(6, 2)
    screen.put("abcdef", x: 0, y: 0)
    // Wholly past the right edge, past the bottom edge, before the top left, and with no size.
    screen.fill(x: 6, y: 0, width: 3, height: 2, style: reverse)
    screen.fill(x: 20, y: 0, width: 3, height: 2, style: reverse)
    screen.fill(x: 0, y: 2, width: 6, height: 3, style: reverse)
    screen.fill(x: 0, y: 9, width: 6, height: 3, style: reverse)
    screen.fill(x: -5, y: -5, width: 3, height: 3, style: reverse)
    screen.fill(x: 0, y: 0, width: 0, height: 2, style: reverse)
    screen.fill(x: 0, y: 0, width: 3, height: -1, style: reverse)
    screen.fill(x: 3, y: 0, width: -2, height: 1, style: reverse)
    #expect(screen.text == "abcdef\n")
    for line in 0..<2 {
      for column in 0..<6 { #expect(screen.cell(x: column, y: line).style == .plain) }
    }
    // Partly off: only the part on the screen is filled.
    screen.fill(x: -2, y: 1, width: 4, height: 3, style: reverse)
    screen.fill(x: 5, y: -1, width: 4, height: 2, style: reverse)
    #expect(screen.cell(x: 0, y: 1).style == reverse && screen.cell(x: 1, y: 1).style == reverse)
    #expect(screen.cell(x: 2, y: 1).style == .plain)
    #expect(screen.cell(x: 5, y: 0).style == reverse && screen.cell(x: 4, y: 0).style == .plain)
    #expect(screen.cell(x: 5, y: 1).style == .plain)
  }

  @Test func fillSetsTheStyleOfARectangle() {
    var screen = screen(6, 2)
    let reverse = TextStyle(reverse: true)
    screen.put("abcdef", x: 0, y: 0)
    screen.fill(x: 1, y: 0, width: 3, height: 5, style: reverse)
    #expect(screen.text == "a   ef\n")
    #expect(screen.cell(x: 1, y: 0).style == reverse)
    #expect(screen.cell(x: 4, y: 0).style == .plain)
    #expect(screen.cell(x: 3, y: 1).style == reverse)
  }

  @Test func aFrameHasRoundedCorners() {
    var screen = screen(6, 3)
    screen.frame(x: 0, y: 0, width: 6, height: 3, title: nil, style: .plain)
    #expect(screen.text == "╭────╮\n│    │\n╰────╯")
  }

  @Test func aFrameShowsItsTitleAndCutsItToFit() {
    var screen = screen(14, 3)
    screen.frame(x: 0, y: 0, width: 14, height: 3, title: "Keys", style: .plain)
    #expect(screen.text == "╭─ Keys ─────╮\n│            │\n╰────────────╯")
    var small = self.screen(12, 2)
    small.frame(x: 0, y: 0, width: 12, height: 2, title: "A very long title", style: .plain)
    #expect(small.text == "╭─ A ver… ─╮\n╰──────────╯")
  }
}
