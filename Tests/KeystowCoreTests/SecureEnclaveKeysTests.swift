import LocalAuthentication
import Testing

@testable import KeystowCore

/// What `SecureEnclaveKeys` makes of the codes that LocalAuthentication gives. Only that part runs here: nothing in
/// the tests makes a key in the Secure Enclave or asks for Touch ID, which `research/touch-id` does instead.
@Suite struct SecureEnclaveKeysTests {
  @Test func saysWhyTouchIDCannotBeAskedFor() {
    let reasons: [(LAError.Code, TouchIDUnavailable)] = [
      (.biometryNotAvailable, .notInReach), (.biometryNotPaired, .notInReach), (.biometryDisconnected, .notInReach),
      (.biometryNotEnrolled, .noFinger), (.biometryLockout, .lockedOut),
    ]
    for (code, why) in reasons {
      #expect(SecureEnclaveKeys.unavailable(code: code.rawValue) == why)
    }
    // A code that says nothing of Touch ID is passed on as it is.
    #expect(SecureEnclaveKeys.unavailable(code: LAError.Code.passcodeNotSet.rawValue) == .other(code: -5))
    #expect(SecureEnclaveKeys.unavailable(code: LAError.Code.notInteractive.rawValue) == .other(code: -1004))
    #expect(SecureEnclaveKeys.unavailable(code: 12345) == .other(code: 12345))
    #expect(SecureEnclaveKeys.unavailable(code: nil) == .other(code: 0))
  }

  @Test func tellsADialogThatWasNotApprovedFromOneThatCouldNotBeAskedFor() {
    let outcomes: [(LAError.Code, MacKeysFailure)] = [
      (.userCancel, .notApproved(.cancelled)), (.userFallback, .notApproved(.cancelled)),
      (.systemCancel, .notApproved(.takenAway)), (.appCancel, .notApproved(.unanswered)),
      (.authenticationFailed, .notApproved(.noMatch)), (.biometryLockout, .unavailable(.lockedOut)),
      (.biometryNotEnrolled, .unavailable(.noFinger)), (.biometryNotAvailable, .unavailable(.notInReach)),
      (.notInteractive, .unavailable(.other(code: -1004))), (.invalidContext, .unavailable(.other(code: -10))),
    ]
    for (code, failure) in outcomes {
      #expect(SecureEnclaveKeys.failure(code: code.rawValue) == failure)
    }
    #expect(SecureEnclaveKeys.failure(code: nil) == .unavailable(.other(code: 0)))
  }

  /// The numbers of the SDK's header, which the records quote.
  @Test func countsOnTheCodesThatTheRecordsName() {
    #expect(LAError.Code.authenticationFailed.rawValue == -1)
    #expect(LAError.Code.userCancel.rawValue == -2)
    #expect(LAError.Code.systemCancel.rawValue == -4)
    #expect(LAError.Code.appCancel.rawValue == -9)
    #expect(LAError.Code.notInteractive.rawValue == -1004)
  }
}
