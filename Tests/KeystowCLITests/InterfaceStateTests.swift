import KeystowCore
import Testing

@testable import KeystowCLI

/// The tests of the state apart from its keys, which `InterfaceStateKeysTests.swift` adds to this suite along with the
/// helpers that they share.
@Suite struct InterfaceStateTests {
  typealias Fixtures = InterfaceFixtures

  /// 120×40: side by side, 36 rows in the tree.
  let wide = InterfaceLayout(size: .init(columns: 120, lines: 40))
  /// 79×24: one at a time.
  let narrow = InterfaceLayout(size: .init(columns: 79, lines: 24))
  /// 80×10: side by side, 6 rows in the tree.
  let short = InterfaceLayout(size: .init(columns: 80, lines: 10))

  let token = Fixtures.name("acme/web/TOKEN")
  let signing = Fixtures.name("me/SIGNING_KEY")

  func state(problems: [StoreProblem] = []) -> InterfaceState {
    InterfaceState(snapshot: Fixtures.snapshot(problems: problems))
  }

  /// The state with every folder open.
  func opened(_ layout: InterfaceLayout? = nil) -> InterfaceState {
    var state = state()
    if let layout { state.fit(to: layout) }
    for name in ["acme/web/DATABASE_URL", "aws/prod/ACCESS_KEY", "me/SIGNING_KEY"] { state.select(Fixtures.name(name)) }
    return state
  }

  @discardableResult
  func press(_ state: inout InterfaceState, _ keys: [Key], layout: InterfaceLayout? = nil) -> [InterfaceEffect] {
    keys.compactMap { state.handle($0, layout: layout ?? wide) }
  }

  func typing(_ text: String) -> [Key] { text.map { .character($0) } }

  func folderID(_ text: String) -> RowIdentity { .folder(Fixtures.folder(text)) }

  func itemID(_ text: String) -> RowIdentity { .item(Fixtures.name(text)) }

  @Test func theFirstRowStartsSelectedAndFoldersStartClosed() {
    let state = state()
    #expect(state.selected == folderID("acme/"))
    #expect(state.selectedRow == 0)
    #expect(state.open.isEmpty)
    #expect(state.rows.count == 3)
    #expect(state.selectedDetails == nil)
    #expect(state.focus == .tree && !state.showsItem && !state.isFiltering && state.overlay == nil)
  }

  @Test func anEmptyStoreSelectsNothingAndEveryKeyIsHarmless() {
    var state = InterfaceState(snapshot: Fixtures.snapshot(items: []))
    #expect(state.selected == nil && state.rows.isEmpty)
    press(&state, [.down, .up, .home, .end, .pageDown, .right, .left, .enter, .tab, .escape])
    #expect(state.selected == nil && state.treeTop == 0)
  }

  @Test func onlyTheKeysThatLeaveOrStopActWhileTheStoreIsNotReadYet() {
    var state = InterfaceState()
    #expect(state.isReading && state.rows.isEmpty && state.selected == nil)
    #expect(press(&state, typing("c/o?rj") + [.enter, .down, .tab]).isEmpty)
    #expect(!state.isFiltering && state.overlay == nil && state.message == nil)
    #expect(press(&state, [.character("q"), .control("c"), .control("z")]) == [.quit, .quit, .suspend])
    state.apply(Fixtures.snapshot())
    #expect(!state.isReading && state.selected == folderID("acme/"))
    #expect(press(&state, [.character("r")]) == [.reload])
  }

