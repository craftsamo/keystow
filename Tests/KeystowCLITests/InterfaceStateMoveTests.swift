import KeystowCore
import Testing

@testable import KeystowCLI

/// `m` and the form of a move, in the suite of `InterfaceStateTests.swift`, whose helpers they use.
extension InterfaceStateTests {
  /// The state after `m` on `identity`, with the name row emptied and `text` typed in it, or as it was when `text` is
  /// `nil`.
  func moving(_ identity: RowIdentity, to text: String? = nil, in snapshot: StoreSnapshot? = nil) -> InterfaceState {
    let snapshot = snapshot ?? Fixtures.snapshot()
    var state = InterfaceState(snapshot: snapshot)
    switch identity {
    case .item(let name): state.select(name)
    case .folder(let folder):
      // From an item in the folder, `h` goes up to its folders: the nearest first.
      state.select(snapshot.items.first { folder.contains($0.name) }?.name ?? token)
      for _ in 0..<4 where state.selected != identity { press(&state, [.character("h")]) }
    }
    press(&state, [.character("m")])
    if let text { press(&state, [.control("u")] + typing(text)) }
    return state
  }

  @Test func mOpensTheFormOfARenameWithTheNamePrefilled() {
    #expect(moving(.item(token)).form?.kind == .moveItem(token))
    #expect(moving(.item(token)).form?.name.text == "acme/web/TOKEN")
    let folder = Fixtures.folder("acme/web/")
    #expect(moving(.folder(folder)).form?.kind == .moveFolder(folder))
    #expect(moving(.folder(folder)).form?.name.text == "acme/web/")
    #expect(moving(.folder(folder)).form?.rows == [.name])
  }

  @Test func mSaysThatThereIsNothingToMoveWhereNothingIsSelected() {
    var state = InterfaceState(snapshot: Fixtures.snapshot(items: []))
    press(&state, [.character("m")])
    #expect(state.form == nil)
    #expect(state.message == InterfaceMessage(text: "select an item or a folder to move it", isError: true))
  }

  @Test func theNameThatIsTheSameIsNoProblemUntilASaveIsAskedFor() {
    var state = moving(.item(token))
    let existing = Set(Fixtures.items.map(\.name))
    #expect(state.form?.problems(existing: existing, canSeal: true).isEmpty == true)
    #expect(press(&state, [.enter]).isEmpty && !state.isSaving)
    #expect(state.form?.problems(existing: existing, canSeal: true)[.name] == "the name is the same")
  }

  @Test(arguments: [
    ("acme/web/DATABASE_URL", "acme/web/DATABASE_URL: the item exists already"),
    ("acme//X", KeystowError.invalidName.message),
  ])
  func aNameThatIsTakenOrNotValidIsTheProblemOfTheRowAtOnce(_ text: String, _ problem: String) {
    let state = moving(.item(token), to: text)
    #expect(state.form?.problems(existing: Set(Fixtures.items.map(\.name)), canSeal: true)[.name] == problem)
  }

