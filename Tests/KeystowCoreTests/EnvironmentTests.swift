import KeystowTestSupport
import Testing

@testable import KeystowCore

/// How an environment is read from the entries of a process, and that a name is found by its bytes. Every name and
/// value here is made up.
@Suite struct EnvironmentTests {
  private func entry(_ text: String) -> [UInt8] { Array(text.utf8) }

  @Test func readsEntriesAsGetenvDoes() {
    let environment = Environment(entries: ["A=1", "NOEQUALS", "C=x=y", "A=2", "D=", "=odd"].map(entry))
    #expect(environment == Environment(["A": "1", "C": "x=y", "D": "", "": "odd"]))
    #expect(environment["A"] == "1")
    #expect(environment["NOEQUALS"] == nil)
  }

  @Test func countsAVariableWhoseValueIsNotUTF8AsSet() {
    let environment = Environment(entries: [entry("E=") + [0xFF, 0xFE], entry("F=ok")])
    #expect(environment["E"] != nil)
    #expect(environment["F"] == "ok")
  }

  @Test func readsNothingFromNoEntries() {
    let environment = Environment(entries: [])
    #expect(environment == Environment([:]))
    #expect(environment["A"] == nil)
  }

  @Test func endsANameAtTheFirstEqualsSignThoughACombiningMarkFollowsIt() {
    let environment = Environment(entries: [entry("A=\u{301}x"), entry("B=\u{301}=y")])
    #expect(environment["A"] == "\u{301}x")
    #expect(environment["B"] == "\u{301}=y")
  }

  @Test func readsANameWithAKelvinSignAsAnotherVariable() {
    let name = KeystowVariable.variant
    let environment = Environment(entries: [entry("\(lookalike(of: name))=production")])
    #expect(environment[name] == nil)
    #expect(environment[lookalike(of: name)] == "production")
  }

  @Test func keepsTwoNamesThatAreTheSameTextApart() {
    let kelvin = entry("\(lookalike(of: "KEY"))=kelvin")
    let letter = entry("KEY=letter")
    for entries in [[kelvin, letter], [letter, kelvin]] {
      let environment = Environment(entries: entries)
      #expect(environment["KEY"] == "letter")
      #expect(environment[lookalike(of: "KEY")] == "kelvin")
    }
  }

  @Test func tellsAComposedLetterFromTheSameLetterDecomposed() {
    let environment = Environment(entries: [entry("\u{E9}=composed"), entry("e\u{301}=decomposed")])
    #expect(environment["\u{E9}"] == "composed")
    #expect(environment["e\u{301}"] == "decomposed")
  }

  @Test func tellsNamesThatAreNotUTF8Apart() {
    let first = [0x41, 0xFF] + entry("=x")
    let second = [0x41, 0xFE] + entry("=x")
    let both = Environment(entries: [first, second])
    #expect(both["A\u{FFFD}"] == nil)
    #expect(both != Environment(entries: [first]))
    #expect(both != Environment(entries: [second]))
    #expect(Environment(entries: [first]) != Environment(entries: [second]))
  }
}
