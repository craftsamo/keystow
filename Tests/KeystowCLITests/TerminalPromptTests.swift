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
      var primary: Int32 = -1
      var secondary: Int32 = -1
      guard openpty(&primary, &secondary, nil, nil, nil) == 0 else { throw NoPseudoTerminal() }
      var ends: [Int32] = [-1, -1]
      #expect(pipe(&ends) == 0)
      defer { for descriptor in [primary, secondary, ends[0], ends[1]] { close(descriptor) } }
      // The terminal is there to read, and what the prompt would write to is a pipe, as standard error may be.
      #expect(throws: KeystowError.self) {
        try TerminalPrompt.ask("Value: ", showing: "not-a-real-key\n", reading: secondary, writing: ends[1])
      }
      var waiting = pollfd(fd: ends[0], events: Int16(POLLIN), revents: 0)
      #expect(poll(&waiting, 1, 0) == 0)
      var settings = termios()
      tcgetattr(secondary, &settings)
      #expect(settings.c_lflag & tcflag_t(ECHO) != 0)
    }
  }
}

/// What a prompt on a pseudo-terminal answered, what the terminal showed, how many bytes were left unread, and whether
/// the terminal echoes again afterwards.
private struct Prompted {
  let answer: PromptAnswer
  let shown: String
  let leftover: Int
  let echoesAfterwards: Bool
}

struct NoPseudoTerminal: Error {}

/// The prompt gave no answer in the time that a test waits for one.
private struct NoAnswer: Error {}

/// The answer of a prompt that runs on another thread, for the test to wait for.
private final class AnswerBox: Sendable {
  let answer = Mutex<Result<PromptAnswer, any Error>?>(nil)
  let done = DispatchSemaphore(value: 0)
}

/// Shows a prompt on a new pseudo-terminal, with `text` on the alternate screen when there is one, types `chunks`
/// once the prompt is up, and waits for its answer.
private func prompt(typing chunks: [[UInt8]], showing text: String? = nil) throws -> Prompted {
  var primary: Int32 = -1
  var secondary: Int32 = -1
  guard openpty(&primary, &secondary, nil, nil, nil) == 0 else { throw NoPseudoTerminal() }
  defer {
    close(primary)
    close(secondary)
  }
  let box = AnswerBox()
  let terminal = secondary
  // On a thread of its own, which starts at once: a block on a global dispatch queue is given no thread while the
  // other tests keep every core busy, and the prompt would show only once they are done.
  Thread.detachNewThread {
    let answer = Result { try TerminalPrompt.ask("Value: ", showing: text, reading: terminal, writing: terminal) }
    box.answer.withLock { $0 = answer }
    box.done.signal()
  }
  // The prompt writes its message only once echo is off, so typing starts after it shows.
  var shown = shownText(primary, until: "Value: ")
  for chunk in chunks {
    var written = 0
    while written < chunk.count {
      let count = chunk[written...].withUnsafeBytes { write(primary, $0.baseAddress, $0.count) }
      guard count > 0 else { break }
      written += count
    }
    usleep(5_000)
  }
  guard box.done.wait(timeout: .now() + 10) == .success, let answer = box.answer.withLock({ $0 }) else {
    throw NoAnswer()
  }
  shown += shownText(primary, until: nil)
  var settings = termios()
  tcgetattr(secondary, &settings)
  return Prompted(
    answer: try answer.get(), shown: shown, leftover: unreadBytes(secondary),
    echoesAfterwards: settings.c_lflag & tcflag_t(ECHO) != 0)
}

/// What the primary side shows, read until `marker` appears or the terminal stays quiet for a while.
func shownText(_ primary: Int32, until marker: String?) -> String {
  var shown: [UInt8] = []
  var buffer = [UInt8](repeating: 0, count: 1024)
  var waiting = pollfd(fd: primary, events: Int16(POLLIN), revents: 0)
  while poll(&waiting, 1, marker == nil ? 100 : 5_000) > 0 {
    let count = read(primary, &buffer, buffer.count)
    guard count > 0 else { break }
    shown += buffer[0..<count]
    if let marker, String(decoding: shown, as: UTF8.self).contains(marker) { break }
  }
  return String(decoding: shown, as: UTF8.self)
}

/// How many bytes wait unread on the secondary side, partial lines included.
func unreadBytes(_ secondary: Int32) -> Int {
  var settings = termios()
  tcgetattr(secondary, &settings)
  var raw = settings
  raw.c_lflag &= ~tcflag_t(ICANON)
  withUnsafeMutableBytes(of: &raw.c_cc) { characters in
    characters[Int(VMIN)] = 0
    characters[Int(VTIME)] = 0
  }
  tcsetattr(secondary, TCSANOW, &raw)
  defer { tcsetattr(secondary, TCSANOW, &settings) }
  var buffer = [UInt8](repeating: 0, count: 8192)
  return max(0, read(secondary, &buffer, buffer.count))
}
