import Foundation
import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowCLI

@Suite struct InterfaceViewTests {
  typealias Fixtures = InterfaceFixtures

  let wide = TerminalSession.Size(columns: 100, lines: 16)
  let narrow = TerminalSession.Size(columns: 60, lines: 16)
  let token = Fixtures.name("acme/web/TOKEN")
  let unreadable = Fixtures.name("me/OLD_TOKEN")

  /// A text field, a reference to an item that exists and one to an item that does not, and an item that refers to it.
  func items() -> [StoredItem] {
    let created = ISO8601DateFormatter().date(from: "2026-12-09T06:38:10Z")
    let fields: [FieldKey: FieldValue] = [
      FieldKey(.type): .text("token"), FieldKey(.description): .text("CI token for acme web"),
      FieldKey(.account): .reference(Fixtures.name("me/SIGNING_KEY")),
      try! FieldKey("owner"): .reference(Fixtures.name("x/y")),
    ]
    let deploy = ItemDocument(exposure: .inject, fields: [try! FieldKey("source"): .reference(token)])
    return [
      Fixtures.item("acme/web/DATABASE_URL", type: .connection),
      StoredItem(name: Fixtures.name("acme/web/DEPLOY"), document: deploy, created: nil, modified: nil),
      StoredItem(
        name: token, document: ItemDocument(exposure: .inject, fields: fields), created: created, modified: created),
      Fixtures.item("aws/prod"),
      Fixtures.item("me/SIGNING_KEY", type: .privateKey),
      Fixtures.item("me/OLD_TOKEN", isReadable: false),
    ]
  }

  func state(problems: [StoreProblem] = [], selecting name: ItemName? = nil, items: [StoredItem]? = nil)
    -> InterfaceState
  {
    var state = InterfaceState(snapshot: Fixtures.snapshot(items: items ?? self.items(), problems: problems))
    if let name { state.select(name) }
    return state
  }

  func lines(_ state: InterfaceState, _ size: TerminalSession.Size) -> [String] {
    InterfaceView.draw(state, size: size, home: nil).screen.text.components(separatedBy: "\n")
  }

  func press(_ state: inout InterfaceState, _ keys: [Key], size: TerminalSession.Size? = nil) {
    for key in keys { _ = state.handle(key, layout: InterfaceLayout(size: size ?? wide)) }
  }

