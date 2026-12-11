import Foundation
import Testing

@testable import KeystowCore

/// `RecoveryStanza`: that it opens for its key and for no other, what it refuses, and the format's test vectors for
/// the `mlkem768x25519` recipient, which are opened with the identities that the test suite publishes.
@Suite struct RecoveryStanzaTests {
  static let fileKey = (0..<16).map { UInt8($0 &* 11 &+ 3) }

  @Test func opensForTheKeyItWasWrappedTo() throws {
    let key = try RecoveryKey()
    let stanza = try RecoveryStanza.wrap(Self.fileKey, to: key.recipient)
    #expect(stanza.arguments.count == 2 && stanza.type == "mlkem768x25519")
    // 1,120 bytes are 1,494 characters of base64 without padding, and the body is the key and its tag.
    #expect(stanza.arguments[1].count == 1494 && stanza.body.count == 32)
    #expect(try RecoveryStanza.unwrap(stanza, with: key) == Self.fileKey)
    #expect(try RecoveryStanza.unwrap(stanza, with: RecoveryKey()) == nil)
  }

  @Test func wrapsTheSameKeyAnotherWayEveryTime() throws {
    let key = try RecoveryKey()
    #expect(
      try RecoveryStanza.wrap(Self.fileKey, to: key.recipient) != RecoveryStanza.wrap(Self.fileKey, to: key.recipient))
  }

  @Test func passesOverAStanzaOfAnotherType() throws {
    let key = try RecoveryKey()
    let stanza = try RecoveryStanza.wrap(Self.fileKey, to: key.recipient)
    for type in ["MLKEM768X25519", "X25519", "example.com/other"] {
      let other = AgeStanza(arguments: [type] + stanza.arguments.dropFirst(), body: stanza.body)
      #expect(try RecoveryStanza.unwrap(other, with: key) == nil)
    }
  }

  @Test func doesNotOpenAStanzaThatWasChanged() throws {
    let key = try RecoveryKey()
    let stanza = try RecoveryStanza.wrap(Self.fileKey, to: key.recipient)
    var body = stanza.body
    body[0] ^= 1
    #expect(try RecoveryStanza.unwrap(AgeStanza(arguments: stanza.arguments, body: body), with: key) == nil)
    var encapsulation = try #require(AgeFormat.decodeBase64(Array(stanza.arguments[1].utf8)))
    encapsulation[10] ^= 1
    let changed = AgeStanza(arguments: [stanza.type, AgeFormat.encodeBase64(encapsulation)], body: stanza.body)
    #expect(try RecoveryStanza.unwrap(changed, with: key) == nil)
  }

  @Test func refusesAStanzaOfItsTypeThatBreaksItsRules() throws {
    let key = try RecoveryKey()
    let stanza = try RecoveryStanza.wrap(Self.fileKey, to: key.recipient)
    let encapsulation = try #require(AgeFormat.decodeBase64(Array(stanza.arguments[1].utf8)))
    let broken = [
      AgeStanza(arguments: [stanza.type], body: stanza.body),
      AgeStanza(arguments: stanza.arguments + ["more"], body: stanza.body),
      AgeStanza(arguments: [stanza.type, AgeFormat.encodeBase64(encapsulation.dropLast())], body: stanza.body),
      AgeStanza(arguments: [stanza.type, AgeFormat.encodeBase64(encapsulation + [0])], body: stanza.body),
      AgeStanza(arguments: [stanza.type, stanza.arguments[1] + "="], body: stanza.body),
      AgeStanza(arguments: stanza.arguments, body: stanza.body + [0]),
      AgeStanza(arguments: stanza.arguments, body: Array(stanza.body.dropLast())),
      AgeStanza(arguments: stanza.arguments, body: []),
      // A share of X25519 that is a point of low order: the points whose first coordinate is 0 and 1.
      AgeStanza(
        arguments: [
          stanza.type, AgeFormat.encodeBase64(encapsulation.dropLast(32) + [UInt8](repeating: 0, count: 32)),
        ],
        body: stanza.body),
      AgeStanza(
        arguments: [
          stanza.type, AgeFormat.encodeBase64(encapsulation.dropLast(32) + [1] + [UInt8](repeating: 0, count: 31)),
        ],
        body: stanza.body),
    ]
    for stanza in broken {
      #expect(throws: RecoveryStanza.Malformed()) { try RecoveryStanza.unwrap(stanza, with: key) }
    }
  }

  /// What a file comes to for the identities of a vector, in the words that a vector expects it in. The stanzas are
  /// tried in order and the first that opens gives the file key, as the format's reference implementation does it.
  private func outcome(of vector: AgeVector, with keys: [RecoveryKey]) -> String {
    guard let header = try? AgeHeader(parsing: vector.file) else { return "header failure" }
    var fileKey: [UInt8]?
    search: for stanza in header.stanzas {
      for key in keys {
        do {
          if let found = try RecoveryStanza.unwrap(stanza, with: key) {
            fileKey = found
            break search
          }
        } catch {
          return "header failure"
        }
      }
    }
    guard let fileKey else { return "no match" }
    guard header.isAuthentic(in: vector.file, fileKey: fileKey) else { return "HMAC failure" }
    guard let opened = try? AgePayload.open(vector.file[header.payloadStart...], fileKey: fileKey) else {
      return "payload failure"
    }
    return AgeVector.hash(opened) == vector.payloadHash ? "success" : "another payload"
  }

  @Test func opensTheVectorsForItsRecipientAsTheFormatSays() throws {
    let vectors = try AgeVector.all(withPrefix: "hybrid")
    #expect(vectors.count == 18)
    for vector in vectors {
      let keys = try vector.identities.filter { $0.hasPrefix("AGE-SECRET-KEY-PQ-") }.map(RecoveryKey.init(text:))
      #expect(!keys.isEmpty, "\(vector.name)")
      let outcome = outcome(of: vector, with: keys)
      // One vector's failure is the X25519 recipient's to find: its X25519 stanza holds what only a stanza of this
      // type may. keystow reads no X25519 stanza and passes it over, so the file is for nobody.
      let expected = vector.name == "hybrid_x25519_arg" ? "no match" : vector.expectation
      #expect(outcome == expected, "\(vector.name)")
    }
  }
}
