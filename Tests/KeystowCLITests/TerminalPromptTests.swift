import Darwin
import Dispatch
import Foundation
import KeystowCore
import Synchronization
import Testing

@testable import KeystowCLI

/// Each test opens a pseudo-terminal: it types on the primary side, and the prompt reads the secondary side. The
/// prompt changes process-wide signal handlers while it reads, so these tests run one at a time, as `SignalSuites` asks.
extension SignalSuites {
  @Suite struct TerminalPromptTests {
    @Test func readsOneLineWithEchoOffAndPutsTheTerminalBack() throws {
      let result = try prompt(typing: [Array("not-a-real-token\n".utf8)])
      #expect(result.answer == .line(Array("not-a-real-token".utf8)))
      #expect(result.shown.contains("Value: "))
      #expect(!result.shown.contains("not-a-real-token"))
      #expect(result.echoesAfterwards)
    }

    @Test func refusesASecondLineEvenWithoutItsEnd() throws {
      let result = try prompt(typing: [Array("first\nsecond-not-a-real".utf8)])
      #expect(result.answer == .severalLines)
      #expect(!result.shown.contains("second-not-a-real"))
      #expect(result.leftover == 0)
    }

    @Test func discardsAPasteLargerThanTheTerminalBuffer() throws {
      let paste = Array((0..<128).map { "line \($0) of not-a-real key material, 0123456789\n" }.joined().utf8)
      let chunks = stride(from: 0, to: paste.count, by: 512).map { Array(paste[$0..<min($0 + 512, paste.count)]) }
      let result = try prompt(typing: chunks)
      #expect(result.answer == .severalLines)
      #expect(!result.shown.contains("not-a-real"))
      #expect(result.leftover == 0)
      #expect(result.echoesAfterwards)
    }

    @Test func cancelsWhenControlDComesFirst() throws {
      #expect(try prompt(typing: [[0x04]]).answer == .cancelled)
    }

    /// The sequences that take a terminal to its alternate screen and back, as the prompt writes them.
    static let toTheAlternateScreen = "\u{1B}[?1049h\u{1B}[2J\u{1B}[H"
    static let backToTheMainScreen = "\u{1B}[2J\u{1B}[?1049l"

    @Test func showsATextOnTheAlternateScreenAndTakesTheScreenAway() throws {
      let result = try prompt(typing: [Array("\n".utf8)], showing: "not-a-real-key, shown once\n")
      #expect(result.answer == .line([]))
      let enters = try #require(result.shown.range(of: Self.toTheAlternateScreen))
      let text = try #require(result.shown.range(of: "not-a-real-key, shown once"))
      let prompt = try #require(result.shown.range(of: "Value: "))
      let leaves = try #require(result.shown.range(of: Self.backToTheMainScreen))
      // The text and the prompt lie between the two, and nothing follows the screen's end.
      #expect(enters.upperBound <= text.lowerBound && text.upperBound <= prompt.lowerBound)
      #expect(prompt.upperBound <= leaves.lowerBound)
      #expect(result.shown.hasSuffix(Self.backToTheMainScreen))
      #expect(result.echoesAfterwards)
    }

    @Test func takesTheAlternateScreenAwayWhenThePromptIsCancelled() throws {
      let result = try prompt(typing: [[0x04]], showing: "not-a-real-key\n")
      #expect(result.answer == .cancelled)
      #expect(result.shown.hasSuffix(Self.backToTheMainScreen))
      #expect(result.echoesAfterwards)
    }

    @Test func leavesTheMainScreenAloneWithNoTextToShow() throws {
      let result = try prompt(typing: [Array("not-a-real-token\n".utf8)])
      #expect(!result.shown.contains("\u{1B}"))
    }

    @Test func showsNoTextWhereItWouldWriteToWhatIsNoTerminal() throws {
      try withPseudoTerminal { _, secondary in
        var ends: [Int32] = [-1, -1]
        #expect(pipe(&ends) == 0)
        defer { for descriptor in ends { close(descriptor) } }
        // The terminal is there to read, and what the prompt would write to is a pipe, as standard error may be.
        #expect(throws: KeystowError.self) {
          try TerminalPrompt.ask(
            "Value: ", showing: "not-a-real-key\n", reading: secondary, writing: ends[1], stoppingWith: {})
        }
        var waiting = pollfd(fd: ends[0], events: Int16(POLLIN), revents: 0)
        #expect(poll(&waiting, 1, 0) == 0)
        #expect(settings(secondary).c_lflag & tcflag_t(ECHO) != 0)
      }
    }

