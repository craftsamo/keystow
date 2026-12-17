import Darwin
import Testing

@testable import KeystowCLI

/// How a form ends with the interface, on a pseudo-terminal: what is typed for a value is wiped before the process ends.
extension SignalSuites.InterfaceTests {
  @Test(arguments: [SIGTERM, SIGHUP])
  func anEndingSignalClosesAndWipesTheFormBeforeItEnds(_ signal: Int32) throws {
    // For each call of `end`: 1 when the state that `ending` was given holds no form.
    let formGone = Calls()
    let looking: @Sendable (InterfaceState) -> Void = { formGone.record($0.form == nil ? 1 : 0) }
    try withSeededInterface(ending: looking) { driver, _, _ in
      driver.type("nNEW" + String(repeating: "\t", count: 8) + pasted(Self.madeUpValue))
      #expect(driver.redrawn(until: "typed").contains("typed"))
      TerminalEvents.deliver(signal)
      driver.expectLeft(by: [signal])
      #expect(formGone.value == [1])
      #expect(!wroteAny(of: [Self.madeUpValue], to: driver), "the interface wrote a piece of the value")
    }
  }
}
