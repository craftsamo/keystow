import KeystowCore
import Testing

@testable import KeystowCLI

/// The keys of the state, in the suite of `InterfaceStateTests.swift`, whose helpers they use.
extension InterfaceStateTests {
  @Test func theSelectionMovesAndStopsAtTheEnds() {
    var state = state()
    press(&state, [.up])
    #expect(state.selected == folderID("acme/"))
    press(&state, [.down, .character("j")])
    #expect(state.selected == folderID("me/"))
    press(&state, [.down, .pageDown])
    #expect(state.selected == folderID("me/"))
    press(&state, [.character("k")])
    #expect(state.selected == folderID("aws/"))
    press(&state, [.end])
    #expect(state.selectedRow == 2)
    press(&state, [.home])
    #expect(state.selectedRow == 0)
  }

  @Test func foldersOpenCloseAndGoToTheFolderAbove() {
    var state = state()
    press(&state, [.right])
    #expect(state.open == [Fixtures.folder("acme/")])
    press(&state, [.right])
    #expect(state.selected == folderID("acme/web/"))
    press(&state, [.character("l"), .right])
    #expect(state.selected == itemID("acme/web/DATABASE_URL"))
    press(&state, [.left])
    #expect(state.selected == folderID("acme/web/"))
    press(&state, [.left])
    #expect(state.open == [Fixtures.folder("acme/")] && state.selected == folderID("acme/web/"))
    press(&state, [.character("h")])
    #expect(state.selected == folderID("acme/"))
    press(&state, [.left, .left])
    #expect(state.open.isEmpty && state.selected == folderID("acme/"))
  }

  @Test func enterTogglesAFolder() {
    var state = state()
    press(&state, [.enter])
    #expect(state.open == [Fixtures.folder("acme/")] && state.rows.count == 4)
    press(&state, [.enter])
    #expect(state.open.isEmpty && state.rows.count == 3)
  }

  @Test func theTreeTopKeepsTheSelectedRowInView() {
    var state = opened(short)
    #expect(state.rows.count == 10 && state.selected == itemID("me/SIGNING_KEY"))
    #expect(state.treeTop == 4)
    press(&state, [.home], layout: short)
    #expect(state.treeTop == 0 && state.selectedRow == 0)
    press(&state, [.pageDown], layout: short)
    #expect(state.selectedRow == 6 && state.treeTop == 1)
    press(&state, [.end], layout: short)
    #expect(state.selectedRow == 9 && state.treeTop == 4)
    press(&state, [.pageUp], layout: short)
    #expect(state.selectedRow == 3 && state.treeTop == 3)
    press(&state, [.down, .up, .up], layout: short)
    #expect(state.selectedRow == 2 && state.treeTop == 2)
    press(&state, [.up, .up, .up], layout: short)
    #expect(state.selectedRow == 0 && state.treeTop == 0)
  }

  @Test func theTreeTopFollowsTheTerminalWhenItShrinks() {
    var state = opened(wide)
    #expect(state.treeTop == 0 && state.selectedRow == 9)
    state.fit(to: short)
    #expect(state.treeTop == 4)
  }

  @Test func enterAndTabSideBySide() {
    var state = state()
    state.select(token)
    press(&state, [.enter])
    #expect(state.focus == .item && !state.showsItem)
    press(&state, [.down, .down, .character("j"), .up], layout: wide)
    #expect(state.itemScroll == 2 && state.selected == .item(token))
    press(&state, [.pageDown, .right, .left, .enter])
    #expect(state.itemScroll == 38 && state.selected == .item(token) && state.focus == .item)
    press(&state, [.home])
    #expect(state.itemScroll == 0)
    press(&state, [.up, .up, .up])
    #expect(state.itemScroll == 0)
    press(&state, [.escape])
    #expect(state.focus == .tree)
    press(&state, [.tab])
    #expect(state.focus == .item)
    press(&state, [.down, .tab, .down])
    #expect(state.focus == .tree && state.selected != .item(token) && state.itemScroll == 0)
  }

  @Test func enterAndTabOneAtATime() {
    var state = state()
    state.select(token)
    press(&state, [.enter], layout: narrow)
    #expect(state.showsItem)
    press(&state, [.down, .down], layout: narrow)
    #expect(state.itemScroll == 2 && state.selected == .item(token))
    press(&state, [.left], layout: narrow)
    #expect(!state.showsItem)
    press(&state, [.right], layout: narrow)
    #expect(state.showsItem)
    press(&state, [.escape], layout: narrow)
    #expect(!state.showsItem)
    press(&state, [.tab], layout: narrow)
    #expect(state.showsItem)
    press(&state, [.tab], layout: narrow)
    #expect(!state.showsItem && state.focus == .tree)
  }

