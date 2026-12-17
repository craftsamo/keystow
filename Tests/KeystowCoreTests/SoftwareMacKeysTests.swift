import Foundation
import KeystowCore
import KeystowTestSupport
import Testing

/// `SoftwareMacKeys`, which stands for the Secure Enclave and Touch ID in every other test: that it keeps what
/// `MacKeys` asks of an implementation. Every value and key is made up.
@Suite struct SoftwareMacKeysTests {
  private let value = try! SecretValue(Array("not-a-real-value".utf8))
  private let reason = "read the protected item acme/KEY"

  /// A value sealed to the keys that `representations` restore, and to a recovery key made for it.
  private func seal(_ keys: SoftwareMacKeys, _ representations: MacKeyRepresentations) throws -> SealedValue {
    try SealedValue.seal(
      value, to: try keys.publicKeys(of: representations), recovery: try RecoveryKey().recipient)
  }

  @Test func makesAnotherPairEveryTimeAndGivesItsPublicHalves() throws {
    let keys = SoftwareMacKeys()
    let first = try keys.make()
    let second = try keys.make()
    #expect(first != second)
    #expect(try keys.publicKeys(of: first) == keys.publicKeys(of: first))
    #expect(try keys.publicKeys(of: first) != keys.publicKeys(of: second))
  }

  @Test func opensWhatWasSealedToItsKeysAfterOneDialog() throws {
    let keys = SoftwareMacKeys()
    let representations = try keys.make()
    let sealed = [try seal(keys, representations), try seal(keys, representations), try seal(keys, representations)]
    #expect(try keys.open(sealed, with: representations, reason: reason) == [value, value, value])
    #expect(keys.reasons == [reason])
    #expect(try keys.open([], with: representations, reason: "another") == [])
    #expect(keys.reasons == [reason, "another"])
  }

  @Test func countsOnlyItsOwnKeysAsItsOwn() throws {
    let keys = SoftwareMacKeys(mac: 1)
    let other = SoftwareMacKeys(mac: 2)
    let representations = try keys.make()
    #expect(keys.areOwn(representations))
    #expect(!other.areOwn(representations))
    // The other Mac still reads the public halves from the bytes, and cannot use the keys.
    #expect(try other.publicKeys(of: representations) == keys.publicKeys(of: representations))
    let sealed = try seal(keys, representations)
    #expect(throws: MacKeysFailure.notThisMacs) { try other.open([sealed], with: representations, reason: reason) }
    #expect(other.reasons.isEmpty)
  }

  @Test func refusesBytesThatRestoreNoKeys() throws {
    let keys = SoftwareMacKeys()
    let representations = try keys.make()
    let broken = [
      MacKeyRepresentations(curve: Array(representations.curve.dropLast()), lattice: representations.lattice),
      MacKeyRepresentations(curve: representations.curve, lattice: representations.lattice + [0]),
      MacKeyRepresentations(curve: [], lattice: []),
    ]
    for representations in broken {
      #expect(!keys.areOwn(representations))
      #expect(throws: MacKeysFailure.notThisMacs) { try keys.publicKeys(of: representations) }
      #expect(throws: MacKeysFailure.notThisMacs) { try keys.open([], with: representations, reason: reason) }
    }
    #expect(keys.reasons.isEmpty)
  }

  @Test func raisesNoDialogWhenTouchIDCannotBeAskedFor() throws {
    let keys = SoftwareMacKeys()
    let representations = try keys.make()
    let sealed = try seal(keys, representations)
    #expect(keys.touchIDUnavailable() == nil)
    for unavailable in [TouchIDUnavailable.notInReach, .noFinger, .lockedOut, .other(code: -1)] {
      keys.unavailable = unavailable
      #expect(keys.touchIDUnavailable() == unavailable)
      #expect(throws: MacKeysFailure.unavailable(unavailable)) {
        try keys.open([sealed], with: representations, reason: reason)
      }
    }
    #expect(keys.reasons.isEmpty)
    // The keys are still its own, and a value is still sealed to them.
    #expect(keys.areOwn(representations))
    #expect(try seal(keys, representations).isSealed(to: keys.publicKeys(of: representations)))
  }

  @Test func opensNothingWhenTheDialogIsNotApproved() throws {
    let keys = SoftwareMacKeys()
    let representations = try keys.make()
    let sealed = try seal(keys, representations)
    for why in [NotApproved.cancelled, .unanswered, .takenAway, .noMatch] {
      keys.answer = .notApproved(why)
      #expect(throws: MacKeysFailure.notApproved(why)) {
        try keys.open([sealed], with: representations, reason: reason)
      }
    }
    #expect(keys.reasons.count == 4)
    keys.answer = .approved
    #expect(try keys.open([sealed], with: representations, reason: reason) == [value])
  }

  @Test func approvesWithNothingToOpenAndKeepsTheReasonOfEachDialog() throws {
    let keys = SoftwareMacKeys()
    try keys.approve(reason: reason)
    #expect(keys.reasons == [reason])
    for why in [NotApproved.cancelled, .unanswered, .takenAway, .noMatch] {
      keys.answer = .notApproved(why)
      #expect(throws: MacKeysFailure.notApproved(why)) { try keys.approve(reason: reason) }
    }
    #expect(keys.reasons.count == 5)
    // Where Touch ID cannot be asked for, no dialog comes up and no reason is kept.
    keys.unavailable = .noFinger
    #expect(throws: MacKeysFailure.unavailable(.noFinger)) { try keys.approve(reason: reason) }
    #expect(keys.reasons.count == 5)
  }

  @Test func refusesAfterAnApprovalOnceItsKeysNoLongerWork() throws {
    let keys = SoftwareMacKeys()
    let representations = try keys.make()
    let sealed = try seal(keys, representations)
    keys.refusesAfterApproval = true
    #expect(throws: MacKeysFailure.refusedAfterApproval) {
      try keys.open([sealed], with: representations, reason: reason)
    }
    // The dialog came up, and nothing shows before it that the keys no longer work.
    #expect(keys.reasons == [reason])
    #expect(keys.areOwn(representations))
  }

  @Test func namesTheValueThatItsKeysDoNotOpen() throws {
    let keys = SoftwareMacKeys()
    let representations = try keys.make()
    let others = try keys.make()
    let sealed = [try seal(keys, representations), try seal(keys, others), try seal(keys, representations)]
    #expect(throws: MacKeysFailure.valueNotOpened(index: 1, .notOpened)) {
      try keys.open(sealed, with: representations, reason: reason)
    }
  }
}
