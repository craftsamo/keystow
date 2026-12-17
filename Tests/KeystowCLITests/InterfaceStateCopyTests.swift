import KeystowCore
import Testing

@testable import KeystowCLI

/// `y` in the state, in the suite of `InterfaceStateTests.swift`, whose helpers it uses: what it asks of the loop, what
/// it says when it cannot, and the countdown of a copy that is held.
extension InterfaceStateTests {
  private static let refusal = KeystowError.refused(reason: "values are not revealed while KEYSTOW_NO_REVEAL is set")

  private func copied(_ name: ItemName, count: Int = 7, writtenAt: ContinuousClock.Instant) -> CopyOutcome {
    CopyOutcome(name: name, changeCount: count, writtenAt: writtenAt)
  }

  @Test func yCopiesTheSelectedItemAndWaitsForItsDialog() {
    var state = state()
    state.select(token)
    #expect(press(&state, [.character("y")]) == [.copy(token)])
    #expect(state.isCopying && state.message == nil)
  }

  @Test func yOnAFolderOrOnNothingSaysWhatToSelectAndAsksForNothing() {
    var state = state()
    #expect(press(&state, [.character("y")]).isEmpty)
    #expect(state.message == InterfaceMessage(text: "select an item to copy its value", isError: true))
    #expect(!state.isCopying)
    var empty = InterfaceState(snapshot: Fixtures.snapshot(items: []))
    #expect(press(&empty, [.character("y")]).isEmpty && !empty.isCopying)
    #expect(empty.message == InterfaceMessage(text: "select an item to copy its value", isError: true))
  }

  @Test func yOnAnItemThatThisVersionCannotReadSaysSoAndAsksForNothing() {
    let old = Fixtures.name("zz/OLD")
    var state = InterfaceState(
      snapshot: Fixtures.snapshot(items: Fixtures.items + [Fixtures.item("zz/OLD", isReadable: false)]))
    state.select(old)
    #expect(press(&state, [.character("y")]).isEmpty && !state.isCopying)
    #expect(state.message == InterfaceMessage(text: KeystowError.unreadable(old).message, isError: true))
  }

  @Test func yIsRefusedAtOnceWhereValuesAreNotRevealed() {
    var state = state()
    state.select(token)
    state.copyRefusal = Self.refusal
    #expect(press(&state, [.character("y")]).isEmpty && !state.isCopying)
    #expect(state.message == InterfaceMessage(text: Self.refusal.message, isError: true))
    // It is refused where nothing is selected as well, before anything else is looked at.
    var nothing = InterfaceState(snapshot: Fixtures.snapshot(items: []))
    nothing.copyRefusal = Self.refusal
    #expect(press(&nothing, [.character("y")]).isEmpty)
    #expect(nothing.message?.text == Self.refusal.message)
  }

  @Test func takesNoKeyButTheOnesThatLeaveOrStopWhileTheCopyWaits() {
    var state = state()
    state.select(token)
    press(&state, [.character("y")])
    let selected = state.selected
    #expect(press(&state, typing("jkqyc/o?rdnvem") + [.enter, .down, .tab, .escape, .paste(SecretBytes())]).isEmpty)
    #expect(state.selected == selected && state.isCopying && state.overlay == nil && state.form == nil)
    #expect(!state.isFiltering && state.removal == nil)
    #expect(press(&state, [.control("c"), .control("z")]) == [.quit, .suspend])
  }

  @Test func theCopyThatWaitedEndsHoldingTheValueForThirtySeconds() {
    var state = state()
    let start = ContinuousClock.now
    state.select(token)
    press(&state, [.character("y")])
    state.finishCopy(copied(token, writtenAt: start), at: start, lasting: Interface.clipboardLifetime)
    #expect(!state.isCopying && state.message == nil)
    #expect(state.held == HeldCopy(name: token, changeCount: 7, clearsAt: start + .seconds(30)))
    #expect(state.secondsToClear == 30)
    // Keys act again, and the held copy stays.
    #expect(press(&state, [.character("j")]).isEmpty && state.held != nil)
  }

