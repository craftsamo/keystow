import CryptoKit
import Foundation
import Testing

@testable import KeystowCore

/// `MacStanza` with keys of software in place of the Secure Enclave's: that it opens for the two keys it was
/// wrapped to and for no others, what its tag says, and what it refuses.
@Suite struct MacStanzaTests {
  static let fileKey = (0..<16).map { UInt8($0 &* 13 &+ 7) }
  static let type = "github.com/craftsamo/keystow/mlkem768p256"

  private func unwrap(_ stanza: AgeStanza, _ keys: TestMacKeys) throws -> [UInt8]? {
    try MacStanza.unwrap(stanza, curve: keys.curve, lattice: keys.lattice)
  }

  /// The bytes of the argument of `stanza` at `index`.
  private func argument(_ index: Int, of stanza: AgeStanza) throws -> [UInt8] {
    try #require(AgeFormat.decodeBase64(Array(stanza.arguments[index].utf8)))
  }

  /// `stanza` with the argument at `index` holding `bytes`.
  private func replacing(_ index: Int, of stanza: AgeStanza, with bytes: [UInt8]) -> AgeStanza {
    var arguments = stanza.arguments
    arguments[index] = AgeFormat.encodeBase64(bytes)
    return AgeStanza(arguments: arguments, body: stanza.body)
  }

  @Test func opensForTheTwoKeysItWasWrappedTo() throws {
    let keys = try TestMacKeys()
    let stanza = try MacStanza.wrap(Self.fileKey, to: keys.publicKeys)
    #expect(stanza.type == Self.type && stanza.arguments.count == 4)
    // A tag of 4 bytes, an encapsulation of 1,088, a point of 65, and a body of the key and its tag.
    #expect(stanza.arguments.dropFirst().map(\.count) == [6, 1451, 87] && stanza.body.count == 32)
    #expect(try unwrap(stanza, keys) == Self.fileKey)
  }

  @Test func opensForNoOtherKeyOfEitherKind() throws {
    let keys = try TestMacKeys()
    let other = try TestMacKeys()
    let stanza = try MacStanza.wrap(Self.fileKey, to: keys.publicKeys)
    #expect(try MacStanza.unwrap(stanza, curve: other.curve, lattice: keys.lattice) == nil)
    #expect(try MacStanza.unwrap(stanza, curve: keys.curve, lattice: other.lattice) == nil)
    #expect(try unwrap(stanza, other) == nil)
  }

  @Test func wrapsTheSameKeyAnotherWayEveryTime() throws {
    let keys = try TestMacKeys()
    #expect(try MacStanza.wrap(Self.fileKey, to: keys.publicKeys) != MacStanza.wrap(Self.fileKey, to: keys.publicKeys))
  }

