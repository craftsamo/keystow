import KeystowCore
import Testing

@testable import KeystowCLI

/// `d` and the box that asks, in the suite of `InterfaceStateTests.swift`, whose helpers they use.
extension InterfaceStateTests {
  /// An item that refers to `token`.
  var deploy: StoredItem {
    let document = ItemDocument(exposure: .inject, fields: [try! FieldKey("source"): .reference(token)])
    return StoredItem(name: Fixtures.name("acme/web/DEPLOY"), document: document, created: nil, modified: nil)
  }

  /// The state of a store that holds `deploy` among the fixtures, after `d` on `identity`.
  func removing(_ identity: RowIdentity? = nil) -> InterfaceState {
    var state = InterfaceState(snapshot: Fixtures.snapshot(items: Fixtures.items + [deploy]))
    if case .item(let name)? = identity { state.select(name) }
    press(&state, [.character("d")])
    return state
  }

  @Test func dAsksAboutTheSelectedItemAndNothingElseActsButYAndTheKeysThatCancel() {
    var state = removing(.item(token))
    #expect(state.removal == token && state.form == nil)
    // The keys that browse, filter or leave do nothing while the box asks.
    #expect(press(&state, typing("jkq/?cvemdo") + [.down, .enter, .tab, .pasted([0x61])]).isEmpty)
    #expect(state.removal == token && state.selected == itemID("acme/web/TOKEN") && !state.isFiltering)
    #expect(state.overlay == nil && state.form == nil && state.message == nil)
    #expect(press(&state, [.character("n")]).isEmpty && state.removal == nil)
    state = removing(.item(token))
    #expect(press(&state, [.escape]).isEmpty && state.removal == nil && state.message == nil)
  }

  @Test func dSaysWhyItAsksAboutNoFolderAndNoRowThatIsNotThere() {
    var state = state()
    press(&state, [.character("d")])
    #expect(state.removal == nil)
    #expect(state.message == InterfaceMessage(text: "select an item to remove it; rm takes no folder", isError: true))
    var empty = InterfaceState(snapshot: Fixtures.snapshot(items: []))
    press(&empty, [.character("d")])
    #expect(
      empty.removal == nil && empty.message == InterfaceMessage(text: "select an item to remove it", isError: true))
  }

  @Test func yGivesTheRemoveEffectAndTakesNoKeyUntilTheResult() {
    var state = removing(.item(token))
    #expect(press(&state, [.character("y")]) == [.remove(token)] && state.isSaving)
    #expect(press(&state, typing("ynq") + [.escape]).isEmpty && state.removal == token)
    #expect(press(&state, [.control("z")]) == [.suspend] && press(&state, [.control("c")]) == [.quit])
  }

  @Test func aRemovalThatWasMadeSaysSoAndTheSelectionGoesToTheNearestRow() {
    var state = removing(.item(token))
    _ = press(&state, [.character("y")])
    let outcome = ChangeOutcome.removed(token, notices: [])
    #expect(outcome.select == nil && outcome.done == "removed acme/web/TOKEN")
    state.finishChange(outcome)
    #expect(state.removal == nil && !state.isSaving)
    #expect(state.message == InterfaceMessage(text: "removed acme/web/TOKEN", isError: false))
    state.apply(Fixtures.snapshot(items: Fixtures.items.filter { $0.name != token }))
    #expect(state.selected == itemID("acme/web/DATABASE_URL"))
    let notice = Notice.removedReference(item: deploy.name, field: try! FieldKey("source"), target: token)
    state.finishChange(.removed(token, notices: [notice, notice]))
    #expect(state.message == InterfaceMessage(lines: [notice.message, notice.message], isError: false))
  }

  @Test func aRemovalThatFailsClosesTheBoxAndSaysWhyAndOneThatStoppedPartWayListsWhatWasDone() {
    var state = removing(.item(token))
    _ = press(&state, [.character("y")])
    state.failChange(KeystowError.notFound(token))
    #expect(state.removal == nil && !state.isSaving)
    #expect(state.message == InterfaceMessage(text: KeystowError.notFound(token).message, isError: true))
    state = removing(.item(token))
    state.failChange(PartialFailure(cause: KeystowError.notFound(token), changes: [.removed(deploy.name)]))
    #expect(state.removal == nil)
    #expect(
      state.message?.lines == [KeystowError.notFound(token).message, "before the failure, acme/web/DEPLOY was removed"])
  }
}
