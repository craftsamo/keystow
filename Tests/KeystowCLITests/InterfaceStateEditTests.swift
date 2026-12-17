import KeystowCore
import Testing

@testable import KeystowCLI

/// `e` and the change that it makes, in the suite of `InterfaceStateTests.swift`, whose helpers they use.
extension InterfaceStateTests {
  /// An item that is protected and has a description.
  var sealed: StoredItem {
    StoredItem(
      name: Fixtures.name("acme/SEALED"),
      document: ItemDocument(exposure: .protected, fields: [FieldKey(.description): .text("a note")]), created: nil,
      modified: nil)
  }

  /// The state of a store that holds `sealed` among the fixtures, after `e` on `name`.
  func editing(_ name: ItemName? = nil, canSeal: Bool = true) -> InterfaceState {
    let snapshot = Fixtures.snapshot(items: Fixtures.items + [sealed])
    var state = InterfaceState(snapshot: snapshot)
    state.apply(snapshot, canSeal: canSeal)
    state.select(name ?? sealed.name)
    press(&state, [.character("e")])
    return state
  }

  /// The effect of a save that is asked for, or `nil`.
  func saved(_ state: inout InterfaceState) -> InterfaceEffect? {
    press(&state, [.control("s")]).first
  }

  @Test func eOpensTheFormOfTheSelectedItemsFieldsAndExposure() {
    let state = editing()
    #expect(state.form?.kind == .edit(sealed.name, current: sealed.document!))
    #expect(state.form?.exposure == .protected && state.form?.input(of: .field(.description))?.text == "a note")
  }

  @Test func eSaysWhyItOpensNoFormForAFolderNothingOrAnUnreadableItem() {
    var state = state()
    press(&state, [.character("e")])
    #expect(state.form == nil)
    #expect(state.message == InterfaceMessage(text: "select an item to edit it", isError: true))
    var empty = InterfaceState(snapshot: Fixtures.snapshot(items: []))
    press(&empty, [.character("e")])
    #expect(empty.form == nil && empty.message?.isError == true)
    let old = Fixtures.name("me/OLD_TOKEN")
    var unreadable = InterfaceState(
      snapshot: Fixtures.snapshot(items: [Fixtures.item(old.rawValue, isReadable: false)]))
    unreadable.select(old)
    press(&unreadable, [.character("e")])
    #expect(unreadable.form == nil)
    #expect(unreadable.message == InterfaceMessage(text: KeystowError.unreadable(old).message, isError: true))
  }

  @Test func aSaveWithNothingChangedClosesTheFormAndSaysSoWithNoEffect() {
    var state = editing()
    #expect(press(&state, [.control("s")]).isEmpty)
    #expect(state.form == nil && !state.isSaving && !state.waitsForTouchID)
    #expect(state.message == InterfaceMessage(text: "nothing changed", isError: false))
  }

  @Test func aSaveWithAChangeGivesTheEditEffectAndTakesNoKeyUntilTheResult() throws {
    var state = editing()
    press(&state, [.down, .down] + typing("x"))
    #expect(state.form?.input(of: .field(.description))?.text == "a notex")
    let effect = try #require(saved(&state))
    guard case .edit(let name, let changes) = effect else {
      Issue.record("an edit did not come")
      return
    }
    #expect(name == sealed.name && !changes.isEmpty && state.isSaving)
    #expect(press(&state, typing("y") + [.escape, .control("s"), .down]).isEmpty)
    #expect(state.form?.input(of: .field(.description))?.text == "a notex" && state.isSaving)
  }

  @Test func anEditThatTakesAnItemOutOfProtectedWaitsForTouchID() throws {
    var state = editing()
    press(&state, [.down, .right])
    #expect(state.form?.exposure == .inject)
    let effect = try #require(saved(&state))
    #expect(state.isSaving && state.waitsForTouchID)
    guard case .edit(_, let changes) = effect else { return }
    #expect(changes.exposure == .inject)
    // Only the keys that leave or stop act while the dialog waits.
    #expect(press(&state, [.character("q"), .escape, .enter]).isEmpty && state.form != nil)
    #expect(press(&state, [.control("z")]) == [.suspend])
    #expect(press(&state, [.control("c")]) == [.quit])
  }

  @Test func anEditThatLeavesTheExposureOrSealsTheItemWaitsForNoDialog() throws {
    var state = editing()
    press(&state, [.down, .down] + typing("x"))
    _ = try #require(saved(&state))
    #expect(state.isSaving && !state.waitsForTouchID)
    // An item that is not protected becomes protected where the store can seal: the value is sealed, which asks for nothing.
    var sealing = editing(token)
    press(&sealing, [.down, .right, .right])
    #expect(sealing.form?.exposure == .protected)
    _ = try #require(saved(&sealing))
    #expect(sealing.isSaving && !sealing.waitsForTouchID)
  }

  @Test func anEditIntoProtectedIsNotSavedWhereTheStoreCannotSeal() {
    var state = editing(token, canSeal: false)
    press(&state, [.down, .right, .right])
    #expect(state.form?.exposure == .protected)
    #expect(saved(&state) == nil && !state.isSaving && state.form?.focus == .exposure)
  }

  @Test func theChangeThatWasMadeClosesTheFormAndSaysWhatWasDone() {
    var state = editing()
    press(&state, [.down, .right])
    _ = saved(&state)
    state.finishChange(.edited(sealed.name, notices: []))
    #expect(state.form == nil && !state.isSaving && !state.waitsForTouchID)
    #expect(state.message == InterfaceMessage(text: "edited acme/SEALED", isError: false))
    let notices = [Notice.missingReference(item: token, field: FieldKey(.account), target: Fixtures.name("me/work"))]
    state.finishChange(.edited(token, notices: notices + notices))
    #expect(state.message == InterfaceMessage(lines: (notices + notices).map(\.message), isError: false))
  }

  @Test func aChangeThatFailsKeepsTheFormAndSaysWhyAndAPartialFailureSaysWhatWasDone() {
    var state = editing()
    press(&state, [.down, .right])
    _ = saved(&state)
    state.failChange(KeystowError.notApproved(.cancelled))
    #expect(!state.isSaving && !state.waitsForTouchID && state.form?.exposure == .inject)
    #expect(state.form?.message == KeystowError.notApproved(.cancelled).message)
    #expect(state.message == nil)
    // A change that stopped part way closes the form: its cause, and each change before it, in the box.
    let partial = PartialFailure(
      cause: KeystowError.keychain(operation: "renaming", status: -1),
      changes: [.renamed(from: token, to: Fixtures.name("acme/web/NEW")), .referencesRewritten(in: sealed.name)])
    state.failChange(partial)
    #expect(state.form == nil)
    #expect(state.message?.isError == true && state.message?.lines.count == 3)
    #expect(
      state.message?.lines.dropFirst() == [
        "before the failure, acme/web/TOKEN was renamed to acme/web/NEW",
        "before the failure, the references in acme/SEALED were rewritten",
      ])
  }
}