  @Test func tellsByItsTagWhichKeysItIsFor() throws {
    let keys = try TestMacKeys()
    let other = try TestMacKeys()
    let stanza = try MacStanza.wrap(Self.fileKey, to: keys.publicKeys)
    #expect(try MacStanza.isAddressed(stanza, to: keys.publicKeys))
    #expect(try !MacStanza.isAddressed(stanza, to: other.publicKeys))
    // Either key of the two makes it another pair.
    #expect(
      try !MacStanza.isAddressed(
        stanza, to: MacPublicKeys(curve: other.curve.publicKey, lattice: keys.lattice.publicKey)))
    #expect(
      try !MacStanza.isAddressed(
        stanza, to: MacPublicKeys(curve: keys.curve.publicKey, lattice: other.lattice.publicKey)))
    // A tag that was changed is no longer theirs, and the keys still open the stanza: the header's MAC is what holds
    // the tag to the rest.
    var tag = try argument(1, of: stanza)
    tag[0] ^= 1
    let changed = replacing(1, of: stanza, with: tag)
    #expect(try !MacStanza.isAddressed(changed, to: keys.publicKeys))
    #expect(try unwrap(changed, keys) == Self.fileKey)
  }

  /// The tag, worked out here from what the stanza holds: HKDF-Extract is HMAC under the salt.
  @Test func computesItsTagAsTheTaggedTypesOfTheAgeFormatDo() throws {
    let keys = try TestMacKeys()
    let stanza = try MacStanza.wrap(Self.fileKey, to: keys.publicKeys)
    let point = try argument(3, of: stanza)
    let publicHalves =
      [UInt8](keys.curve.publicKey.x963Representation) + [UInt8](keys.lattice.publicKey.rawRepresentation)
    #expect(publicHalves.count == 65 + 1184)
    let keyHash = Array(SHA256.hash(data: publicHalves).prefix(4))
    let extracted = HMAC<SHA256>.authenticationCode(
      for: point + keyHash, using: SymmetricKey(data: Array(Self.type.utf8)))
    #expect(try argument(1, of: stanza) == Array(extracted.prefix(4)))
  }

  @Test func passesOverAStanzaOfAnotherType() throws {
    let keys = try TestMacKeys()
    let stanza = try MacStanza.wrap(Self.fileKey, to: keys.publicKeys)
    for type in ["mlkem768p256tag", "github.com/craftsamo/keystow/MLKEM768P256", "mlkem768x25519"] {
      let other = AgeStanza(arguments: [type] + stanza.arguments.dropFirst(), body: stanza.body)
      #expect(try unwrap(other, keys) == nil)
      #expect(try !MacStanza.isAddressed(other, to: keys.publicKeys))
    }
  }

  @Test func doesNotOpenAStanzaThatWasChanged() throws {
    let keys = try TestMacKeys()
    let stanza = try MacStanza.wrap(Self.fileKey, to: keys.publicKeys)
    var body = stanza.body
    body[31] ^= 1
    #expect(try unwrap(AgeStanza(arguments: stanza.arguments, body: body), keys) == nil)
    var encapsulation = try argument(2, of: stanza)
    encapsulation[100] ^= 1
    #expect(try unwrap(replacing(2, of: stanza, with: encapsulation), keys) == nil)
    // Another point of the curve in the place of HPKE's encapsulated key.
    let point = [UInt8](P256.KeyAgreement.PrivateKey().publicKey.x963Representation)
    #expect(try unwrap(replacing(3, of: stanza, with: point), keys) == nil)
  }

  @Test func refusesAStanzaOfItsTypeThatBreaksItsRules() throws {
    let keys = try TestMacKeys()
    let stanza = try MacStanza.wrap(Self.fileKey, to: keys.publicKeys)
    let tag = try argument(1, of: stanza)
    let encapsulation = try argument(2, of: stanza)
    var notOnTheCurve = try argument(3, of: stanza)
    notOnTheCurve[64] ^= 1
    let broken = [
      AgeStanza(arguments: Array(stanza.arguments.dropLast()), body: stanza.body),
      AgeStanza(arguments: stanza.arguments + ["more"], body: stanza.body),
      // The stanza as decision 0006 first had it, with no tag.
      AgeStanza(arguments: [stanza.type, stanza.arguments[2], stanza.arguments[3]], body: stanza.body),
      replacing(1, of: stanza, with: tag + [0]),
      replacing(1, of: stanza, with: Array(tag.dropLast())),
      replacing(2, of: stanza, with: Array(encapsulation.dropLast())),
      replacing(2, of: stanza, with: encapsulation + [0]),
      replacing(3, of: stanza, with: notOnTheCurve),
      replacing(3, of: stanza, with: Array(notOnTheCurve.dropLast())),
      AgeStanza(
        arguments: [stanza.type, stanza.arguments[1] + "=", stanza.arguments[2], stanza.arguments[3]],
        body: stanza.body),
      AgeStanza(arguments: stanza.arguments, body: stanza.body + [0]),
      AgeStanza(arguments: stanza.arguments, body: Array(stanza.body.dropLast())),
    ]
    for stanza in broken {
      #expect(throws: MacStanza.Malformed()) { try unwrap(stanza, keys) }
      #expect(throws: MacStanza.Malformed()) { try MacStanza.isAddressed(stanza, to: keys.publicKeys) }
    }
  }
}
