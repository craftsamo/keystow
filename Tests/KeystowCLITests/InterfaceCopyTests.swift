import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowCLI

/// The work of a copy, which the loop runs on a thread of its own: the value of an item, taken after the touch and
/// written to a clipboard that records. The value is a made-up one that is only compared, and never printed.
@Suite struct InterfaceCopyTests {
  private let name = try! ItemName("acme/TOKEN")
  private let value = RecordingClipboard.madeUpValue

  /// The made-up item `name` in a throwaway store, and a context over it whose clipboard records and whose Mac's keys are
  /// `keys`. `body` gets the context and the clipboard.
  private func withContext(
    keys: SoftwareMacKeys = SoftwareMacKeys(), _ body: (Context, RecordingClipboard) throws -> Void
  ) throws {
    try withTestStore { store in
      let input = FakeInput(standardInput: Array(value.utf8))
      #expect(run(["set", name.rawValue], store: store, input: input, keys: keys).code == 0)
      let clipboard = RecordingClipboard(expecting: value)
      var context = testContext(store: store, keys: keys)
      context.clipboard = { clipboard }
      try body(context, clipboard)
    }
  }

  @Test func writesTheValueOnceAndWipesTheBufferThatItWrote() throws {
    let keys = SoftwareMacKeys()
    try withContext(keys: keys) { context, clipboard in
      let before = ContinuousClock.now
      let outcome = try copyToClipboard(name, in: context, permit: CopyPermit())
      let after = ContinuousClock.now
      #expect(outcome.name == name && outcome.changeCount == 1)
      // The instant is the write's, taken on the monotonic clock after the dialog and before the call returned.
      #expect(outcome.writtenAt >= before && outcome.writtenAt <= after)
      #expect(clipboard.writes == [true] && clipboard.counts == [1])
      #expect(clipboard.writtenBufferIsWiped)
      #expect(keys.reasons == [Protection.reasonToCopy(name)])
    }
  }

  @Test func writesNothingWhereTheDialogIsNotApproved() throws {
    let keys = SoftwareMacKeys()
    keys.answer = .notApproved(.cancelled)
    try withContext(keys: keys) { context, clipboard in
      #expect(throws: KeystowError.notApproved(.cancelled)) {
        try copyToClipboard(name, in: context, permit: CopyPermit())
      }
      #expect(clipboard.writes.isEmpty)
    }
  }

  @Test func wipesTheBufferWhereTheClipboardFails() throws {
    try withContext { context, clipboard in
      clipboard.failure = .clipboardUnavailable(reason: "no such pasteboard")
      #expect(throws: KeystowError.clipboardUnavailable(reason: "no such pasteboard")) {
        try copyToClipboard(name, in: context, permit: CopyPermit())
      }
      #expect(clipboard.writes.isEmpty && clipboard.writtenBufferIsWiped)
    }
  }

  @Test func writesNothingOnceTheInterfaceRevokedTheCopy() throws {
    let keys = SoftwareMacKeys()
    try withContext(keys: keys) { context, clipboard in
      let permit = CopyPermit()
      #expect(permit.revoke() == nil)
      #expect(throws: CopyPermit.Revoked.self) { try copyToClipboard(name, in: context, permit: permit) }
      #expect(clipboard.writes.isEmpty)
      // It was revoked before the worker asked, so that the worker did not ask.
      #expect(keys.reasons.isEmpty)
      var delivered = false
      permit.deliver { delivered = true }
      #expect(!delivered)
    }
  }

  @Test func aCopyRevokedWhileItsDialogWaitsWritesNothingWhenTheDialogIsApprovedLater() throws {
    let gate = GatedMacKeys(SoftwareMacKeys())
    defer { gate.release() }
    try withContext { context, clipboard in
      var context = context
      context.macKeys = { gate }
      let permit = CopyPermit()
      let (name, held) = (name, context)
      let worker = BackgroundRun { try copyToClipboard(name, in: held, permit: permit) }
      #expect(gate.waitUntilAsked())
      #expect(permit.revoke() == nil)
      gate.release()
      // The thread of the worker is joined, within a bound: it has ended, and nothing was written.
      #expect(worker.finished())
      guard case .failure(let error)? = worker.result else {
        Issue.record("the worker did not end with a failure")
        return
      }
      #expect(error is CopyPermit.Revoked)
      #expect(clipboard.writes.isEmpty)
    }
  }

  @Test func givesTheCountOfAWriteThatCameBeforeTheRevoking() throws {
    try withContext { context, clipboard in
      let permit = CopyPermit()
      var delivered = false
      let outcome = try copyToClipboard(name, in: context, permit: permit)
      #expect(outcome.changeCount == 1)
      permit.deliver { delivered = true }
      #expect(delivered)
      #expect(permit.revoke() == 1)
      #expect(clipboard.clear(ifChangeCount: 1))
    }
  }
}
