import KeystowCore
import Testing

@testable import KeystowCLI

/// What the bottom line says of a copy, drawn from the state.
@Suite struct InterfaceCopyViewTests {
  typealias Fixtures = InterfaceFixtures

  private let size = TerminalSession.Size(columns: 100, lines: 16)
  private let token = Fixtures.name("acme/web/TOKEN")

  private func bottomLine(_ state: InterfaceState) -> String {
    InterfaceView.draw(state, size: size, home: nil).screen.text.components(separatedBy: "\n")[15]
  }

  private func holding(_ seconds: Double = 0) -> InterfaceState {
    var state = InterfaceState(snapshot: Fixtures.snapshot())
    let start = ContinuousClock.now
    state.finishCopy(CopyOutcome(name: token, changeCount: 1, writtenAt: start), at: start, lasting: .seconds(30))
    state.tick(at: start + .seconds(seconds))
    return state
  }

  @Test func theKeysLineOffersTheCopy() {
    #expect(bottomLine(InterfaceState(snapshot: Fixtures.snapshot())).contains("d remove  y copy  o open"))
  }

  @Test func saysThatItWaitsForTouchIDWhileTheCopyWaits() {
    var state = InterfaceState(snapshot: Fixtures.snapshot())
    state.select(token)
    _ = state.handle(.character("y"), layout: InterfaceLayout(size: size))
    #expect(bottomLine(state) == " waiting for Touch ID…")
    #expect(InterfaceView.draw(state, size: size, home: nil).screen.cell(x: 1, y: 15).style.dim)
  }

  @Test func countsTheSecondsOfTheHeldCopyDown() {
    #expect(bottomLine(holding()) == " copied acme/web/TOKEN · clears in 30 s")
    #expect(bottomLine(holding(1.5)) == " copied acme/web/TOKEN · clears in 29 s")
    #expect(bottomLine(holding(29.5)) == " copied acme/web/TOKEN · clears in 1 s")
  }

  @Test func aMessageAndTheFilterTakeTheLinePlaceOfTheCountdownAndItComesBack() {
    var state = holding()
    state.message = InterfaceMessage(text: "the clipboard was cleared", isError: false)
    #expect(bottomLine(state) == " the clipboard was cleared")
    state.message = nil
    _ = state.handle(.character("/"), layout: InterfaceLayout(size: size))
    #expect(bottomLine(state).hasPrefix(" filter: "))
    _ = state.handle(.escape, layout: InterfaceLayout(size: size))
    #expect(bottomLine(state) == " copied acme/web/TOKEN · clears in 30 s")
  }

  @Test func theListOfKeysSaysWhatYDoes() {
    let tall = TerminalSession.Size(columns: 100, lines: 40)
    var state = InterfaceState(snapshot: Fixtures.snapshot())
    _ = state.handle(.character("?"), layout: InterfaceLayout(size: tall))
    #expect(InterfaceView.draw(state, size: tall, home: nil).screen.text.contains("copies the item's value"))
  }
}