    @Test(arguments: [5_000, 200_000])
    func takesALineOfAnyLengthWhole(_ length: Int) throws {
      let line: [UInt8] = (0..<length).map { (offset: Int) -> UInt8 in UInt8(ascii: "a") + UInt8(offset % 26) }
      var typed: [UInt8] = line
      typed.append(UInt8(ascii: "\n"))
      let result = try prompt(typing: chunks(of: typed))
      // Compared apart from the expectation, which would print every byte of both.
      let isWhole = result.answer == .line(line)
      #expect(isWhole)
      #expect(result.leftover == 0)
    }

    @Test(
      arguments: [
        ("abc\u{7F}\n", "ab"),
        ("a\u{E9}\u{7F}\n", "a"),
        ("a\u{20AC}\u{7F}b\n", "ab"),
        ("\u{1F511}\u{7F}a\n", "a"),
        ("\u{7F}a\u{7F}\u{7F}b\n", "b"),
        ("not-this\u{15}good\n", "good"),
        ("one two \t\u{17}three\n", "one three"),
        ("one two\u{17}\u{17}\u{17}x\n", "x"),
        ("a\tb\n", "a\tb"),
        ("abc\u{04}", "abc"),
      ] as [(String, String)])
    func editsTheLineWithItsKeys(_ typed: String, _ line: String) throws {
      #expect(try prompt(typing: [Array(typed.utf8)]).answer == .line(Array(line.utf8)))
    }

    @Test(arguments: ["ab\u{7F}\u{7F}\u{04}", "ab\u{15}\u{04}", "one two\u{17}\u{17}\u{04}"])
    func cancelsWhenControlDComesAfterTheTextWasErased(_ typed: String) throws {
      #expect(try prompt(typing: [Array(typed.utf8)]).answer == .cancelled)
    }

    @Test func editsWithTheKeysThatTheTerminalNames() throws {
      let renamed: (inout termios) -> Void = { settings in
        setCharacter(VERASE, UInt8(ascii: "#"), in: &settings)
        setCharacter(VKILL, UInt8(ascii: "@"), in: &settings)
      }
      let edited = try prompt(typing: [Array("junk@ab#c\n".utf8)], setting: renamed)
      #expect(edited.answer == .line(Array("ac".utf8)))
      #expect(try prompt(typing: [Array("a\u{7F}b\n".utf8)], setting: renamed).answer == .controlCharacter)
    }

    @Test(
      arguments: [
        (VERASE, "a\u{7F}\n"), (VKILL, "a\u{15}\n"), (VWERASE, "a\u{17}\n"), (VEOF, "a\u{04}\n"),
      ] as [(Int32, String)])
    func editsNothingWithAKeyThatIsTurnedOff(_ key: Int32, _ typed: String) throws {
      let turnedOff: (inout termios) -> Void = { setCharacter(key, 0xFF, in: &$0) }
      #expect(try prompt(typing: [Array(typed.utf8)], setting: turnedOff).answer == .controlCharacter)
      // The byte that stands for no key is not one that is typed.
      let line: [UInt8] = [UInt8(ascii: "a"), 0xFF]
      let ended: [UInt8] = [UInt8(ascii: "a"), 0xFF, UInt8(ascii: "\n")]
      let result = try prompt(typing: [ended], setting: turnedOff)
      #expect(result.answer == .line(line))
    }

    @Test func erasesNoWordWhereTheTerminalHasNoExtendedKeys() throws {
      let result = try prompt(typing: [Array("one two\u{17}\n".utf8)]) { $0.c_lflag &= ~tcflag_t(IEXTEN) }
      #expect(result.answer == .controlCharacter)
    }

    /// An arrow key, and the characters that the terminal would act on itself with its extended keys on: Control-V,
    /// Control-O and Control-Y.
    @Test(arguments: ["a\u{1B}[D\n", "a\u{16}\n", "a\u{0F}\n", "a\u{19}\n", "\u{1B}\n", "a\u{0}\n"])
    func refusesALineThatHoldsAControlCharacter(_ typed: String) throws {
      let result = try prompt(typing: [Array(typed.utf8)])
      #expect(result.answer == .controlCharacter)
      #expect(result.leftover == 0)
      #expect(result.echoesAfterwards)
    }

    @Test(arguments: ["a\u{1B}[D\u{15}good\n", "go\u{1B}[D\u{7F}\u{7F}\u{7F}od\n"])
    func takesALineWhoseControlCharacterWasTakenBack(_ typed: String) throws {
      #expect(try prompt(typing: [Array(typed.utf8)]).answer == .line(Array("good".utf8)))
    }

    @Test func tellsOfSeveralLinesWhateverTheFirstOneHolds() throws {
      let result = try prompt(typing: [Array("a\u{1B}[D\nsecond\n".utf8)])
      #expect(result.answer == .severalLines)
      #expect(result.leftover == 0)
    }