  @Test func anItemMovedToAFolderOrAFolderToAnItemIsRefusedAsMvRefusesIt() {
    let existing = Set(Fixtures.items.map(\.name))
    let usage = KeystowError.invalidUsage(reason: "mv renames an item to an item, or a folder to a folder ending in /")
    var item = moving(.item(token), to: "acme/web/")
    // The folder's slash at the end is how a name that is not finished looks, until a save is asked for.
    #expect(item.form?.problems(existing: existing, canSeal: true).isEmpty == true)
    _ = item.handle(.enter, layout: wide)
    #expect(item.form?.problems(existing: existing, canSeal: true)[.name] == usage.message)
    let folder = moving(.folder(Fixtures.folder("acme/web/")), to: "acme/web2")
    #expect(folder.form?.problems(existing: existing, canSeal: true)[.name] == usage.message)
    let inside = moving(.folder(Fixtures.folder("acme/")), to: "acme/web/")
    let reason = "a folder cannot move into itself or a folder inside it"
    #expect(
      inside.form?.problems(existing: existing, canSeal: true)[.name]
        == KeystowError.invalidUsage(reason: reason).message)
  }

  @Test func aFolderThatWouldTakeTheNameOfAnItemInTheFolderItMovesToIsRefused() {
    let items = ["a/X", "a/Y", "b/X"].map { Fixtures.item($0) }
    let snapshot = Fixtures.snapshot(items: items)
    let state = moving(.folder(Fixtures.folder("a/")), to: "b/", in: snapshot)
    let existing = Set(items.map(\.name))
    #expect(state.form?.problems(existing: existing, canSeal: true)[.name] == "b/X: the item exists already")
    let free = moving(.folder(Fixtures.folder("a/")), to: "c/", in: snapshot)
    #expect(free.form?.problems(existing: existing, canSeal: true).isEmpty == true)
  }

  @Test func anItemThatCannotBeReadIsRefusedFirstWithTheMessageThatMvGives() {
    let old = Fixtures.name("me/OLD_TOKEN")
    let items = Fixtures.items + [Fixtures.item(old.rawValue, isReadable: false)]
    let snapshot = Fixtures.snapshot(items: items)
    let (existing, message) = (Set(items.map(\.name)), KeystowError.unreadable(old).message)
    // The form says so at once, before the name is changed, and whatever the new name is: taken, or not valid.
    for text in [nil, "acme/web/TOKEN", "acme//X", "me/NEW"] {
      let state = moving(.item(old), to: text, in: snapshot)
      #expect(state.unreadableNames == [old])
      #expect(state.form?.problems(existing: existing, canSeal: true, unreadable: [old])[.name] == message)
    }
    var item = moving(.item(old), to: "me/NEW", in: snapshot)
    #expect(press(&item, [.enter]).isEmpty && !item.isSaving && item.form?.focus == .name)
    // A folder is refused for an item in it that cannot be read; a folder that holds none is not.
    let folder = moving(.folder(Fixtures.folder("me/")), to: "site/", in: snapshot)
    #expect(folder.form?.problems(existing: existing, canSeal: true, unreadable: [old])[.name] == message)
    var other = moving(.folder(Fixtures.folder("acme/")), to: "site/", in: snapshot)
    #expect(other.form?.problems(existing: existing, canSeal: true, unreadable: [old]).isEmpty == true)
    #expect(press(&other, [.enter]).count == 1)
  }

  @Test func aSaveGivesTheMoveEffectAndTakesNoKeyUntilTheResult() throws {
    var state = moving(.item(token), to: "acme/web/API_TOKEN")
    let effect = try #require(press(&state, [.enter]).first)
    guard case .move(let target) = effect else {
      Issue.record("a move did not come")
      return
    }
    #expect(target.item?.from == token && target.item?.to == Fixtures.name("acme/web/API_TOKEN") && state.isSaving)
    #expect(!state.waitsForTouchID && press(&state, typing("x") + [.escape, .enter]).isEmpty && state.form != nil)
    var folder = moving(.folder(Fixtures.folder("acme/web/")), to: "site/")
    let moved = press(&folder, [.control("s")])
    #expect(moved == [.move(try MoveTarget.parse(old: "acme/web/", new: "site/"))] && folder.isSaving)
  }

  @Test func aMoveThatIsMadeSelectsWhatItMovedAndSaysSo() throws {
    let item = try MoveTarget.parse(old: "acme/web/TOKEN", new: "acme/web/API_TOKEN")
    let notice = Notice.unreadableItemsMayReferToOldNames(count: 1)
    let outcome = ChangeOutcome.moved(item, notices: [])
    #expect(
      outcome.select == itemID("acme/web/API_TOKEN") && outcome.done == "moved acme/web/TOKEN to acme/web/API_TOKEN")
    let folder = ChangeOutcome.moved(try MoveTarget.parse(old: "acme/web/", new: "site/"), notices: [notice])
    #expect(folder.select == folderID("site/") && folder.done == "moved acme/web/ to site/")
    var state = moving(.item(token), to: "acme/web/API_TOKEN")
    _ = press(&state, [.enter])
    state.finishChange(folder)
    #expect(state.form == nil && !state.isSaving)
    #expect(state.message == InterfaceMessage(lines: [notice.message], isError: false))
  }

  @Test func escapeCancelsTheMoveAndNothingIsAskedFor() {
    var state = moving(.item(token), to: "acme/web/API_TOKEN")
    #expect(press(&state, [.escape]).isEmpty && state.form == nil && state.message == nil)
  }
}
