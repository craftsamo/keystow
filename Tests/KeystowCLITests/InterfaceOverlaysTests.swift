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
    let size = TerminalSession.Size(columns: 100, lines: 20)
    let drawn = InterfaceView.draw(state(pressing: [.character("?")], size: size), size: size, home: nil)
    let rows = lines(drawn.screen)
    let left = String(repeating: " ", count: 14)
    #expect(drawn.cursor == nil)
    #expect(rows[2] == left + "╭─ keys " + String(repeating: "─", count: 63) + "╮")
    #expect(
      rows[3] == left + "│ ↑ ↓  k j            moves in the tree, or in the item" + String(repeating: " ", count: 16)
        + "│")
    #expect(rows[4].contains("│ Page Up  Page Down  moves by a page"))
    #expect(rows[8].contains("│ Tab                 goes between the tree and the item"))
    #expect(rows[16].contains("│ Control-Z           stops keystow; fg brings it back"))
    #expect(rows[17] == left + "╰" + String(repeating: "─", count: 70) + "╯")
    #expect(rows[19] == " any key closes this")
    #expect(rows[0] == " keystow /tmp/keystow.keychain-db  unlocked  ! 3")
    #expect(rows[1].isEmpty)
  }

  @Test func listsOnlyTheKeysThatWork() {
    let size = TerminalSession.Size(columns: 100, lines: 20)
    let text = InterfaceView.draw(state(pressing: [.character("?")], size: size), size: size, home: nil).screen.text
    for key in ["Tab", "Control-C", "Control-Z", "/  ", " c ", " o ", " r ", " ? ", " q "] {
      #expect(text.contains(key))
    }
    for gone in ["copy", "delete", "move ", "edit", "new "] { #expect(!text.contains(gone)) }
  }

  @Test func cutsTheListOfKeysToTheLinesThatThereAre() {
    let size = TerminalSession.Size(columns: 100, lines: 16)
    let rows = lines(
      InterfaceView.draw(state(pressing: [.character("?")], size: size), size: size, home: nil).screen)
    #expect(rows[1].contains("╭─ keys "))
    #expect(rows[2].contains("↑ ↓  k j"))
    #expect(rows[13].contains("│ q                   leaves the interface"))
    #expect(rows[14].contains("╰"))
    #expect(!rows.joined().contains("Control-Z"))
    #expect(rows[15] == " any key closes this")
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
