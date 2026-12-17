import KeystowCore
import Testing

@testable import KeystowCLI

/// The forms as the interface draws them: the text of the screen, the styles of its cells and the cursor.
@Suite struct InterfaceFormsTests {
  typealias Fixtures = InterfaceFixtures

  /// 100×24: the frame of a form of a new item has 12 lines, from line 6, and starts at column 14.
  let size = TerminalSession.Size(columns: 100, lines: 24)
  let token = Fixtures.name("acme/web/TOKEN")
  let madeUpValue = "Zq7#vK9!xW2ʒǂꝏ"
  let keysText = " enter next  ctrl-s save  ctrl-r reference  esc cancel"
  /// The column of the first input of a form of a new item at `size`.
  let inputX = 14 + 2 + 13

  /// The state after `keys`, pressed with `selected` selected and on the layout of `size`.
  func state(
    _ keys: [Key], selecting selected: ItemName? = nil, canSeal: Bool = false,
    sealRefusal: KeystowError = .noRecoveryKey, size: TerminalSession.Size? = nil
  ) -> InterfaceState {
    var state = InterfaceState(snapshot: Fixtures.snapshot())
    state.apply(Fixtures.snapshot(), canSeal: canSeal, sealRefusal: sealRefusal)
    if let selected { state.select(selected) }
    let layout = InterfaceLayout(size: size ?? self.size)
    state.fit(to: layout)
    for key in keys { _ = state.handle(key, layout: layout) }
    return state
  }

  func typing(_ text: String) -> [Key] { text.map { .character($0) } }

  /// The keys that open the form of a new item and move to its value row.
  var toTheValue: [Key] { [.character("n")] + typing("NEW") + Array(repeating: .down, count: 8) }

  func drawn(_ state: InterfaceState, size: TerminalSession.Size? = nil) -> (
    screen: Screen, cursor: (x: Int, y: Int)?, lines: [String]
  ) {
    let result = InterfaceView.draw(state, size: size ?? self.size, home: nil)
    return (result.screen, result.cursor, result.screen.text.components(separatedBy: "\n"))
  }

  /// The label in its 13 cells and the input after it.
  func cells(_ label: String, _ input: String) -> String {
    label.padding(toLength: 13, withPad: " ", startingAt: 0) + input
  }

  /// A line of a form of 72 cells, whose first cell holds `mark`: the cells of the row inside its frame.
  func row(_ mark: String, _ label: String, _ input: String) -> String {
    String(repeating: " ", count: 14) + "│" + mark
      + cells(label, input).padding(toLength: 69, withPad: " ", startingAt: 0)
      + "│"
  }

