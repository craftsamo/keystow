import CryptoKit
import Foundation
import Testing

/// A test vector of the age format that `Vectors/age` holds (C2SP/CCTV): its name, its `key: value` lines and the
/// age file that follows the empty line, inflated when it was compressed.
struct AgeVector {
  /// How many vectors the directory holds, so that a path that finds fewer fails a suite.
  static let count = 133

  let name: String
  let fields: [String: [String]]
  let file: [UInt8]

  /// The value of a key that a vector gives once.
  func value(_ key: String) -> String? { fields[key]?.first }
  /// What the vector expects of its file: `success`, `no match`, or the failure that it must give.
  var expectation: String { value("expect") ?? "" }
  var expectsSuccess: Bool { expectation == "success" }
  /// The hex SHA-256 of the plaintext that a vector that expects success opens to.
  var payloadHash: String? { value("payload") }
  var passphrases: [[UInt8]] { (fields["passphrase"] ?? [""]).map { Array($0.utf8) } }
  /// The identities that a vector prints, private keys that the test suite publishes. Only the vectors for the
  /// `mlkem768x25519` recipient still have them.
  var identities: [String] { fields["identity"] ?? [] }
  /// The file key that the vector's file was sealed under, which the vector writes in hex.
  var fileKey: [UInt8] {
    let hex = value("file key") ?? ""
    return stride(from: 0, to: hex.count - 1, by: 2).map { UInt8(hex.dropFirst($0).prefix(2), radix: 16)! }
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

  /// Every vector of the directory whose name begins with `prefix`, by name.
  static func all(withPrefix prefix: String = "") throws -> [AgeVector] {
    let directory = try #require(Bundle.module.resourceURL).appendingPathComponent("Vectors/age/testdata")
    let names = try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
    return try names.filter { $0.hasPrefix(prefix) }.map { try AgeVector(directory.appendingPathComponent($0)) }
  }

  /// The hex SHA-256 of `bytes`, as a vector writes the hash of its payload.
  static func hash(_ bytes: [UInt8]) -> String {
    SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
  }
}