    @Test func cancelsWhenTheTerminalGoesAwayInTheMiddleOfALine() throws {
      let result = try prompt(typing: [Array("not-a-real-".utf8)], thenGoingAway: true)
      #expect(result.answer == .cancelled)
    }

    /// Each Control-Z is typed apart, as a person types it, so that the prompt has read what comes before it.
    @Test func takesBackWhatWasTypedBeforeControlZ() throws {
      let once = try prompt(typing: typedApart(["abc", "\u{1A}", "def\n"]))
      #expect(once.answer == .line(Array("def".utf8)))
      #expect(once.stops == 1)
      let twice = try prompt(typing: typedApart(["a", "\u{1A}", "b", "\u{1A}", "c\n"]))
      #expect(twice.answer == .line(Array("c".utf8)))
      #expect(twice.stops == 2)
      let nothingAfter = try prompt(typing: typedApart(["abc", "\u{1A}", "\n"]))
      #expect(nothingAfter.answer == .line([]))
      #expect(nothingAfter.stops == 1)
    }

    @Test func cancelsWhenControlDComesAfterControlZ() throws {
      let result = try prompt(typing: [Array("abc\u{1A}\u{04}".utf8)])
      #expect(result.answer == .cancelled)
      #expect(result.stops == 1)
    }

    @Test func stopsWithTheKeyThatTheTerminalNames() throws {
      let renamed: (inout termios) -> Void = { setCharacter(VSUSP, UInt8(ascii: "#"), in: &$0) }
      let stopped = try prompt(typing: [Array("abc#def\n".utf8)], setting: renamed)
      #expect(stopped.answer == .line(Array("def".utf8)))
      #expect(stopped.stops == 1)
      let other = try prompt(typing: [Array("a\u{1A}b\n".utf8)], setting: renamed)
      #expect(other.answer == .controlCharacter)
      #expect(other.stops == 0)
    }

    @Test func stopsNothingWhereTheKeyOrTheSignalsAreOff() throws {
      let keyOff = try prompt(typing: [Array("a\u{1A}b\n".utf8)]) { setCharacter(VSUSP, 0xFF, in: &$0) }
      #expect(keyOff.answer == .controlCharacter)
      #expect(keyOff.stops == 0)
      let signalsOff = try prompt(typing: [Array("a\u{1A}b\n".utf8)]) { $0.c_lflag &= ~tcflag_t(ISIG) }
      #expect(signalsOff.answer == .controlCharacter)
      #expect(signalsOff.stops == 0)
    }

    @Test func takesNoControlZRightAfterReturnForAFurtherLine() throws {
      let result = try prompt(typing: [Array("abc\n".utf8)], afterReturn: [0x1A])
      #expect(result.answer == .line(Array("abc".utf8)))
      #expect(result.stops == 0)
      #expect(result.leftover == 0)
    }

    @Test(arguments: ["not-a-real-token\n", "first\nsecond", "\u{04}"])
    func putsTheTerminalsSettingsBackAsTheyWere(_ typed: String) throws {
      // A wait for bytes that no terminal starts with, so that one which is not put back shows.
      let result = try prompt(typing: [Array(typed.utf8)]) { settings in
        setCharacter(VMIN, 4, in: &settings)
        setCharacter(VTIME, 7, in: &settings)
      }
      // The terminal marks input to be read again when it goes back to editing lines, which is no setting.
      let settingFlags = ~tcflag_t(PENDIN)
      #expect(result.settingsAfterwards.c_lflag & settingFlags == result.settingsBefore.c_lflag & settingFlags)
      #expect(result.settingsAfterwards.c_iflag == result.settingsBefore.c_iflag)
      #expect(characters(of: result.settingsAfterwards) == characters(of: result.settingsBefore))
    }
  }
}

/// What a prompt on a pseudo-terminal answered, how often it asked to stop, what the terminal showed, how many bytes
/// were left unread, and the terminal's settings before the prompt and after it.
private struct Prompted {
  let answer: PromptAnswer
  let stops: Int
  let shown: String
  let leftover: Int
  let settingsBefore: termios
  let settingsAfterwards: termios

  var echoesAfterwards: Bool { settingsAfterwards.c_lflag & tcflag_t(ECHO) != 0 }
}

/// Sets the special character at `index` of the terminal's settings, as `VERASE` or `VMIN` names it.
private func setCharacter(_ index: Int32, _ value: cc_t, in settings: inout termios) {
  withUnsafeMutableBytes(of: &settings.c_cc) { $0[Int(index)] = value }
}

