import KeystowCore
import Testing

@testable import KeystowCLI

/// The stand-in that the interface's tests use for the pasteboard, and the one thing of the real one that can be tested
/// without writing to the user's clipboard.
@Suite struct ClipboardTests {
  private let value = RecordingClipboard.madeUpValue

  @Test func theStandInClearsOnlyAtTheCountThatItReturned() {
    let clipboard = RecordingClipboard(expecting: value)
    let first = try? clipboard.write(SecretBytes(copying: Array(value.utf8)))
    #expect(first == 1)
    #expect(!clipboard.clear(ifChangeCount: 0))
    #expect(clipboard.clear(ifChangeCount: 1))
    // A clear changes the count, as clearing a pasteboard does, so the same count clears nothing twice.
    #expect(!clipboard.clear(ifChangeCount: 1))
    #expect(
      clipboard.clears == [
        .init(count: 0, cleared: false), .init(count: 1, cleared: true), .init(count: 1, cleared: false),
      ])
  }

  @Test func theStandInLeavesWhatWasCopiedElsewhereAndTellsWhetherAWriteHeldTheValue() throws {
    let clipboard = RecordingClipboard(expecting: value)
    let count = try clipboard.write(SecretBytes(copying: Array(value.utf8)))
    _ = try clipboard.write(SecretBytes(copying: Array("another-made-up-value".utf8)))
    clipboard.copyElsewhere()
    #expect(clipboard.writes == [true, false])
    #expect(clipboard.counts == [1, 2])
    #expect(!clipboard.clear(ifChangeCount: count))
    clipboard.failure = .clipboardUnavailable(reason: "no")
    #expect(throws: KeystowError.clipboardUnavailable(reason: "no")) {
      try clipboard.write(SecretBytes(copying: Array(value.utf8)))
    }
    #expect(clipboard.writes.count == 2)
  }

  @Test func theClipboardOfTheProcessClearsNothingBeforeAnythingWasWritten() {
    // A count that no write returned clears nothing, and asks for nothing, AppKit included. It is a new clipboard, and
    // never the one of the process, which no test writes to.
    #expect(!PasteboardClipboard().clear(ifChangeCount: 0))
  }

  @Test func aClipboardThatCannotBeWrittenToExitsWithOneAndSaysSo() {
    let error = KeystowError.clipboardUnavailable(reason: "AppKit did not load")
    #expect(error.exitCode == 1)
    #expect(error.message == "the clipboard cannot be written to: AppKit did not load")
  }
}