  @Test func drawsTheTreeBesideTheSelectedItem() {
    var state = state(selecting: token)
    state.fit(to: InterfaceLayout(size: wide))
    let drawn = InterfaceView.draw(state, size: wide, home: "/tmp")
    #expect(drawn.cursor == nil)
    #expect(
      drawn.screen.text.components(separatedBy: "\n") == [
        " keystow ~/keystow.keychain-db  unlocked",
        "╭─ items ──────────────────────────────╮╭─ acme/web/TOKEN ─────────────────────────────────────────╮",
        "│ ▾ acme/                              ││ exposure     inject                                      │",
        "│   ▾ web/                             ││ description  CI token for acme web                       │",
        "│       DATABASE_URL       connection  ││ type         token                                       │",
        "│       DEPLOY                         ││ account      → me/SIGNING_KEY                            │",
        "│       TOKEN              token       ││ owner        → x/y  missing                              │",
        "│ ▸ aws/                               ││                                                          │",
        "│ ▸ me/                                ││ referred by  acme/web/DEPLOY                             │",
        "│                                      ││ created      2026-12-09T06:38:10Z                        │",
        "│                                      ││ modified     2026-12-09T06:38:10Z                        │",
        "│                                      ││                                                          │",
        "│                                      ││                                                          │",
        "│                                      ││                                                          │",
        "╰──────────────────────────────────────╯╰──────────────────────────────────────────────────────────╯",
        " / filter  n new  v value  e edit  m move  d remove  y copy  o open  c check  r reload  ? keys  q q…",
      ])
  }

  @Test func drawsTheSelectionInReverseWhenTheTreeHasTheKeysAndInBoldOtherwise() {
    var state = state(selecting: token)
    state.fit(to: InterfaceLayout(size: wide))
    let row = 6
    let inTree = InterfaceView.draw(state, size: wide, home: nil).screen
    #expect(inTree.cell(x: 1, y: row).style.reverse && inTree.cell(x: 38, y: row).style.reverse)
    #expect(!inTree.cell(x: 1, y: row - 1).style.reverse)
    press(&state, [.tab])
    let inItem = InterfaceView.draw(state, size: wide, home: nil).screen
    #expect(!inItem.cell(x: 1, y: row).style.reverse)
    #expect(inItem.cell(x: 10, y: row).style.bold)
  }

  @Test func marksAnItemWithAProblemInRedAndTheProblemsInTheTopLine() {
    let state = state(
      problems: [.unreadable(item: unreadable), .expired(item: token, expires: "2020-01-01")], selecting: unreadable)
    let screen = InterfaceView.draw(state, size: wide, home: nil).screen
    let rows = lines(state, wide)
    #expect(rows[0] == " keystow /tmp/keystow.keychain-db  unlocked  ! 2")
    let row = rows.firstIndex { $0.hasPrefix("│!") }!
    #expect(rows[row].hasPrefix("│!    OLD_TOKEN") && rows[row].contains("unreadable"))
    #expect(screen.cell(x: 1, y: row).style.foreground == .red)
    #expect(screen.cell(x: rows[0].count - 3, y: 0).style.foreground == .red)
    #expect(screen.cell(x: 1, y: 0).style.bold)
  }

  @Test func showsAnUnreadableItemAndAFolderByWhatTheyHold() {
    let rows = lines(state(selecting: unreadable), wide)
    #expect(rows[1].contains("╭─ me/OLD_TOKEN "))
    #expect(
      rows[2].hasSuffix("│ this version of keystow cannot read this item" + String(repeating: " ", count: 12) + "│"))
    #expect(rows[3].hasSuffix("│" + String(repeating: " ", count: 58) + "│"))
    let folder = lines(state(), wide)
    #expect(folder[1].contains("╭─ acme/ "))
    #expect(folder[2].hasSuffix("│ folder       acme/" + String(repeating: " ", count: 39) + "│"))
    #expect(folder[3].hasSuffix("│ items        3" + String(repeating: " ", count: 43) + "│"))
  }

  @Test func drawsOneAtATimeBelowEightyColumns() {
    var state = state(selecting: token)
    state.fit(to: InterfaceLayout(size: narrow))
    #expect(
      lines(state, narrow).prefix(9) == [
        " keystow /tmp/keystow.keychain-db  unlocked",
        "╭─ items ──────────────────────────────────────────────────╮",
        "│ ▾ acme/                                                  │",
        "│   ▾ web/                                                 │",
        "│       DATABASE_URL                           connection  │",
        "│       DEPLOY                                             │",
        "│       TOKEN                                  token       │",
        "│ ▸ aws/                                                   │",
        "│ ▸ me/                                                    │",
      ])
    press(&state, [.enter], size: narrow)
    #expect(
      lines(state, narrow)[1...9] == [
        "╭─ acme/web/TOKEN ─────────────────────────────────────────╮",
        "│ exposure     inject                                      │",
        "│ description  CI token for acme web                       │",
        "│ type         token                                       │",
        "│ account      → me/SIGNING_KEY                            │",
        "│ owner        → x/y  missing                              │",
        "│                                                          │",
        "│ referred by  acme/web/DEPLOY                             │",
        "│ created      2026-12-09T06:38:10Z                        │",
      ])
  }

  @Test func cutsTheNameBeforeTheTypeAndKeepsTheTypeWhereTheNameWouldNotShow() {
    let long = Fixtures.item("a/VERY_LONG_NAME_THAT_RUNS_ON_AND_ON_AND_ON", type: .token)
    let unreadable = Fixtures.item("a/UNREADABLE_AND_JUST_AS_LONG_AS_THE_FIRST", isReadable: false)
    let items = [long, unreadable, Fixtures.item("a/SHORT", type: .token)]
    let rows = lines(state(selecting: long.name, items: items), TerminalSession.Size(columns: 40, lines: 10))
    #expect(rows[3].hasPrefix("│     VERY_LONG_NAME_THAT…") && rows[3].hasSuffix("… token       │"))
    #expect(rows[4].hasPrefix("│     UNREADABLE_AND_JUST…") && rows[4].hasSuffix("… unreadable  │"))
    #expect(
      rows[5] == "│     SHORT" + String(repeating: " ", count: 16) + "token" + String(repeating: " ", count: 7) + "│")
    // Where a depth leaves no room for the column, the type keeps the right end as long as the name keeps 4 cells.
    let deep = Fixtures.item("a/b/c/d/e/f/g/h/i/j/DEEP_NAME_ON_ITS_OWN", type: .connection)
    let deepRows = lines(state(selecting: deep.name, items: [deep]), TerminalSession.Size(columns: 40, lines: 16))
    #expect(deepRows.contains { $0.hasSuffix("DEE… connection│") })
  }

  @Test func cutsThePathBeforeTheStateAndTheProblemsInTheTopLine() {
    let problems: [StoreProblem] = [.unreadable(item: unreadable), .expired(item: token, expires: "2020-01-01")]
    let rows = lines(state(problems: problems), .init(columns: 40, lines: 12))
    #expect(rows[0] == " keystow /tmp/keystow.ke…  unlocked  ! 2")
  }

  @Test func cutsAReferenceBeforeMissingAndKeepsMissing() {
    let dangling = Fixtures.name("x/" + String(repeating: "A", count: 40))
    let fields: [FieldKey: FieldValue] = [try! FieldKey("owner"): .reference(dangling)]
    let item = StoredItem(
      name: Fixtures.name("a/B"), document: ItemDocument(exposure: .inject, fields: fields), created: nil,
      modified: nil)
    var state = state(selecting: item.name, items: [item])
    let size = TerminalSession.Size(columns: 40, lines: 12)
    press(&state, [.enter], size: size)
    #expect(lines(state, size)[3].contains("owner        → x/AAAAAAAAA…  missing"))
  }

  @Test func showsTheFilterInTheFrameAndTheBottomLineAndPutsTheCursorAfterIt() {
    var state = state()
    press(&state, [.character("/")] + "tok".map { .character($0) })
    let drawn = InterfaceView.draw(state, size: wide, home: nil)
    let rows = drawn.screen.text.components(separatedBy: "\n")
    #expect(rows[1].hasPrefix("╭─ items (filter: tok) ─") && rows[2].hasPrefix("│ ▾ acme/ "))
    #expect(rows[15] == " filter: tok  enter keep  esc clear")
    #expect(drawn.cursor?.x == 12 && drawn.cursor?.y == 15)
    press(&state, [.enter])
    let kept = InterfaceView.draw(state, size: wide, home: nil)
    #expect(kept.cursor == nil && kept.screen.text.contains("items (filter: tok)"))
    #expect(
      kept.screen.text.hasSuffix(
        " / filter  n new  v value  e edit  m move  d remove  y copy  o open  c check  r reload  ? keys  q q…"))
    press(&state, [.character("/"), .character("z")])
    #expect(lines(state, wide)[2].hasPrefix("│ no item matches"))
    #expect(InterfaceView.draw(state, size: wide, home: nil).screen.cell(x: 2, y: 2).style.dim)
  }

  @Test func saysSoForAStoreWithNoItemOrOneThatIsUnavailable() {
    func bare(_ state: StoreSnapshot.State, _ problems: [StoreProblem]) -> [String] {
      let snapshot = StoreSnapshot(path: "/tmp/keystow.keychain-db", state: state, items: [], problems: problems)
      return lines(InterfaceState(snapshot: snapshot), wide)
    }
    let absent = bare(.absent, [])
    #expect(absent[0] == " keystow /tmp/keystow.keychain-db  absent")
    #expect(absent[2].hasPrefix("│ no items yet"))
    let unavailable = bare(.unavailable, [.storeUnavailable(reason: "the keychain is locked")])
    #expect(unavailable[0] == " keystow /tmp/keystow.keychain-db  unavailable  ! 1")
    #expect(unavailable[2].hasPrefix("│ the store is unavailable"))
  }

  @Test func drawsTheNameAndAReadingLineUntilTheStoreIsRead() {
    let drawn = InterfaceView.draw(InterfaceState(), size: wide, home: nil).screen
    let rows = drawn.text.components(separatedBy: "\n")
    #expect(rows[0] == " keystow")
    #expect(rows[1].hasPrefix("╭─ items ") && !drawn.text.contains("no items yet"))
    #expect(rows[15] == " reading the store…" && drawn.cell(x: 1, y: 15).style.dim)
  }

  @Test func cutsTheTopLineToTheWidthAndShowsAMessageInTheBottomLine() {
    var state = state()
    state.message = InterfaceMessage(text: "no such url", isError: true)
    let drawn = InterfaceView.draw(state, size: .init(columns: 40, lines: 12), home: nil).screen
    let rows = drawn.text.components(separatedBy: "\n")
    #expect(rows[0] == " keystow /tmp/keystow.keychai…  unlocked")
    #expect(rows[11] == " no such url" && drawn.cell(x: 1, y: 11).style.foreground == .red)
  }

  @Test func showsAMessageOfSeveralLinesInABoxOverThePanesAndTheKeysInTheBottomLine() {
    var state = state(selecting: token)
    let notices = [
      Notice.missingReference(item: token, field: FieldKey(.account), target: Fixtures.name("me/work")),
      .unreadableItemsMayReferToOldNames(count: 2),
    ]
    state.message = InterfaceMessage(lines: notices.map(\.message), isError: false)
    let rows = lines(state, wide)
    #expect(
      rows[15]
        == " / filter  n new  v value  e edit  m move  d remove  y copy  o open  c check  r reload  ? keys  q q…")
    let box = rows.firstIndex { $0.contains("╭─ messages ") }!
    #expect(rows[box + 1].contains("│ " + notices[0].message))
    #expect(rows[box + 2].contains("│ " + notices[1].message) && rows[box + 3].contains("╰"))
    #expect(rows[box + 1].contains("warning: acme/web/TOKEN: field account refers to me/work, which does not exist"))
    // One line stays in the bottom line, with no box.
    state.message = InterfaceMessage(lines: [notices[0].message], isError: false)
    let single = lines(state, wide)
    #expect(single[15] == " " + notices[0].message && !single.joined().contains("messages"))
  }

  @Test func asksInABoxWhetherToRemoveAnItemAndListsWhatReferToIt() {
    var state = state(selecting: token)
    press(&state, [.character("d")])
    let drawn = InterfaceView.draw(state, size: wide, home: nil)
    let rows = drawn.screen.text.components(separatedBy: "\n")
    let box = rows.firstIndex { $0.contains("╭─ remove acme/web/TOKEN? ") }!
    #expect(drawn.cursor == nil)
    #expect(rows[box + 1].contains("│ referred to by:") && rows[box + 2].contains("│ acme/web/DEPLOY"))
    #expect(rows[box + 4].contains("│ y remove  n cancel") && rows[box + 5].contains("╰"))
    #expect(rows[15] == " y remove  n cancel")
    // An item that nothing refers to says so, and the box says that it is being removed once `y` was pressed.
    press(&state, [.escape])
    state.select(Fixtures.name("acme/web/DEPLOY"))
    press(&state, [.character("d"), .character("y")])
    let lonely = lines(state, wide)
    #expect(lonely.contains { $0.contains("│ no item refers to it") } && !lonely.joined().contains("referred to by"))
    #expect(lonely[15] == " removing…")
  }

  @Test func cutsTheItemsThatReferToTheItemToWhatFitsAndSaysHowManyMore() {
    let referrers = (0..<9).map { index -> StoredItem in
      let document = ItemDocument(exposure: .inject, fields: [try! FieldKey("source"): .reference(token)])
      return StoredItem(name: Fixtures.name("x/R\(index)"), document: document, created: nil, modified: nil)
    }
    var state = state(selecting: token, items: items() + referrers)
    let small = TerminalSession.Size(columns: 80, lines: 10)
    press(&state, [.character("d")], size: small)
    let rows = lines(state, small)
    // Six rows fit: the first line, two items, the one that counts the rest, a blank line and the keys.
    #expect(rows.contains { $0.contains("│ and 8 more") } && rows.contains { $0.contains("│ y remove  n cancel") })
    #expect(rows.filter { $0.contains("│ acme/web/DEPLOY") || $0.contains("│ x/R") }.count == 2)
  }

  @Test func scrollsAReportThatIsLongerThanItsBoxAndSaysThatThereIsMore() {
    var state = state()
    state.message = InterfaceMessage(lines: (1...20).map { "line \($0)" }, isError: true)
    let layout = InterfaceLayout(size: wide)
    #expect(InterfaceView.messageScrollLimit(of: state.message, visibleRows: layout.visibleRows) == 9)
    // Twelve lines fit: eleven of the report, and the one that says that there is more, in dim.
    var drawn = InterfaceView.draw(state, size: wide, home: nil)
    var rows = drawn.screen.text.components(separatedBy: "\n")
    let box = rows.firstIndex { $0.contains("╭─ messages ") }!
    #expect(rows[box + 1].contains("│ line 1 ") && rows[box + 11].contains("│ line 11 "))
    #expect(rows[box + 12].contains("│ ↑ ↓ more") && rows[box + 13].contains("╰"))
    #expect(
      drawn.screen.cell(
        x: rows[box + 12].distance(from: rows[box + 12].startIndex, to: rows[box + 12].firstIndex(of: "↑")!),
        y: box + 12
      ).style.dim)
    #expect(!rows.joined().contains("line 12"))
    // The keys that scroll show the lines that were hidden, down to the last one.
    press(&state, [.end])
    state.limitMessageScroll(to: 9)
    drawn = InterfaceView.draw(state, size: wide, home: nil)
    rows = drawn.screen.text.components(separatedBy: "\n")
    #expect(
      rows[box + 1].contains("│ line 10 ") && rows[box + 11].contains("│ line 20 ")
        && rows[box + 12].contains("↑ ↓ more"))
    // A report that fits has no such line, and draws as before.
    state.message = InterfaceMessage(lines: (1...12).map { "line \($0)" }, isError: true)
    rows = lines(state, wide)
    #expect(rows.contains { $0.contains("│ line 12 ") } && !rows.joined().contains("more"))
  }

  @Test func skipsTheLinesTheItemIsScrolledByAndCountsThem() {
    var state = state(selecting: token)
    #expect(InterfaceView.itemLines(state) == 9)
    press(&state, [.tab, .character("j"), .character("j")])
    let rows = lines(state, wide)
    #expect(rows[2].contains("│ type         token") && rows[8].contains("│ modified"))
    state.limitItemScroll(to: InterfaceView.itemLines(state) - InterfaceLayout(size: wide).visibleRows)
    #expect(state.itemScroll == 0)
    #expect(InterfaceView.itemLines(self.state(selecting: unreadable)) == 1)
    #expect(InterfaceView.itemLines(self.state()) == 2)
    #expect(InterfaceView.itemLines(self.state(items: [])) == 0)
  }

  @Test func neverDrawsAValueOfARealStore() throws {
    let values = ["not-a-real-value-1", "not-a-real-value-2", "not-a-real-value-3"]
    try withTestStore { store throws in
      let names = ["acme/TOKEN", "acme/web/URL", "me/KEY"]
      // The first is expired, and the second refers to an item that does not exist: two problems for the list to show.
      let extras = [["expires=2020-01-01"], ["--ref", "owner=nowhere/AT/ALL"], []]
      for ((name, value), extra) in zip(zip(names, values), extras) {
        let arguments = ["set", name, "type=token", "--ref", "account=me/KEY"] + extra
        #expect(run(arguments, store: store, input: FakeInput(standardInput: Array(value.utf8))).code == 0)
      }
      var state = InterfaceState(
        snapshot: try StoreSnapshot.read(in: testContext(store: store), today: { "2026-12-17" }))
      #expect(state.snapshot.problems.count == 2)
      press(&state, [.character("c")])
      let listed = InterfaceView.draw(state, size: wide, home: nil).screen.text
      #expect(listed.contains("acme/TOKEN: expired on 2020-01-01"))
      #expect(listed.contains("acme/web/URL: field owner refers to nowhere/AT/ALL, which does not exist"))
      press(&state, [.escape, .character("?")])
      #expect(InterfaceView.draw(state, size: wide, home: nil).screen.text.contains("moves in the tree"))
      press(&state, [.escape])
      for name in names {
        state.select(Fixtures.name(name))
        for key in [Key.character("?"), .escape, .character("c"), .escape, .tab, .tab] {
          press(&state, [key])
          let text = InterfaceView.draw(state, size: wide, home: nil).screen.text
          for value in values { #expect(!text.contains(value)) }
        }
        #expect(lines(state, wide).contains { $0.contains(name) })
      }
    }
  }
}