/// Every special character of the terminal's settings.
private func characters(of settings: termios) -> [cc_t] {
  withUnsafeBytes(of: settings.c_cc) { Array($0) }
}

/// `bytes` in the pieces that a long line is typed in.
private func chunks(of bytes: [UInt8]) -> [[UInt8]] {
  let size = 1024
  return stride(from: 0, to: bytes.count, by: size).map { Array(bytes[$0..<min($0 + size, bytes.count)]) }
}

/// `pieces`, each to be typed on its own.
private func typedApart(_ pieces: [String]) -> [[UInt8]] {
  pieces.map { (piece: String) -> [UInt8] in Array(piece.utf8) }
}

/// Waits, for a bounded time, until the prompt has read everything that was typed.
private func waitUntilRead(_ secondary: Int32) {
  var waiting = pollfd(fd: secondary, events: Int16(POLLIN), revents: 0)
  let deadline = ContinuousClock.now + .seconds(5)
  while poll(&waiting, 1, 0) > 0, ContinuousClock.now < deadline { usleep(1_000) }
}

/// Waits, for a bounded time, until the prompt has its line and discards what follows: its reads then wait for no
/// byte.
private func waitUntilDiscarding(_ secondary: Int32) {
  let deadline = ContinuousClock.now + .seconds(5)
  while characters(of: settings(secondary))[Int(VMIN)] != 0, ContinuousClock.now < deadline { usleep(1_000) }
}

/// The prompt gave no answer in the time that a test waits for one.
private struct NoAnswer: Error {}

/// The answer of a prompt that runs on another thread, for the test to wait for, and how often it asked to stop.
private final class AnswerBox: Sendable {
  let answer = Mutex<Result<PromptAnswer, any Error>?>(nil)
  let stops = Mutex(0)
  let done = DispatchSemaphore(value: 0)
}

/// Shows a prompt on a new pseudo-terminal, with `text` on the alternate screen when there is one, types `chunks`
/// once the prompt is up, and waits for its answer. `change` sets the terminal up before the prompt, `late` is typed
/// once the prompt has its line, and with `goesAway` the primary side closes once the prompt has read what was typed.
/// The prompt only counts the times that it would stop: the signal that it sends otherwise stops the tests, and what
/// runs them.
private func prompt(
  typing chunks: [[UInt8]], showing text: String? = nil, afterReturn late: [UInt8]? = nil,
  thenGoingAway goesAway: Bool = false, setting change: (inout termios) -> Void = { _ in }
) throws -> Prompted {
  var primary: Int32 = -1
  var secondary: Int32 = -1
  guard openpty(&primary, &secondary, nil, nil, nil) == 0 else { throw NoPseudoTerminal() }
  defer {
    close(primary)
    close(secondary)
  }
  var before = settings(secondary)
  change(&before)
  tcsetattr(secondary, TCSANOW, &before)
  before = settings(secondary)
  let box = AnswerBox()
  let terminal = secondary
  // On a thread of its own, which starts at once: a block on a global dispatch queue is given no thread while the
  // other tests keep every core busy, and the prompt would show only once they are done.
  Thread.detachNewThread {
    let answer = Result {
      try TerminalPrompt.ask(
        "Value: ", showing: text, reading: terminal, writing: terminal,
        stoppingWith: { box.stops.withLock { $0 += 1 } })
    }
    box.answer.withLock { $0 = answer }
    box.done.signal()
  }
  // The prompt writes its message only once echo is off, so typing starts after it shows.
  var shown = shownText(primary, until: "Value: ")
  for chunk in chunks { type(chunk, to: primary) }
  if let late {
    waitUntilDiscarding(secondary)
    // With no process group in the foreground, the terminal's signal for Control-Z goes to nobody.
    try #require(tcgetpgrp(primary) == 0)
    type(late, to: primary)
  }
  if goesAway {
    waitUntilRead(secondary)
    close(primary)
    primary = -1
  }
  guard box.done.wait(timeout: .now() + 10) == .success, let answer = box.answer.withLock({ $0 }) else {
    throw NoAnswer()
  }
  if !goesAway { shown += shownText(primary, until: nil) }
  let afterwards = settings(secondary)
  return Prompted(
    answer: try answer.get(), stops: box.stops.withLock { $0 }, shown: shown, leftover: unreadBytes(secondary),
    settingsBefore: before, settingsAfterwards: afterwards)
}

/// Types `bytes` on the primary side.
private func type(_ bytes: [UInt8], to primary: Int32) {
  var written = 0
  while written < bytes.count {
    let count = bytes[written...].withUnsafeBytes { write(primary, $0.baseAddress, $0.count) }
    guard count > 0 else { break }
    written += count
  }
  usleep(5_000)
}
