import Foundation
import KeystowCore
import Testing

@testable import KeystowLaunch

/// The parts of replacing the process that need no process to be replaced. Every name and value here is made up.
@Suite struct LaunchProcessTests {
  private func entry(_ text: String) -> [UInt8] { Array(text.utf8) }

  @Test func readsTheEnvironmentAsGetenvDoes() {
    let environment = Launch.environment(
      fromEntries: ["A=1", "NOEQUALS", "C=x=y", "A=2", "D=", "=odd"].map(entry))
    #expect(environment == ["A": "1", "C": "x=y", "D": "", "": "odd"])
  }

  @Test func countsAVariableWhoseValueIsNotUTF8AsSet() {
    let environment = Launch.environment(fromEntries: [entry("E=") + [0xFF, 0xFE], entry("F=ok")])
    #expect(Set(environment.keys) == ["E", "F"])
    #expect(environment["F"] == "ok")
  }

  @Test func readsNothingFromNoEntries() {
    #expect(Launch.environment(fromEntries: []).isEmpty)
  }

  @Test func countsAnEntryWithAnEqualsSignAndTheNameBeforeItAsTheEntryOfThatName() {
    let names: Set<[UInt8]> = [entry("A"), entry("C")]
    #expect(Launch.isEntry(entry("A=1"), ofOneOf: names))
    #expect(Launch.isEntry(entry("A="), ofOneOf: names))
    #expect(Launch.isEntry(entry("C=x=y"), ofOneOf: names))
  }

  @Test func countsAnEntryWithNoEqualsSignAsNoVariablesEntry() {
    #expect(!Launch.isEntry(entry("A"), ofOneOf: [entry("A")]))
  }

  @Test func countsAnEntryOfAnotherNameAsNotTheEntryOfTheName() {
    let names: Set<[UInt8]> = [entry("A")]
    #expect(!Launch.isEntry(entry("AB=1"), ofOneOf: names))
    #expect(!Launch.isEntry(entry("=odd"), ofOneOf: names))
    #expect(!Launch.isEntry(entry("B=A"), ofOneOf: names))
  }

  @Test func countsAnEntryWhoseNameIsNotUTF8AsTheEntryOfNoAsciiName() {
    #expect(!Launch.isEntry(entry("A") + [0xFF] + entry("=1"), ofOneOf: [entry("A")]))
    #expect(!Launch.isEntry([0xFF, UInt8(ascii: "=")] + entry("1"), ofOneOf: [entry("A")]))
  }

  @Test func countsNoEntryAsTheEntryOfNoNames() {
    #expect(!Launch.isEntry(entry("A=1"), ofOneOf: []))
  }

  @Test func writesAnAdditionAsNameEqualsValueAndANul() {
    let variable = Injection.Variable(name: "A_B", value: [0x62, 0xFF, 0x20])
    #expect(Launch.entry(of: variable) == entry("A_B=") + [0x62, 0xFF, 0x20, 0])
    #expect(Launch.entry(of: Injection.Variable(name: "EMPTY", value: [])) == entry("EMPTY=") + [0])
  }
}