  @Test func rightOnAnItemSideBySideDoesNothing() {
    var state = state()
    state.select(token)
    press(&state, [.right])
    #expect(!state.showsItem && state.focus == .tree && state.selected == .item(token))
  }

  @Test func theItemScrollStaysWithinWhatTheItemCanScroll() {
    var state = state()
    state.select(token)
    press(&state, [.tab, .pageDown, .pageDown])
    #expect(state.itemScroll == 72)
    state.limitItemScroll(to: 5)
    #expect(state.itemScroll == 5)
  }

  @Test func theFilterNarrowsTheTreeAndTheSelectionFollows() {
    var state = state()
    press(&state, [.character("/")] + typing("ToK"))
    #expect(state.isFiltering && state.filter == "ToK")
    #expect(state.rows.count == 3)
    #expect(state.selected == folderID("acme/"))
    press(&state, typing("x"))
    #expect(state.rows.isEmpty && state.selected == nil)
    press(&state, [.backspace])
    #expect(state.filter == "ToK" && state.selected == .item(token))
    press(&state, [.enter])
    #expect(!state.isFiltering && state.filter == "ToK" && state.rows.count == 3)
    press(&state, [.escape])
    #expect(state.filter.isEmpty && state.selected == .item(token))
    #expect(state.open == [Fixtures.folder("acme/"), Fixtures.folder("acme/web/")])
    press(&state, [.escape])
    #expect(state.selected == .item(token))
  }

  @Test func theFilterTextCanBeEditedAgainAndEscapeEndsIt() {
    var state = state()
    press(&state, [.character("/")] + typing("prod") + [.enter, .character("/")])
    #expect(state.isFiltering && state.filter == "prod")
    #expect(state.selected == itemID("aws/prod"))
    press(&state, [.down, .down])
    #expect(state.selected == itemID("aws/prod/ACCESS_KEY"))
    press(&state, [.up, .up, .up])
    #expect(state.selected == folderID("aws/"))
    press(&state, [.escape])
    #expect(!state.isFiltering && state.filter.isEmpty && state.selected == folderID("aws/"))
    #expect(state.rows.count == 3)
  }

  @Test func whileFilteringLettersAreTextAndBackspaceOnNothingStays() {
    var state = state()
    press(&state, [.backspace, .character("/"), .backspace])
    #expect(state.isFiltering && state.filter.isEmpty)
    #expect(press(&state, typing("qcjk?/rnvedyo")).isEmpty)
    #expect(state.filter == "qcjk?/rnvedyo" && state.overlay == nil && state.isFiltering)
    #expect(press(&state, [.control("c")]) == [.quit])
    #expect(press(&state, [.control("z")]) == [.suspend])
  }

  @Test func problemsListAndEnterGoesToTheItem() {
    let problems: [StoreProblem] = [
      .missingReference(item: token, field: FieldKey(.account), target: Fixtures.name("me/work")),
      .unreadable(item: Fixtures.name("aws/prod")),
      .storeUnavailable(reason: "locked"),
    ]
    var state = state(problems: problems)
    press(&state, [.character("c")])
    #expect(state.overlay == .problems(selected: 0))
    press(&state, [.down, .down, .down])
    #expect(state.overlay == .problems(selected: 2))
    press(&state, [.up, .enter])
    #expect(state.overlay == nil && state.selected == itemID("aws/prod"))
    #expect(state.open == [Fixtures.folder("aws/")])
    press(&state, [.character("c"), .enter])
    #expect(state.selected == .item(token))
    #expect(state.open == [Fixtures.folder("aws/"), Fixtures.folder("acme/"), Fixtures.folder("acme/web/")])
    let marked = state.rows.filter { if case .item(_, _, _, _, true) = $0 { true } else { false } }
    #expect(marked.map(\.identity) == [.item(token), itemID("aws/prod")])
    press(&state, [.character("c"), .down, .down, .enter])
    #expect(state.overlay == .problems(selected: 2) && state.selected == .item(token))
    press(&state, [.escape])
    #expect(state.overlay == nil)
    #expect(press(&state, [.character("c"), .character("q")]) == [.quit])
    #expect(state.overlay == .problems(selected: 0))
  }

