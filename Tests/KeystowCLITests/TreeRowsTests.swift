import KeystowCore
import Testing

@testable import KeystowCLI

@Suite struct TreeRowsTests {
  private typealias Fixtures = InterfaceFixtures

  private func rows(
    _ items: [StoredItem] = Fixtures.items, open: [String] = [], filter: String = "", problems: [String] = []
  ) -> [TreeRow] {
    treeRows(
      items, open: Set(open.map(Fixtures.folder)), filter: filter, problems: Set(problems.map(Fixtures.name)))
  }

  private func folder(_ text: String, _ depth: Int, open isOpen: Bool) -> TreeRow {
    .folder(Fixtures.folder(text), depth: depth, isOpen: isOpen)
  }

  private func item(
    _ text: String, _ depth: Int, type: ItemType? = nil, isReadable: Bool = true, hasProblem: Bool = false
  ) -> TreeRow {
    .item(Fixtures.name(text), depth: depth, type: type, isReadable: isReadable, hasProblem: hasProblem)
  }

  @Test func closedFoldersShowAtTheTopOnly() {
    #expect(
      rows() == [folder("acme/", 0, open: false), folder("aws/", 0, open: false), folder("me/", 0, open: false)])
  }

  @Test func foldersNestThreeDeep() {
    let all = rows(open: ["acme/", "acme/web/", "aws/", "aws/prod/", "me/"])
    #expect(
      all == [
        folder("acme/", 0, open: true),
        folder("acme/web/", 1, open: true),
        item("acme/web/DATABASE_URL", 2, type: .connection),
        item("acme/web/TOKEN", 2, type: .token),
        folder("aws/", 0, open: true),
        item("aws/prod", 1),
        folder("aws/prod/", 1, open: true),
        item("aws/prod/ACCESS_KEY", 2, type: .apiKey),
        folder("me/", 0, open: true),
        item("me/SIGNING_KEY", 1, type: .privateKey),
      ])
    #expect(all.map(\.identity).first == .folder(Fixtures.folder("acme/")))
    #expect(all.map(\.identity)[2] == .item(Fixtures.name("acme/web/DATABASE_URL")))
  }

  @Test func aClosedFolderHidesEverythingUnderIt() {
    #expect(
      rows(open: ["acme/web/", "aws/"]) == [
        folder("acme/", 0, open: false),
        folder("aws/", 0, open: true),
        item("aws/prod", 1),
        folder("aws/prod/", 1, open: false),
        folder("me/", 0, open: false),
      ])
  }

  @Test func anItemAndAFolderOfTheSameNameBothShow() {
    let shown = rows(open: ["aws/", "aws/prod/"])
    #expect(shown.contains(item("aws/prod", 1)))
    #expect(shown.contains(folder("aws/prod/", 1, open: true)))
    #expect(Set(shown.map(\.identity)).count == shown.count)
  }

  @Test func theFilterIgnoresTheCaseOfASCIILettersAndMatchesTheFullName() {
    let expected: [TreeRow] = [
      folder("acme/", 0, open: true),
      folder("acme/web/", 1, open: true),
      item("acme/web/TOKEN", 2, type: .token),
    ]
    #expect(rows(filter: "token") == expected)
    #expect(rows(filter: "WEB/tok") == expected)
    #expect(rows(open: ["me/"], filter: "tOKEN") == expected)
  }

  @Test func theFilterOpensFoldersWhateverIsOpenAndKeepsOtherItemsOut() {
    #expect(
      rows(filter: "prod") == [
        folder("aws/", 0, open: true),
        item("aws/prod", 1),
        folder("aws/prod/", 1, open: true),
        item("aws/prod/ACCESS_KEY", 2, type: .apiKey),
      ])
    #expect(
      rows(filter: "ME/sig") == [folder("me/", 0, open: true), item("me/SIGNING_KEY", 1, type: .privateKey)])
  }

  @Test func aFilterThatMatchesNothingLeavesNoRow() {
    #expect(rows(filter: "nothing").isEmpty)
    #expect(rows(filter: "é").isEmpty)
    #expect(rows([]).isEmpty)
  }

  @Test func anUnreadableItemIsListedAndMarked() {
    let items = [Fixtures.item("a/UNKNOWN", isReadable: false), Fixtures.item("b")]
    #expect(
      rows(items, open: ["a/"]) == [
        folder("a/", 0, open: true), item("a/UNKNOWN", 1, isReadable: false), item("b", 0),
      ])
  }

  @Test func anItemWithAProblemIsMarked() {
    #expect(
      rows(open: ["me/"], problems: ["me/SIGNING_KEY", "acme/web/TOKEN"]) == [
        folder("acme/", 0, open: false), folder("aws/", 0, open: false), folder("me/", 0, open: true),
        item("me/SIGNING_KEY", 1, type: .privateKey, hasProblem: true),
      ])
  }

  @Test func enclosingFoldersRunFromTheOutermost() {
    #expect(
      RowIdentity.item(Fixtures.name("a/b/c")).enclosingFolders == [Fixtures.folder("a/"), Fixtures.folder("a/b/")])
    #expect(RowIdentity.folder(Fixtures.folder("a/b/")).enclosingFolders == [Fixtures.folder("a/")])
    #expect(RowIdentity.folder(Fixtures.folder("a/")).enclosingFolders.isEmpty)
    #expect(RowIdentity.item(Fixtures.name("a")).enclosingFolders.isEmpty)
  }

  @Test func aWideTerminalPutsTheTreeBesideTheItem() {
    let layout = InterfaceLayout(size: .init(columns: 120, lines: 40))
    #expect(!layout.isTooSmall)
    #expect(layout.isSideBySide)
    #expect(layout.treeWidth == 48)
    #expect(layout.itemX == 48)
    #expect(layout.itemWidth == 72)
    #expect(layout.paneTop == 1)
    #expect(layout.paneHeight == 38)
    #expect(layout.visibleRows == 36)
  }

  @Test func theTreeKeepsAtLeastThirtyColumnsBesideTheItem() {
    let layout = InterfaceLayout(size: .init(columns: 80, lines: 24))
    #expect(layout.isSideBySide)
    #expect(layout.treeWidth == 32)
    #expect(layout.itemX == 32)
    #expect(layout.itemWidth == 48)
    #expect(layout.paneHeight == 22)
    #expect(layout.visibleRows == 20)
  }

  @Test func belowEightyColumnsOneShowsAtATime() {
    let layout = InterfaceLayout(size: .init(columns: 79, lines: 24))
    #expect(!layout.isTooSmall)
    #expect(!layout.isSideBySide)
    #expect(layout.treeWidth == 79)
    #expect(layout.itemX == 0)
    #expect(layout.itemWidth == 79)
    #expect(layout.visibleRows == 20)
  }

  @Test func aSmallTerminalIsTooSmall() {
    #expect(InterfaceLayout(size: .init(columns: 39, lines: 24)).isTooSmall)
    #expect(InterfaceLayout(size: .init(columns: 80, lines: 9)).isTooSmall)
    #expect(!InterfaceLayout(size: .init(columns: 80, lines: 9)).isSideBySide)
    #expect(!InterfaceLayout(size: .init(columns: 40, lines: 10)).isTooSmall)
    #expect(InterfaceLayout(size: .init(columns: 40, lines: 10)).visibleRows == 6)
    #expect(InterfaceLayout(size: .init(columns: 1, lines: 1)).visibleRows == 0)
  }
}
