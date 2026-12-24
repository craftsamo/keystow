import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowCLI

/// A recovery key at a terminal that a test stands for (decision 0006). Each key is made for the test and guards
/// nothing.
@Suite struct RecoveryKeyEntryTests {
  /// An environment whose terminal has an alternate screen.
  private let terminal = ["TERM": "xterm-256color"]

  private func line(_ text: String) -> FakeInput.Answer { .answer(.line(Array(text.utf8))) }

  /// `key` with one character wrong, which its checksum finds.
  private func mistyped(_ key: RecoveryKey) -> String {
    var text = Array(key.text)
    text[40] = text[40] == "Q" ? "P" : "Q"
    return String(text)
  }

  @Test func showsANewKeyOnOneScreenAndTakesItTypedBack() throws {
    let input = FakeInput(terminal: [.keyShown])
    let streams = CapturedStreams()
    let key = try RecoveryKeyEntry.made(testContext(streams: streams, input: input, environment: terminal))
    #expect(input.shown.count == 1 && input.prompts == 1)
    #expect(input.keyShown == key.text)
    // The key goes to the screen, and to nothing that a command writes.
    #expect(streams.output.isEmpty && streams.error.isEmpty)
  }

  @Test func showsTheKeyAgainAfterATryThatFails() throws {
    let other = try RecoveryKey()
    let input = FakeInput(terminal: [.keyShownMistyped, .answer(.severalLines), line(other.text), .keyShown])
    #expect(throws: KeystowError.self) { try RecoveryKeyEntry.made(testContext(input: input)) }
    // Each screen holds the same key, and the later ones say that what was typed is not it.
    let key = try #require(input.keyShown)
    #expect(input.shown.count == 3 && input.shown.allSatisfy { $0.contains(key) })
    #expect(!input.shown[0].contains("not this key"))
    #expect(input.shown[1].hasPrefix("What was typed is not this key.") && input.shown[2] == input.shown[1])
  }

  @Test func takesTheKeyOnASecondTry() throws {
    let input = FakeInput(terminal: [.keyShownMistyped, .keyShown])
    let key = try RecoveryKeyEntry.made(testContext(input: input))
    #expect(input.shown.count == 2 && input.keyShown == key.text)
  }

  @Test func givesUpOnANewKeyAfterThreeTries() throws {
    let input = FakeInput(terminal: [.keyShownMistyped, line("nonsense"), .keyShownMistyped, .keyShown])
    let refusal = KeystowError.recoveryKeyRefused(reason: "was not typed back as it was shown, so nothing is changed")
    #expect(throws: refusal) { try RecoveryKeyEntry.made(testContext(input: input)) }
    #expect(input.shown.count == 3 && refusal.exitCode == 6)
  }

  @Test func stopsWhenAPromptIsClosed() {
    #expect(throws: KeystowError.cancelled) { try RecoveryKeyEntry.made(testContext(input: FakeInput(terminal: []))) }
    #expect(throws: KeystowError.cancelled) {
      try RecoveryKeyEntry.typedIn(testContext(input: FakeInput(terminal: [])))
    }
  }

  @Test func takesAKeyThatIsTypedInAndShowsNothing() throws {
    let key = try RecoveryKey()
    for typed in [key.text, key.text.lowercased(), "  \(key.text)\t"] {
      let input = FakeInput(terminal: [line(typed)])
      #expect(try RecoveryKeyEntry.typedIn(testContext(input: input)).text == key.text)
      #expect(input.shown.isEmpty && input.messages == ["Recovery key: "])
    }
  }

  @Test func saysWhyWhatWasTypedIsNoKeyAndAsksAgain() throws {
    let key = try RecoveryKey()
    let input = FakeInput(terminal: [line("nonsense"), line(mistyped(key)), .answer(.severalLines), line(key.text)])
    #expect(throws: KeystowError.self) { try RecoveryKeyEntry.typedIn(testContext(input: input)) }
    #expect(
      input.messages == [
        "Recovery key: ", "That is not written as a recovery key is. Recovery key: ",
        "A character of that key is wrong, missing or added. Recovery key: ",
      ])
    let second = FakeInput(terminal: [line(mistyped(key)), line(key.text)])
    #expect(try RecoveryKeyEntry.typedIn(testContext(input: second)).text == key.text)
  }

  @Test func givesUpOnAKeyThatIsTypedInAfterThreeTries() throws {
    // A key of age's other kind is none of this one.
    let wrong = line("AGE-SECRET-KEY-1NOTOFTHISKIND")
    let input = FakeInput(terminal: [wrong, wrong, wrong, line(try RecoveryKey().text)])
    let refusal = KeystowError.recoveryKeyRefused(reason: "was not typed in as one is written, so nothing is changed")
    #expect(throws: refusal) { try RecoveryKeyEntry.typedIn(testContext(input: input)) }
    #expect(input.prompts == 3)
  }

  @Test func countsALineThatHoldsAControlCharacterAsATryThatFails() throws {
    let shown = FakeInput(terminal: [.answer(.controlCharacter), .keyShown])
    let made = try RecoveryKeyEntry.made(testContext(input: shown))
    #expect(shown.shown.count == 2 && shown.keyShown == made.text)
    #expect(shown.shown[1].hasPrefix("What was typed is not this key."))

    let key = try RecoveryKey()
    let typed = FakeInput(terminal: [.answer(.controlCharacter), line(key.text)])
    #expect(try RecoveryKeyEntry.typedIn(testContext(input: typed)).text == key.text)
    #expect(typed.messages == ["Recovery key: ", "That is not written as a recovery key is. Recovery key: "])

    let wrong = FakeInput.Answer.answer(.controlCharacter)
    let neverTypedBack = FakeInput(terminal: [wrong, wrong, wrong, .keyShown])
    #expect(throws: KeystowError.self) { try RecoveryKeyEntry.made(testContext(input: neverTypedBack)) }
    let neverTypedIn = FakeInput(terminal: [wrong, wrong, wrong, line(key.text)])
    #expect(throws: KeystowError.self) { try RecoveryKeyEntry.typedIn(testContext(input: neverTypedIn)) }
    #expect(neverTypedBack.prompts == 3 && neverTypedIn.prompts == 3)
  }

  @Test func needsATerminalToTypeAKeyAt() throws {
    let piped = FakeInput(standardInput: Array("AGE-SECRET-KEY-PQ-1NOTAREALKEY\n".utf8))
    for showing in [true, false] {
      #expect(throws: KeystowError.self) {
        try RecoveryKeyEntry.requireTerminal(showing: showing, testContext(input: piped, environment: terminal))
      }
    }
    #expect(piped.reads == 0 && piped.prompts == 0)
    try RecoveryKeyEntry.requireTerminal(
      showing: true, testContext(input: FakeInput(terminal: []), environment: terminal))
  }

  @Test(arguments: [[:], ["TERM": ""], ["TERM": "dumb"]])
  func showsNoKeyOnATerminalWithNoAlternateScreen(environment: [String: String]) throws {
    let context = testContext(input: FakeInput(terminal: []), environment: environment)
    let refusal = #expect(throws: KeystowError.self) { try RecoveryKeyEntry.requireTerminal(showing: true, context) }
    #expect(refusal?.exitCode == 1 && refusal?.message.contains("alternate screen") == true)
    // A key that is typed in is shown nowhere, so such a terminal takes one.
    try RecoveryKeyEntry.requireTerminal(showing: false, context)
  }
}