  @Test func enterOnAProblemShowsTheItemAsWell() {
    let problems: [StoreProblem] = [.unreadable(item: token), .storeUnavailable(reason: "locked")]
    var state = state(problems: problems)
    press(&state, [.character("c"), .enter])
    #expect(state.selected == .item(token) && state.focus == .item && !state.showsItem)
    var narrowState = self.state(problems: problems)
    press(&narrowState, [.character("c"), .enter], layout: narrow)
    #expect(narrowState.selected == .item(token) && narrowState.showsItem && narrowState.overlay == nil)
    // A problem of the store has no item to go to.
    press(&narrowState, [.escape, .character("c"), .down, .enter], layout: narrow)
    #expect(narrowState.overlay == .problems(selected: 1))
  }

  @Test func goingToAProblemEndsAFilterThatHidesIt() {
    var state = state(problems: [.unreadable(item: token)])
    press(&state, [.character("/")] + typing("zzz") + [.enter, .character("c"), .enter])
    #expect(state.filter.isEmpty && state.selected == .item(token) && state.overlay == nil)
  }

  @Test func noProblemsSaysSo() {
    var state = state()
    press(&state, [.character("c")])
    #expect(state.overlay == nil)
    #expect(state.message == InterfaceMessage(text: "no problems found", isError: false))
  }

  @Test func effectsComeFromTheirKeys() {
    var state = state()
    #expect(press(&state, [.character("o")]).isEmpty)
    #expect(state.message == InterfaceMessage(text: "select an item to open its url", isError: true))
    state.select(token)
    #expect(press(&state, [.character("o")]) == [.openURL(token)])
    #expect(state.message == nil)
    #expect(
      press(&state, [.character("r"), .character("q"), .control("c"), .control("z")]) == [
        .reload, .quit, .quit, .suspend,
      ])
  }

  @Test func helpScrollsAndAnyOtherKeyClosesIt() {
    var state = state()
    #expect(press(&state, [.character("?")]).isEmpty && state.overlay == .help(offset: 0))
    press(&state, [.down, .down, .pageDown])
    #expect(state.overlay == .help(offset: 38))
    state.limitHelpScroll(to: 3)
    #expect(state.overlay == .help(offset: 3))
    press(&state, [.up])
    #expect(state.overlay == .help(offset: 2))
    press(&state, [.pageUp])
    #expect(state.overlay == .help(offset: 0))
    press(&state, [.end])
    state.limitHelpScroll(to: 7)
    #expect(state.overlay == .help(offset: 7))
    press(&state, [.home])
    #expect(state.overlay == .help(offset: 0))
    #expect(press(&state, [.character("j")]).isEmpty)
    #expect(state.overlay == nil && state.selected == folderID("acme/"))
    state.limitHelpScroll(to: 3)
    #expect(state.overlay == nil)
    for key in [Key.enter, .tab, .escape, .character("?"), .character("/")] {
      press(&state, [.character("?"), key])
      #expect(state.overlay == nil && !state.isFiltering)
    }
  }

  @Test func theKeysThatLeaveOrStopActFromTheHelpAndTheProblemsToo() {
    var state = state(problems: [.unreadable(item: token)])
    #expect(press(&state, [.character("?"), .character("q")]) == [.quit])
    #expect(press(&state, [.control("c")]) == [.quit])
    #expect(press(&state, [.control("z")]) == [.suspend])
    #expect(state.overlay == .help(offset: 0))
    press(&state, [.character("j"), .character("c")])
    #expect(press(&state, [.control("c"), .control("z")]) == [.quit, .suspend])
    #expect(state.overlay == .problems(selected: 0))
  }

  @Test func endScrollsTheItemToItsEndAndSlashShowsTheTreeAgain() {
    var state = state()
    state.select(token)
    press(&state, [.tab, .end])
    #expect(state.itemScroll > 1000 && state.selected == .item(token))
    state.limitItemScroll(to: 5)
    #expect(state.itemScroll == 5)
    press(&state, [.tab, .enter], layout: narrow)
    #expect(state.showsItem)
    press(&state, [.character("/")], layout: narrow)
    #expect(state.isFiltering && !state.showsItem)
  }

  @Test func theKeysOfLaterLayersDoNothing() {
    var state = state()
    state.select(token)
    let before = state.selected
    #expect(press(&state, typing("nvemdy")).isEmpty)
    #expect(state.message == nil && state.selected == before && state.overlay == nil && !state.isFiltering)
  }

  @Test func theNextKeyClearsTheMessageButAPasteDoesNot() {
    var state = state()
    press(&state, [.character("o")])
    #expect(state.message != nil)
    press(&state, [.pasted([0x61]), .pasteTooLarge, .invalid])
    #expect(state.message != nil)
    press(&state, [.down])
    #expect(state.message == nil)
  }
}