  @Test func onlyTheKeysThatLeaveOrStopActWhileTheTerminalIsTooSmall() {
    let tooSmall = InterfaceLayout(size: .init(columns: 39, lines: 24))
    var state = state()
    #expect(press(&state, typing("jc/o?r") + [.enter, .down, .tab], layout: tooSmall).isEmpty)
    #expect(state.selected == folderID("acme/") && !state.isFiltering && state.overlay == nil && state.message == nil)
    #expect(
      press(&state, [.character("q"), .control("c"), .control("z")], layout: tooSmall) == [.quit, .quit, .suspend])
    press(&state, [.character("/")])
    // `q` is text while the filter is typed.
    #expect(press(&state, [.character("q")], layout: tooSmall).isEmpty && state.filter.isEmpty)
    #expect(press(&state, [.control("c")], layout: tooSmall) == [.quit])
  }

  @Test func theSelectedItemHasItsDetails() {
    var state = state()
    state.select(token)
    #expect(state.selectedDetails?.item.name == token)
    #expect(state.selectedDetails?.existing.count == 5)
  }

  @Test func aReloadKeepsTheSelectionAndDropsVanishedFolders() {
    var state = opened()
    state.select(token)
    let withoutDatabase = Array(Fixtures.items.filter { $0.name.rawValue != "acme/web/DATABASE_URL" })
    state.apply(Fixtures.snapshot(items: withoutDatabase))
    #expect(state.selected == .item(token))
    state.apply(Fixtures.snapshot(items: withoutDatabase.filter { !$0.name.rawValue.hasPrefix("acme/") }))
    #expect(state.selected == folderID("aws/"))
    #expect(state.open == [Fixtures.folder("aws/"), Fixtures.folder("aws/prod/"), Fixtures.folder("me/")])
    #expect(state.selectedRow == 0)
  }

  @Test func aRemovedItemLeavesTheSelectionOnTheNearestRowBefore() {
    var state = opened()
    state.select(token)
    state.apply(Fixtures.snapshot(items: Fixtures.items.filter { $0.name != token }))
    #expect(state.selected == itemID("acme/web/DATABASE_URL"))
    state.apply(Fixtures.snapshot(items: Fixtures.items.filter { $0.name.rawValue.hasPrefix("aws/") }))
    #expect(state.selected == folderID("aws/"))
  }

  @Test func aReloadSelectsTheRenamedRow() {
    var state = opened()
    state.select(token)
    let renamed = Fixtures.item("acme/web/API_TOKEN", type: .token)
    let items = Fixtures.items.filter { $0.name != token } + [renamed]
    state.apply(Fixtures.snapshot(items: items), selecting: .item(renamed.name))
    #expect(state.selected == .item(renamed.name))
    let moved = [Fixtures.item("site/TOKEN"), Fixtures.item("site/web/DATABASE_URL")]
    state.apply(Fixtures.snapshot(items: moved), selecting: folderID("site/web/"))
    #expect(state.selected == folderID("site/web/"))
    #expect(state.open.contains(Fixtures.folder("site/")))
    state.apply(Fixtures.snapshot(items: moved), selecting: itemID("nowhere"))
    #expect(state.selected == folderID("site/web/"))
  }

  @Test func aRenamedFolderThatTheFilterHidesEndsTheFilter() {
    var state = state()
    let moved = [Fixtures.item("site/TOKEN"), Fixtures.item("site/web/DATABASE_URL")]
    press(&state, [.character("/")] + typing("me/") + [.enter])
    state.apply(Fixtures.snapshot(items: moved), selecting: folderID("site/web/"))
    #expect(state.filter.isEmpty && !state.isFiltering && state.selected == folderID("site/web/"))
    press(&state, [.character("/")] + typing("web") + [.enter])
    state.apply(Fixtures.snapshot(items: moved), selecting: folderID("site/web/"))
    #expect(state.filter == "web" && state.selected == folderID("site/web/"))
  }

  @Test func aReloadFillsAnEmptySelectionAndClampsTheProblemList() {
    var state = InterfaceState(snapshot: Fixtures.snapshot(items: []))
    state.apply(Fixtures.snapshot(problems: [.unreadable(item: token), .unreadable(item: signing)]))
    #expect(state.selected == folderID("acme/"))
    press(&state, [.character("c"), .down])
    state.apply(Fixtures.snapshot(problems: [.unreadable(item: token)]))
    #expect(state.overlay == .problems(selected: 0))
    state.apply(Fixtures.snapshot())
    #expect(state.overlay == nil)
  }

  @Test func selectingAnItemOpensItsFoldersAndEndsAFilterThatHidesIt() {
    var state = state()
    state.select(Fixtures.name("nowhere/AT/ALL"))
    #expect(state.selected == folderID("acme/") && state.open.isEmpty)
    press(&state, [.character("/")] + typing("me/") + [.enter])
    state.select(signing)
    #expect(state.filter == "me/" && state.selected == .item(signing))
    state.select(Fixtures.name("aws/prod"))
    #expect(state.filter.isEmpty && !state.isFiltering && state.selected == itemID("aws/prod"))
    #expect(state.open == [Fixtures.folder("me/"), Fixtures.folder("aws/")])
  }
}