  @Test func theSecondsCountDownAsTimePassesAndNeverBelowOne() {
    var state = state()
    let start = ContinuousClock.now
    state.finishCopy(copied(token, writtenAt: start), at: start, lasting: .seconds(30))
    for (passed, left) in [(0.5, 30), (1.0, 29), (1.2, 29), (28.9, 2), (29.0, 1), (29.99, 1)] {
      state.tick(at: start + .seconds(passed))
      #expect(state.secondsToClear == left, "after \(passed) seconds")
    }
    let held = state.held
    #expect(held?.isDue(at: start + .seconds(29.99)) == false && held?.isDue(at: start + .seconds(30)) == true)
    #expect(held?.secondsLeft(at: start + .seconds(31)) == 0)
  }

  @Test func theThirtySecondsStartAtTheWriteAndNotWhenTheLoopHearsOfIt() {
    var state = state()
    let start = ContinuousClock.now
    // The loop hears of the write 12 seconds after it, as when it was busy: the value has been there that long.
    state.finishCopy(copied(token, writtenAt: start), at: start + .seconds(12), lasting: .seconds(30))
    #expect(state.held?.clearsAt == start + .seconds(30))
    #expect(state.secondsToClear == 18)
  }

  @Test func aCopyWhoseTimeWasOverBeforeTheLoopHeardOfItIsDueAtOnce() {
    var state = state()
    let start = ContinuousClock.now
    state.finishCopy(copied(token, writtenAt: start), at: start + .seconds(31), lasting: .seconds(30))
    #expect(state.held?.isDue(at: start + .seconds(31)) == true)
    #expect(state.secondsToClear == 0 && state.held?.timeToNextSecond(at: start + .seconds(31)) == .zero)
  }

  @Test func theLoopWaitsForTheNextSecondAndNoLongerOnceTheTimeIsUp() {
    let start = ContinuousClock.now
    let held = HeldCopy(name: token, changeCount: 1, clearsAt: start + .seconds(30))
    #expect(held.timeToNextSecond(at: start) == .seconds(1))
    #expect(held.timeToNextSecond(at: start + .seconds(0.25)) == .seconds(0.75))
    #expect(held.timeToNextSecond(at: start + .seconds(29.5)) == .seconds(0.5))
    #expect(held.timeToNextSecond(at: start + .seconds(30)) == .zero)
    #expect(held.timeToNextSecond(at: start + .seconds(45)) == .zero)
  }

  @Test func aSecondCopyTakesTheFirstOnesPlaceAndStartsItsThirtySecondsAgain() {
    var state = state()
    let start = ContinuousClock.now
    state.finishCopy(copied(token, count: 3, writtenAt: start), at: start, lasting: .seconds(30))
    state.tick(at: start + .seconds(20))
    #expect(state.secondsToClear == 10)
    let second = start + .seconds(20)
    state.finishCopy(copied(signing, count: 4, writtenAt: second), at: second, lasting: .seconds(30))
    #expect(state.held == HeldCopy(name: signing, changeCount: 4, clearsAt: start + .seconds(50)))
    #expect(state.secondsToClear == 30)
  }

  @Test func aCopyThatFailsSaysWhyAndLeavesTheHeldCopyAlone() {
    var state = state()
    let start = ContinuousClock.now
    state.finishCopy(copied(token, writtenAt: start), at: start, lasting: .seconds(30))
    state.select(signing)
    press(&state, [.character("y")])
    state.failCopy(KeystowError.notApproved(.cancelled))
    #expect(!state.isCopying && state.held?.name == token)
    #expect(state.message == InterfaceMessage(text: KeystowError.notApproved(.cancelled).message, isError: true))
    state.failCopy(CopyPermit.Revoked())
    #expect(state.message == InterfaceMessage(text: "the value could not be copied", isError: true))
  }

  @Test func releasingTheHeldCopyGivesItOnceAndCanSayThatTheClipboardWasCleared() {
    var state = state()
    let start = ContinuousClock.now
    state.finishCopy(copied(token, writtenAt: start), at: start, lasting: .seconds(30))
    #expect(state.release()?.changeCount == 7)
    #expect(state.held == nil && state.secondsToClear == 0 && state.release() == nil)
    #expect(state.message == nil)
    state.announceCleared()
    #expect(state.message == InterfaceMessage(text: "the clipboard was cleared", isError: false))
    state.tick(at: start)
    #expect(state.secondsToClear == 0)
  }

  @Test func abandoningTheCopyThatWaitsTakesNoKeyAwayAndSaysNothing() {
    var state = state()
    state.select(token)
    press(&state, [.character("y")])
    state.abandonCopy()
    #expect(!state.isCopying && state.message == nil)
    #expect(press(&state, [.character("q")]) == [.quit])
  }
}
