import Foundation
import Testing

@testable import KeystowCore

/// `AgeFile` against the test vectors of the age format (``AgeVector``): the 25 for the `scrypt` recipient, which
/// `open` is given whole, and the 28 for the payload, which `AgePayload` is given after the header.
@Suite struct AgeVectorTests {
  /// The failure that each `scrypt` vector that does not open gives; every other one that does not open is a
  /// malformed header.
  private static let failures: [String: AgeFile.Failure] = [
    "scrypt_bad_tag": .wrongPassphrase,
    "scrypt_no_match": .wrongPassphrase,
    "scrypt_work_factor_wrong": .wrongPassphrase,
    "scrypt_work_factor_23": .workFactorTooLarge,
    "scrypt_uppercase": .notOnePassphrase,
    "scrypt_and_x25519": .notOnePassphrase,
    "scrypt_double": .notOnePassphrase,
  ]

  @Test func findsEveryVector() throws {
    let all = try AgeVector.all()
    #expect(all.count == AgeVector.count)
    let counts = ["scrypt": 25, "stream": 28, "stanza": 14, "hmac": 8, "armor": 37, "hybrid": 18]
    for (prefix, count) in counts {
      #expect(all.filter { $0.name.hasPrefix(prefix) }.count == count, "\(prefix)")
    }
  }

  @Test func opensTheScryptVectorsAsTheFormatSays() throws {
    let vectors = try AgeVector.all(withPrefix: "scrypt")
    for vector in vectors {
      for passphrase in vector.passphrases {
        if vector.expectsSuccess {
          let opened = try AgeFile.open(vector.file, passphrase: passphrase)
          #expect(AgeVector.hash(opened) == vector.payloadHash, "\(vector.name)")
        } else {
          let expected = Self.failures[vector.name] ?? .malformedHeader
          #expect(throws: expected, "\(vector.name)") { try AgeFile.open(vector.file, passphrase: passphrase) }
        }
      }
    }
  }

  /// The bytes of `file` after the line that begins `---`, through its line feed.
  private func afterHeader(_ file: [UInt8]) throws -> ArraySlice<UInt8> {
    var start = 0
    while let end = file[start...].firstIndex(of: UInt8(ascii: "\n")) {
      if file[start...].starts(with: Array("---".utf8)) { return file[(end + 1)...] }
      start = end + 1
    }
    throw AgeFile.Failure.malformedHeader
  }

  @Test func opensThePayloadOfTheStreamVectorsAsTheFormatSays() throws {
    let vectors = try AgeVector.all(withPrefix: "stream")
    for vector in vectors {
      let payload = try afterHeader(vector.file)
      if vector.expectsSuccess {
        let opened = try AgePayload.open(payload, fileKey: vector.fileKey)
        #expect(AgeVector.hash(opened) == vector.payloadHash, "\(vector.name)")
      } else {
        #expect(throws: AgePayload.Damaged(), "\(vector.name)") {
          try AgePayload.open(payload, fileKey: vector.fileKey)
        }
      }
    }
  }
}
