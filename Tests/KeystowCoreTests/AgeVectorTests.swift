import CryptoKit
import Foundation
import Testing

@testable import KeystowCore

/// `AgeFile` against the test vectors of the age format that `Vectors/age` holds (C2SP/CCTV): the 25 for the `scrypt`
/// recipient, which `open` is given whole, and the 28 for the payload, which `AgePayload` is given after the header.
@Suite struct AgeVectorTests {
  /// How many vectors the directory holds, so that a path that finds fewer fails the suite.
  static let vectorCount = 133

  /// A vector: its name, its `key: value` lines and the age file that follows the empty line, inflated when it was
  /// compressed.
  struct Vector {
    let name: String
    let fields: [String: [String]]
    let file: [UInt8]

    /// The value of a key that a vector gives once.
    func value(_ key: String) -> String? { fields[key]?.first }
    var expectsSuccess: Bool { value("expect") == "success" }
    /// The hex SHA-256 of the plaintext that a vector that expects success opens to.
    var payloadHash: String? { value("payload") }
    var passphrases: [[UInt8]] { (fields["passphrase"] ?? [""]).map { Array($0.utf8) } }
    var fileKey: [UInt8] {
      stride(from: 0, to: 32, by: 2).map { UInt8(value("file key")!.dropFirst($0).prefix(2), radix: 16)! }
    }

    /// Reads the vector in `url`: lines of `key: value`, an empty line and the file, which is a zlib stream when the
    /// vector says `compressed: zlib`.
    init(_ url: URL) throws {
      name = url.lastPathComponent
      let bytes = [UInt8](try Data(contentsOf: url))
      let split = try #require(bytes.indices.first { bytes[$0...].starts(with: Array("\n\n".utf8)) })
      var fields: [String: [String]] = [:]
      for line in String(decoding: bytes[..<split], as: UTF8.self).split(separator: "\n") {
        guard let colon = line.range(of: ": ") else { continue }
        fields[String(line[..<colon.lowerBound]), default: []].append(String(line[colon.upperBound...]))
      }
      self.fields = fields
      let rest = Array(bytes[(split + 2)...])
      if fields["compressed"]?.first == "zlib" {
        // A zlib stream is a two-byte header, raw deflate and a checksum; the decompressor takes the deflate alone.
        file = [UInt8](try (NSData(data: Data(rest.dropFirst(2))).decompressed(using: .zlib)) as Data)
      } else {
        file = rest
      }
    }
  }

  /// Every vector of the directory, by name.
  static func vectors(withPrefix prefix: String = "") throws -> [Vector] {
    let directory = try #require(Bundle.module.resourceURL).appendingPathComponent("Vectors/age/testdata")
    let names = try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
    return try names.filter { $0.hasPrefix(prefix) }.map { try Vector(directory.appendingPathComponent($0)) }
  }

  /// The hex SHA-256 of `bytes`.
  private func hash(_ bytes: [UInt8]) -> String { SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined() }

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
    let all = try Self.vectors()
    #expect(all.count == Self.vectorCount)
    let counts = ["scrypt": 25, "stream": 28, "stanza": 14, "hmac": 8, "armor": 37, "hybrid": 18]
    for (prefix, count) in counts {
      #expect(all.filter { $0.name.hasPrefix(prefix) }.count == count, "\(prefix)")
    }
  }

  @Test func opensTheScryptVectorsAsTheFormatSays() throws {
    let vectors = try Self.vectors(withPrefix: "scrypt")
    for vector in vectors {
      for passphrase in vector.passphrases {
        if vector.expectsSuccess {
          let opened = try AgeFile.open(vector.file, passphrase: passphrase)
          #expect(hash(opened) == vector.payloadHash, "\(vector.name)")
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
    let vectors = try Self.vectors(withPrefix: "stream")
    for vector in vectors {
      let payload = try afterHeader(vector.file)
      if vector.expectsSuccess {
        let opened = try AgePayload.open(payload, fileKey: vector.fileKey)
        #expect(hash(opened) == vector.payloadHash, "\(vector.name)")
      } else {
        #expect(throws: AgePayload.Damaged(), "\(vector.name)") {
          try AgePayload.open(payload, fileKey: vector.fileKey)
        }
      }
    }
  }
}