  @Test func drawsTheFormOfANewItemInTheFolderWithTheCursorAtTheEndOfTheName() {
    let state = state([.character("n")])
    let (screen, cursor, lines) = drawn(state)
    let left = String(repeating: " ", count: 14)
    #expect(
      Array(lines[1...23]) == Array(repeating: "", count: 5) + [
        left + "╭─ new item " + String(repeating: "─", count: 59) + "╮",
        row(" ", "name", "acme/"),
        row(" ", "type", "none"),
        row(" ", "exposure", "inject  default"),
        row(" ", "description", ""),
        row(" ", "url", ""),
        row(" ", "account", ""),
        row(" ", "expires", ""),
        row(" ", "add field", "+ add a field"),
        row(" ", "value", "fix the rows above first"),
        row(" ", "", ""),
        left + "╰" + String(repeating: "─", count: 70) + "╯",
      ] + Array(repeating: "", count: 5) + [keysText])
    #expect(cursor?.x == inputX + 5 && cursor?.y == 7)
    #expect(screen.cell(x: 16, y: 7).style.bold && !screen.cell(x: 16, y: 8).style.bold)
    // The folder alone is no problem until a save is asked for.
    #expect(!lines[7].contains("│!") && lines[16] == row(" ", "", ""))
    let asked = drawn(self.state([.character("n"), .control("s")]))
    #expect(asked.lines[7].contains("│!") && asked.screen.cell(x: 15, y: 7).style.foreground == .red)
    // The reason is too long for the frame, so it takes the bottom line, whole.
    #expect(asked.lines[16] == row(" ", "", "") && asked.lines[23] == " " + KeystowError.invalidName.message)
  }

  @Test func drawsTheFormOfANewValueWithTheValueRowAlone() {
    let (_, cursor, lines) = drawn(state([.character("v")], selecting: token))
    let left = String(repeating: " ", count: 14)
    #expect(
      Array(lines[10...13]) == [
        left + "╭─ new value for acme/web/TOKEN " + String(repeating: "─", count: 39) + "╮",
        row(" ", "value", ""),
        left + "│" + String(repeating: " ", count: 70) + "│",
        left + "╰" + String(repeating: "─", count: 70) + "╯",
      ])
    #expect(cursor?.x == inputX && cursor?.y == 11)
  }

  @Test func marksTheRowsWithAProblemAndShowsTheOneOfTheFocusedRow() {
    let taken = state([.character("n")] + typing("web/TOKEN"))
    let (screen, _, lines) = drawn(taken)
    #expect(lines[7] == row("!", "name", "acme/web/TOKEN"))
    #expect(lines[16].contains("│ " + KeystowError.alreadyExists(token).message))
    var moved = taken
    _ = moved.handle(.down, layout: InterfaceLayout(size: size))
    let after = drawn(moved)
    #expect(after.lines[7].contains("│!") && after.lines[16] == row(" ", "", ""))
    #expect(screen.cell(x: 15, y: 7).style.foreground == .red)
  }

  @Test func reportsAnEmptyValueOnlyOnceASaveIsAsked() {
    #expect(!drawn(state([.character("n")])).lines[15].contains("│!"))
    #expect(drawn(state([.character("n"), .control("s")])).lines[15].contains("│!"))
  }

  @Test func showsTheExposureThatTheTypeGivesAsTheDefaultUntilItIsChosen() {
    let steps = ItemType.allCases.firstIndex(of: .privateKey)! + 1
    let privateKey = state([.character("n"), .down] + Array(repeating: .right, count: steps))
    #expect(privateKey.form?.type == .privateKey)
    let (screen, _, lines) = drawn(privateKey)
    #expect(lines[8].contains(cells("type", "‹ private-key ›")))
    #expect(lines[9].contains(cells("exposure", "explicit  default")))
    #expect(screen.cell(x: inputX + "explicit  ".count, y: 9).style.dim && !screen.cell(x: inputX, y: 9).style.dim)
    let chosen = drawn(state([.character("n"), .down] + Array(repeating: .right, count: steps) + [.down, .right]))
    #expect(chosen.lines[9].contains(cells("exposure", "‹ protected ›")) && !chosen.lines[9].contains("default"))
    #expect(chosen.lines[8].contains(cells("type", "private-key")))
  }

  @Test func showsAReferenceWithAnArrowInCyanAndTheTextOfAFieldAsItIs() {
    let keys =
      [Key.character("n"), .down, .down, .down] + typing("a note") + [.down, .control("r")] + typing("me/work")
    let (screen, cursor, lines) = drawn(state(keys))
    #expect(lines[10].contains(cells("description", "a note")))
    #expect(lines[11].contains(cells("url", "→ me/work")))
    #expect(screen.cell(x: inputX, y: 11).style.foreground == .cyan)
    #expect(screen.cell(x: inputX, y: 10).style.foreground == nil)
    #expect(cursor?.x == inputX + 2 + 7 && cursor?.y == 11)
  }

  @Test func showsAFieldWithANameOfItsOwnChoosingOnTwoRows() {
    let keys =
      [Key.character("n")] + Array(repeating: .down, count: 7) + [.enter] + typing("owner") + [.down] + typing("me")
    let lines = drawn(state(keys)).lines
    #expect(lines.contains { $0.contains(cells("field", "owner")) })
    #expect(lines.contains { $0.contains(cells("owner", "me")) })
  }

  @Test func showsOnlyThatSomethingWasTypedForTheValueAndNeverAPieceOfIt() {
    #expect(!drawn(state(toTheValue)).lines.joined().contains("typed"))
    let (screen, cursor, lines) = drawn(state(toTheValue + typing("a")))
    #expect(lines[15].contains(cells("value", "typed")) && screen.cell(x: inputX, y: 15).style.dim)
    #expect(cursor?.x == inputX + 5 && cursor?.y == 15)
    let typed = state(toTheValue + typing(madeUpValue) + [.control("s")])
    let shown = drawn(typed).lines
    #expect(shown.joined().contains("typed"))
    for piece in madeUpValue.pieces() { #expect(!shown.contains { $0.contains(piece) }) }
    for letter in "ʒǂꝏ" { #expect(!shown.contains { $0.contains(letter) }) }
  }

  @Test func showsSavingInPlaceOfTheProblemAndPutsTheCursorNowhere() {
    let saving = state(
      [.character("n")] + typing("NEW") + Array(repeating: .down, count: 8) + typing(madeUpValue) + [.control("s")])
    #expect(saving.isSaving)
    let (screen, cursor, lines) = drawn(saving)
    #expect(cursor == nil && lines[16].contains("│ saving…") && screen.cell(x: 16, y: 16).style.dim)
    for piece in madeUpValue.pieces() { #expect(!lines.contains { $0.contains(piece) }) }
  }

  @Test func showsInTheFrameAProblemThatFitsAndInTheBottomLineOneThatDoesNot() {
    let taken = drawn(state([.character("n")] + typing("web/TOKEN")))
    #expect(taken.lines[16].contains("│ acme/web/TOKEN: the item exists already") && taken.lines[23] == keysText)
  }

  @Test func showsWhyAStoreThatCannotSealRefusesAProtectedExposure() {
    let keys = [Key.character("n"), .down, .down, .right, .right]
    let (_, _, lines) = drawn(state(keys))
    #expect(lines[9].contains(cells("exposure", "‹ protected ›")) && lines[9].contains("│!"))
    // The reason is the one that `v` gives, which names the command that makes the store able to seal.
    #expect(lines[23] == " " + KeystowError.noRecoveryKey.message && lines[23].contains("keystow rekey"))
    let another = drawn(state(keys, sealRefusal: .keysNotThisMacs)).lines
    #expect(another[23].hasPrefix(" the store's keys are another Mac's") && another[23].contains("keystow recover"))
    #expect(!drawn(state(keys, canSeal: true)).lines.joined().contains("keystow rekey"))
  }

  @Test func scrollsTheRowsToKeepTheFocusedOneInViewWhereThePanesAreShort() {
    let small = TerminalSession.Size(columns: 44, lines: 10)
    let (_, cursor, lines) = drawn(state(toTheValue, size: small), size: small)
    #expect(lines[1].hasPrefix("  ╭─ new item ") && lines[8].hasPrefix("  ╰"))
    #expect(lines[6].contains(cells("value", "")) && !lines.joined().contains(cells("name", "")))
    #expect(cursor?.x == 2 + 15 && cursor?.y == 6)
  }

  /// 94 different characters, wider than the 55 cells that the url row has at `size`, and the keys that type them in it.
  var longUrl: [Character] { (0..<94).map { Character(Unicode.Scalar(UInt8(33 + $0))) } }
  var toTheUrl: [Key] { [.character("n"), .down, .down, .down, .down] }

  /// What the url row holds in the form after `keys`, and where the cursor is.
  func urlRow(_ keys: [Key]) -> (line: String, cursorX: Int?, cursorY: Int?) {
    let (_, cursor, lines) = drawn(state(toTheUrl + typing(String(longUrl)) + keys))
    return (lines[11], cursor?.x, cursor?.y)
  }

  @Test func showsTheTailOfATextThatIsWiderThanItsFieldWithTheCursorAtItsEnd() {
    let (line, cursorX, cursorY) = urlRow([])
    #expect(line.contains(cells("url", "…" + String(longUrl[41...]))))
    // The last of the 55 cells is the cursor's, after the last character.
    #expect(cursorX == inputX + 54 && cursorY == 11)
  }

  @Test func showsTheStartOfATextWhenTheCursorIsAtItsStartAndTheAroundOfItInTheMiddle() {
    let atStart = urlRow([.home])
    #expect(atStart.line.contains(cells("url", String(longUrl[..<54]) + "…")))
    #expect(atStart.cursorX == inputX && atStart.cursorY == 11)
    let inTheMiddle = urlRow([.home] + Array(repeating: .right, count: 47))
    #expect(inTheMiddle.line.contains(cells("url", "…" + String(longUrl[20..<73]) + "…")))
    // The cursor stands on the character that it is at: the 48th of the text, the 28th shown after the mark.
    #expect(inTheMiddle.cursorX == inputX + 28 && inTheMiddle.line.contains(String(longUrl[47])))
    let beforeTheEnd = urlRow([.left])
    // The cursor is on the last character, which needs no cell after it.
    #expect(beforeTheEnd.line.contains(cells("url", "…" + String(longUrl[40...]))))
    #expect(beforeTheEnd.cursorX == inputX + 54)
  }

  @Test func cutsTheEndOfALongTextWhereTheFieldHasNoFocus() {
    let (_, cursor, lines) = drawn(state(toTheUrl + typing(String(longUrl)) + [.down]))
    #expect(lines[11].contains(cells("url", String(longUrl[..<54]) + "…")))
    #expect(cursor?.y == 12)
  }

  @Test func keepsTheArrowOfAReferenceAndScrollsTheTextAfterIt() {
    let (_, cursor, lines) = drawn(state(toTheUrl + [.control("r")] + typing(String(longUrl))))
    #expect(lines[11].contains(cells("url", "→ …" + String(longUrl[43...]))))
    #expect(cursor?.x == inputX + 54)
  }

  @Test func countsTheCellsOfWideCharactersWhereItScrolls() {
    let wide = String(repeating: "あ", count: 40)
    let (_, cursor, lines) = drawn(state(toTheUrl + typing(wide)))
    #expect(lines[11].contains(cells("url", "…" + String(repeating: "あ", count: 26))))
    #expect(cursor?.x == inputX + 53)
  }

  @Test func saysInDimThatTheValueTakesNoKeyUntilTheOtherRowsPass() {
    let locked = state([.character("n")] + Array(repeating: .down, count: 8))
    let (screen, cursor, lines) = drawn(locked)
    #expect(lines[15].contains(cells("value", "fix the rows above first")) && cursor == nil)
    #expect(screen.cell(x: inputX, y: 15).style.dim)
    let open = drawn(state([.character("n")] + typing("NEW") + Array(repeating: .down, count: 8)))
    #expect(!open.lines.joined().contains("fix the rows") && open.cursor?.x == inputX && open.cursor?.y == 15)
  }

  @Test func showsWhatTheLastKeyWasRefusedForOnTheBottomLineWholeAndInRed() {
    let refused = state([.character("v"), .pasted("a\nb")], selecting: token)
    let (screen, _, lines) = drawn(refused)
    let text = "a value of several lines comes on standard input: keystow set --replace acme/web/TOKEN"
    #expect(lines[23] == " " + text && screen.cell(x: 1, y: 23).style.foreground == .red)
    // It is not in the frame, whose last line is for the problem of the row.
    #expect(!lines[1...22].joined().contains("several"))
    let narrow = TerminalSession.Size(columns: 44, lines: 12)
    let cut = drawn(state([.character("v"), .pasted("a\nb")], selecting: token, size: narrow), size: narrow).lines
    #expect(cut[11] == " " + String(text.prefix(42)) + "…")
    // The keys come back with the next key.
    var next = refused
    _ = next.handle(.character("a"), layout: InterfaceLayout(size: size))
    #expect(drawn(next).lines[23] == keysText)
  }

  @Test func drawsTheFormOfAnEditAndSaysThatItWaitsForTouchIDWhereTheDialogIsAsked() {
    let sealed = StoredItem(
      name: Fixtures.name("acme/SEALED"), document: ItemDocument(exposure: .protected, fields: [:]), created: nil,
      modified: nil)
    var state = InterfaceState(snapshot: Fixtures.snapshot(items: [sealed]))
    state.select(sealed.name)
    let layout = InterfaceLayout(size: size)
    state.fit(to: layout)
    for key in [Key.character("e"), .down] { _ = state.handle(key, layout: layout) }
    let editing = drawn(state)
    #expect(editing.lines[7].contains("╭─ edit acme/SEALED "))
    #expect(editing.lines[9].contains(cells("exposure", "‹ protected ›")) && editing.lines[23] == keysText)
    for key in [Key.right, .control("s")] { _ = state.handle(key, layout: layout) }
    #expect(state.waitsForTouchID)
    let waiting = drawn(state)
    #expect(waiting.cursor == nil && waiting.lines[15].contains("│ waiting for Touch ID…"))
    #expect(waiting.lines[23] == " waiting for Touch ID…" && waiting.screen.cell(x: 1, y: 23).style.dim)
    #expect(!waiting.lines.joined().contains("saving"))
  }

  @Test func drawsTheFormOfAMoveAsOneRowWithItsOwnKeys() {
    let (_, cursor, lines) = drawn(state([.character("m")], selecting: token))
    let left = String(repeating: " ", count: 14)
    #expect(
      Array(lines[10...13]) == [
        left + "╭─ move acme/web/TOKEN " + String(repeating: "─", count: 48) + "╮",
        row(" ", "name", "acme/web/TOKEN"),
        row(" ", "", ""),
        left + "╰" + String(repeating: "─", count: 70) + "╯",
      ])
    #expect(cursor?.x == inputX + 14 && cursor?.y == 11 && lines[23] == " enter save  esc cancel")
    // A name that is taken shows at once, as the problem of the row, and the same name once a save is asked for.
    let taken = state([.character("m"), .control("u")] + typing("acme/web/DATABASE_URL"), selecting: token)
    let refused = drawn(taken)
    #expect(refused.lines[11].contains("│!") && refused.screen.cell(x: 15, y: 11).style.foreground == .red)
    #expect(refused.lines[12].contains("│ acme/web/DATABASE_URL: the item exists already"))
    let same = drawn(state([.character("m"), .control("s")], selecting: token))
    #expect(same.lines[11].contains("│!") && same.lines[12].contains("│ the name is the same"))
    #expect(drawn(state([.character("m")])).lines[10].contains("╭─ move acme/ "))
  }

  @Test func cutsTheKeysOfTheBottomLineToTheWidth() {
    let tight = TerminalSession.Size(columns: 40, lines: 12)
    let lines = drawn(state([.character("n")], size: tight), size: tight).lines
    #expect(lines[11] == String(keysText.prefix(39)) + "…")
  }
}
