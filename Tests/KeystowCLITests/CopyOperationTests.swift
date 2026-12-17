import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowCLI

/// The value that a copy takes, with a stand-in for Touch ID and a throwaway store. The value is a made-up one that is
/// only compared, and never printed.
@Suite struct CopyOperationTests {
  private let name = try! ItemName("acme/TOKEN")
  private let value = RecordingClipboard.madeUpValue

  private func store(_ arguments: [String] = [], in store: TestStore, keys: SoftwareMacKeys) {
    let input = FakeInput(standardInput: Array(value.utf8))
    #expect(run(["set", name.rawValue] + arguments, store: store, input: input, keys: keys).code == 0)
  }

  @Test func givesTheValueAfterOneApprovalOfTouchIDAlone() throws {
    try withTestStore { testStore in
      let keys = SoftwareMacKeys()
      store(in: testStore, keys: keys)
      let bytes = try copiedValue(of: name, in: testContext(store: testStore, keys: keys))
      #expect(sameBytes(bytes, value))
      #expect(keys.reasons == ["copy the item acme/TOKEN to the clipboard"])
    }
  }

  @Test(arguments: [NotApproved.cancelled, .unanswered, .takenAway, .noMatch])
  func givesNothingWhereTheDialogIsNotApproved(_ why: NotApproved) throws {
    try withTestStore { testStore in
      let keys = SoftwareMacKeys()
      store(in: testStore, keys: keys)
      keys.answer = .notApproved(why)
      #expect(throws: KeystowError.notApproved(why)) {
        try copiedValue(of: name, in: testContext(store: testStore, keys: keys))
      }
      #expect(keys.reasons == [Protection.reasonToCopy(name)])
    }
  }

  @Test(arguments: [TouchIDUnavailable.notInReach, .noFinger, .lockedOut, .other(code: -1)])
  func asksForNothingWhereTouchIDCannotBeAskedFor(_ why: TouchIDUnavailable) throws {
    try withTestStore { testStore in
      let keys = SoftwareMacKeys()
      store(in: testStore, keys: keys)
      keys.unavailable = why
      #expect(throws: KeystowError.touchIDUnavailable(why)) {
        try copiedValue(of: name, in: testContext(store: testStore, keys: keys))
      }
      #expect(keys.reasons.isEmpty)
    }
  }

  @Test func opensAProtectedItemUnderTheOneDialogOfTheCopy() throws {
    try withTestStore { testStore in
      let keys = SoftwareMacKeys()
      try setUpTier(of: testStore, keys: keys)
      store(["--exposure", "protected"], in: testStore, keys: keys)
      let before = keys.reasons.count
      let bytes = try copiedValue(of: name, in: testContext(store: testStore, keys: keys))
      #expect(sameBytes(bytes, value))
      #expect(Array(keys.reasons.dropFirst(before)) == [Protection.reasonToCopy(name)])
    }
  }

  @Test func refusesAProtectedItemThatItsDialogDoesNotApprove() throws {
    try withTestStore { testStore in
      let keys = SoftwareMacKeys()
      try setUpTier(of: testStore, keys: keys)
      store(["--exposure", "protected"], in: testStore, keys: keys)
      keys.answer = .notApproved(.cancelled)
      #expect(throws: KeystowError.notApproved(.cancelled)) {
        try copiedValue(of: name, in: testContext(store: testStore, keys: keys))
      }
    }
  }

  @Test func refusesUnderNoRevealBeforeOpeningTheStoreOrAskingForAnything() throws {
    try withTestStore { testStore in
      let keys = SoftwareMacKeys()
      store(in: testStore, keys: keys)
      let openings = StoreOpenings()
      let context = testContext(
        store: testStore, environment: ["KEYSTOW_NO_REVEAL": "1"], openings: openings, keys: keys)
      let before = openings.value
      #expect(throws: KeystowError.self) { try copiedValue(of: name, in: context) }
      #expect(keys.reasons.isEmpty && openings.value == before)
    }
  }

  @Test func saysThatAMissingItemIsMissingAndAsksForNothing() throws {
    try withTestStore { testStore in
      let keys = SoftwareMacKeys()
      store(in: testStore, keys: keys)
      let other = try ItemName("acme/OTHER")
      #expect(throws: KeystowError.notFound(other)) {
        try copiedValue(of: other, in: testContext(store: testStore, keys: keys))
      }
      #expect(keys.reasons.isEmpty)
    }
  }
}
