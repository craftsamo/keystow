import Foundation
import Testing

@testable import KeystowCore

/// `RecoveryKey` and `RecoveryRecipient`: the two texts of a key, what reads as one, and that the private half never
/// shows itself. Every key is made by the test that uses it and guards nothing.
@Suite struct RecoveryKeyTests {
  static let privatePrefix = "AGE-SECRET-KEY-PQ-1"
  static let publicPrefix = "age1pq1"

  @Test func writesItsTwoHalvesAsTheAgeFormatDoes() throws {
    let key = try RecoveryKey()
    let text = key.text
    #expect(text.count == 77 && text.hasPrefix(Self.privatePrefix) && text == text.uppercased())
    let recipient = key.recipient.text
    #expect(recipient.count == 1959 && recipient.hasPrefix(Self.publicPrefix) && recipient == recipient.lowercased())
  }

  @Test func readsBackWhatItWrote() throws {
    let key = try RecoveryKey()
    #expect(try RecoveryKey(text: key.text).recipient == key.recipient)
    #expect(try RecoveryKey(text: key.text.lowercased()).recipient == key.recipient)
    #expect(try RecoveryKey(text: "  \(key.text)\n").recipient == key.recipient)
    #expect(try RecoveryRecipient(text: key.recipient.text) == key.recipient)
  }

  @Test func makesAnotherKeyEveryTime() throws {
    #expect(try RecoveryKey().recipient != RecoveryKey().recipient)
  }

  @Test func tellsAKeyThatWasMistyped() throws {
    let text = try RecoveryKey().text
    var changed = Array(text)
    // Q and P are both of the alphabet, so the text is still written as a key is.
    changed[30] = changed[30] == "Q" ? "P" : "Q"
    #expect(throws: RecoveryKey.Failure.mistyped) { try RecoveryKey(text: String(changed)) }
    #expect(throws: RecoveryKey.Failure.mistyped) { try RecoveryKey(text: String(text.dropLast())) }
    #expect(throws: RecoveryKey.Failure.mistyped) { try RecoveryKey(text: text + "Q") }
    var swapped = Array(text)
    swapped.swapAt(40, 41)
    if swapped != Array(text) {
      #expect(throws: RecoveryKey.Failure.mistyped) { try RecoveryKey(text: String(swapped)) }
    }
  }

  @Test func refusesWhatIsNoRecoveryKey() throws {
    let key = try RecoveryKey()
    let seed = (0..<32).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ 1) }
    let refused = [
      "", "not a key", key.recipient.text,
      // Upper and lower case mixed, which Bech32 does not read.
      key.text.prefix(40) + key.text.dropFirst(40).lowercased(),
      // A key of age's older kind, on X25519 alone, and one of the right kind with a byte too few.
      Bech32.encode(seed, prefix: "age-secret-key-", uppercase: true),
      Bech32.encode(Array(seed.dropLast()), prefix: "age-secret-key-pq-", uppercase: true),
      // White space inside the text.
      key.text.prefix(40) + " " + key.text.dropFirst(40),
    ]
    for text in refused {
      #expect(throws: RecoveryKey.Failure.notARecoveryKey) { try RecoveryKey(text: String(text)) }
    }
  }

  @Test func refusesWhatIsNoRecipient() throws {
    let key = try RecoveryKey()
    let recipient = key.recipient.text
    var changed = Array(recipient)
    changed[100] = changed[100] == "q" ? "p" : "q"
    let refused = [
      "", key.text, String(changed), String(recipient.dropLast()),
      recipient.uppercased().replacingOccurrences(of: "Q", with: "q"),
      Bech32.encode([UInt8](repeating: 1, count: 32), prefix: "age", uppercase: false),
      Bech32.encode([UInt8](repeating: 1, count: 100), prefix: "age1pq", uppercase: false),
    ]
    for text in refused {
      #expect(throws: RecoveryRecipient.NotARecipient()) { try RecoveryRecipient(text: text) }
    }
  }

  @Test func neverShowsItself() throws {
    let key = try RecoveryKey()
    var dumped = ""
    dump(key, to: &dumped)
    for shown in [
      "\(key)", String(describing: key), String(reflecting: key), dumped, "\([key])", "\(Optional(key) as Any)",
    ] {
      #expect(!shown.contains("AGE-SECRET") && !shown.lowercased().contains(key.text.dropFirst(19).lowercased()))
      #expect(shown.contains("<recovery key>"))
    }
  }

  @Test func readsTheIdentitiesOfTheFormatsVectors() throws {
    let identities = try AgeVector.all(withPrefix: "hybrid").flatMap(\.identities)
      .filter { $0.hasPrefix(Self.privatePrefix) }
    #expect(identities.count >= 18)
    for identity in identities {
      let key = try RecoveryKey(text: identity)
      #expect(key.text == identity)
    }
  }
}
