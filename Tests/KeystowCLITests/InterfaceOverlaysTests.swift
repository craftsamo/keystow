import KeystowCore
import Testing

@testable import KeystowCLI

@Suite struct InterfaceOverlaysTests {
  typealias Fixtures = InterfaceFixtures

  let problems: [StoreProblem] = [
    .unreadable(item: Fixtures.name("aws/prod")),
    .expired(item: Fixtures.name("acme/web/TOKEN"), expires: "2020-01-01"),
    .missingReference(
      item: Fixtures.name("me/SIGNING_KEY"), field: FieldKey(.account), target: Fixtures.name("me/work")),
  ]

  /// A state that has pressed `keys` on the layout of `size`.
  func state(pressing keys: [Key], size: TerminalSession.Size) -> InterfaceState {
    var state = InterfaceState(snapshot: Fixtures.snapshot(problems: problems))
    let layout = InterfaceLayout(size: size)
    state.fit(to: layout)
    for key in keys { _ = state.handle(key, layout: layout) }
    return state
  }

  func lines(_ screen: Screen) -> [String] {
    screen.text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
  }

  @Test func listsEveryKeyThatWorksInTwoColumns() {
    let size = TerminalSession.Size(columns: 100, lines: 30)
    let drawn = InterfaceView.draw(state(pressing: [.character("?")], size: size), size: size, home: nil)
    let rows = lines(drawn.screen)
    let left = String(repeating: " ", count: 6)
    let box = rows.firstIndex { $0.contains("╭─ keys ") }!
    #expect(drawn.cursor == nil)
    #expect(rows[box] == left + "╭─ keys " + String(repeating: "─", count: 78) + "╮")
    #expect(rows[box + 1].hasPrefix(left + "│ ↑ ↓  k j            moves in the tree, or in the item"))
    #expect(rows[box + 2].contains("│ Page Up  Page Down  moves by a page"))
    #expect(rows[box + 6].contains("│ Tab                 goes between the tree and the item"))
    #expect(
      rows[box + 7].contains("│ Enter               opens a folder or shows the item; goes to the item of a problem"))
    #expect(rows[box + 8].contains("│ Escape              goes back, ends a filter, closes a list"))
    #expect(rows[box + 10].contains("/  then Enter") && rows[box + 10].contains("keeps the filter"))
    #expect(rows[box + 11].contains("/  then Escape") && rows[box + 11].contains("clears the filter"))
    #expect(rows[box + 13].contains("│ n                   stores a new item"))
    #expect(rows[box + 14].contains("│ v                   gives the item a new value"))
    #expect(rows[box + 15].contains("│ e                   changes the item's fields, references and exposure"))
    #expect(rows[box + 16].contains("│ m                   renames the item, or the folder with every item under it"))
    #expect(rows[box + 17].contains("│ d                   removes the item, once you confirm it"))
    #expect(rows[box + 18].contains("│ y                   copies the item's value to the clipboard, after a touch"))
    #expect(rows[box + 24].contains("│ Control-Z           stops keystow; fg brings it back"))
    #expect(rows[box + 25] == left + "╰" + String(repeating: "─", count: 85) + "╯")
    #expect(rows[29] == " ↑ ↓ scroll  any other key closes")
    #expect(rows[0] == " keystow /tmp/keystow.keychain-db  unlocked  ! 3")
    #expect(rows[1].isEmpty)
  }

  @Test func listsOnlyTheKeysThatWork() {
    let size = TerminalSession.Size(columns: 100, lines: 30)
    let text = InterfaceView.draw(state(pressing: [.character("?")], size: size), size: size, home: nil).screen.text
    for key in [
      "Tab", "Control-C", "Control-Z", "/  ", " c ", " n ", " v ", " e ", " m ", " d ", " y ", " o ", " r ", " ? ",
      " q ",
    ] {
      #expect(text.contains(key))
    }
    for gone in ["delete", "move ", "edit"] { #expect(!text.contains(gone)) }
  }

  @Test func cutsTheListOfKeysToTheLinesThatThereAreAndScrollsIt() {
    let size = TerminalSession.Size(columns: 100, lines: 16)
    var state = state(pressing: [.character("?")], size: size)
    let layout = InterfaceLayout(size: size)
    let rows = lines(InterfaceView.draw(state, size: size, home: nil).screen)
    #expect(rows[1].contains("╭─ keys "))
    #expect(rows[2].contains("↑ ↓  k j"))
    #expect(rows[13].contains("│ c                   lists the problems that check finds"))
    #expect(rows[14].contains("╰"))
    #expect(!rows.joined().contains("Control-Z"))
    #expect(rows[15] == " ↑ ↓ scroll  any other key closes")
    _ = state.handle(.end, layout: layout)
    state.limitHelpScroll(to: InterfaceView.helpLines - layout.visibleRows)
    let scrolled = lines(InterfaceView.draw(state, size: size, home: nil).screen)
    #expect(scrolled[2].contains("│ n "))
    #expect(scrolled[13].contains("│ Control-Z "))
    #expect(!scrolled.joined().contains("k j"))
  }

  @Test func listsTheProblemsWithTheSelectedOneInReverse() {
    let size = TerminalSession.Size(columns: 100, lines: 16)
    let state = state(pressing: [.character("c"), .down], size: size)
    #expect(state.overlay == .problems(selected: 1))
    let drawn = InterfaceView.draw(state, size: size, home: nil)
    let rows = lines(drawn.screen)
    #expect(drawn.cursor == nil)
    let box = rows.firstIndex { $0.contains("╭─ problems ") }!
    #expect(rows[box + 1].contains("│ aws/prod: this version of keystow cannot read it"))
    #expect(rows[box + 2].contains("│ acme/web/TOKEN: expired on 2020-01-01"))
    #expect(rows[box + 3].contains("│ me/SIGNING_KEY: field account refers to me/work, which does not exist"))
    #expect(rows[box + 4].contains("╰"))
    #expect(rows.allSatisfy { !$0.contains("problem:") })
    #expect(rows[15] == " enter go to the item  esc close")
    let x = rows[box + 2].distance(from: rows[box + 2].startIndex, to: rows[box + 2].firstIndex(of: "│")!)
    #expect(drawn.screen.cell(x: x + 1, y: box + 2).style.reverse)
    #expect(drawn.screen.cell(x: x + 10, y: box + 2).style.reverse)
    #expect(!drawn.screen.cell(x: x + 1, y: box + 1).style.reverse)
    #expect(!drawn.screen.cell(x: x + 1, y: box + 3).style.reverse)
  }

  @Test func scrollsTheProblemsToKeepTheSelectedOneInView() {
    let size = TerminalSession.Size(columns: 80, lines: 10)
    let many = (0..<12).map { StoreProblem.expired(item: Fixtures.name("p/ITEM_\($0)"), expires: "2020-01-01") }
    var state = InterfaceState(snapshot: Fixtures.snapshot(problems: many))
    let layout = InterfaceLayout(size: size)
    for key in [Key.character("c")] + Array(repeating: Key.down, count: 11) { _ = state.handle(key, layout: layout) }
    let rows = lines(InterfaceView.draw(state, size: size, home: nil).screen)
    #expect(rows[2].contains("p/ITEM_6: expired"))
    #expect(rows[7].contains("p/ITEM_11: expired"))
  }

  @Test func saysTheTerminalIsTooSmallAndDrawsNothingElse() {
    for (size, line, column) in [
      (TerminalSession.Size(columns: 39, lines: 24), 12, 7), (TerminalSession.Size(columns: 80, lines: 9), 4, 27),
    ] {
      let drawn = InterfaceView.draw(state(pressing: [.character("?")], size: size), size: size, home: nil)
      let rows = lines(drawn.screen)
      #expect(drawn.cursor == nil)
      #expect(rows.count == size.lines)
      for (index, row) in rows.enumerated() {
        #expect(row == (index == line ? String(repeating: " ", count: column) + "the terminal is too small" : ""))
      }
    }
  }
}
