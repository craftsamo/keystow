import Testing

@testable import KeystowCLI

/// The box of a message of several lines, in the suite of `InterfaceStateTests.swift`, whose helpers they use.
extension InterfaceStateTests {
  /// A state that reports `count` lines of error, one numbered after the other.
  func reporting(_ count: Int) -> InterfaceState {
    var state = state()
    state.message = InterfaceMessage(lines: (1...count).map { "line \($0)" }, isError: true)
    return state
  }

  @Test func theKeysThatScrollMoveTheBoxAndLeaveTheMessageAndAnyOtherKeyClearsIt() {
    var state = reporting(30)
    #expect(press(&state, [.down, .down, .down]).isEmpty && state.messageScroll == 3 && state.message != nil)
    #expect(press(&state, [.up]).isEmpty && state.messageScroll == 2)
    #expect(press(&state, [.pageDown]).isEmpty && state.messageScroll == 2 + 35)
    #expect(press(&state, [.pageUp, .pageUp, .pageUp]).isEmpty && state.messageScroll == 0)
    #expect(press(&state, [.end]).isEmpty && state.messageScroll > 1_000)
    state.limitMessageScroll(to: 19)
    #expect(state.messageScroll == 19 && press(&state, [.home]).isEmpty && state.messageScroll == 0)
    // No scroll key moved the selection, and a key that is none clears the message and does what it does.
    #expect(state.selected == folderID("acme/") && state.message != nil)
    #expect(press(&state, [.character("j")]).isEmpty)
    #expect(state.message == nil && state.messageScroll == 0 && state.selected == folderID("aws/"))
  }

  @Test func theKeysThatLeaveAndStopStillActAndANewMessageStartsAtTheTop() {
    var state = reporting(30)
    _ = press(&state, [.down, .down])
    #expect(press(&state, [.control("z")]) == [.suspend] && state.message == nil)
    state = reporting(30)
    #expect(press(&state, [.control("c")]) == [.quit])
    state = reporting(30)
    _ = press(&state, [.down])
    state.message = InterfaceMessage(lines: ["a", "b"], isError: false)
    #expect(state.messageScroll == 0)
  }

  @Test func aMessageOfOneLineHasNoBoxToScroll() {
    var state = state()
    state.message = InterfaceMessage(text: "one line", isError: false)
    #expect(press(&state, [.down]).isEmpty && state.messageScroll == 0 && state.selected == folderID("aws/"))
    #expect(state.message == nil)
  }
}
