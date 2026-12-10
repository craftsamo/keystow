import Foundation
import Testing

@testable import KeystowCore

/// scrypt against the vectors of RFC 7914 and at the parameters of the age format. Every input is made up.
@Suite struct ScryptTests {
  /// RFC 7914, section 12, without its fourth vector, which needs 1 GiB.
  static let vectors: [(password: String, salt: String, cost: Int, blockSize: Int, parallelization: Int, key: String)] =
    [
      (
        "", "", 16, 1, 1,
        "77d6576238657b203b19ca42c18a0497f16b4844e3074ae8dfdffa3fede21442"
          + "fcd0069ded0948f8326a753a0fc81f17e8d3e0fb2e0d3628cf35e20c38d18906"
      ),
      (
        "password", "NaCl", 1024, 8, 16,
        "fdbabe1c9d3472007856e7190d01e9fe7c6ad7cbc8237830e77376634b373162"
          + "2eaf30d92e22a3886ff109279d9830dac727afb94a83ee6d8360cbdfa2cc0640"
      ),
      (
        "pleaseletmein", "SodiumChloride", 16384, 8, 1,
        "7023bdcb3afd7348461c06cd81fd38ebfda8fbba904f8e3ea9b543f6545da1f2"
          + "d5432955613f0fcf62d49705242a9af9e61e85dc0d651e40dfcf017b45575887"
      ),
    ]

  private func derive(
    _ password: String = "not-a-real-passphrase", salt: String = "salt", cost: Int = 16
  ) throws -> [UInt8] {
    try Scrypt.deriveKey(
      password: Array(password.utf8), salt: Array(salt.utf8), cost: cost, blockSize: 8, parallelization: 1, length: 32)
  }

  @Test(arguments: vectors)
  func matchesRFC7914(
    vector: (password: String, salt: String, cost: Int, blockSize: Int, parallelization: Int, key: String)
  ) throws {
    let key = try Scrypt.deriveKey(
      password: Array(vector.password.utf8), salt: Array(vector.salt.utf8), cost: vector.cost,
      blockSize: vector.blockSize, parallelization: vector.parallelization, length: 64)
    #expect(key.map { String(format: "%02x", $0) }.joined() == vector.key)
  }

  @Test func derives32BytesAtTheParametersOfTheAgeFormat() throws {
    let key = try derive()
    #expect(key.count == 32)
    #expect(try derive() == key)
  }

  @Test func differsWhenThePasswordTheSaltOrTheCostDiffers() throws {
    let key = try derive()
    #expect(try derive("not-another-passphrase") != key)
    #expect(try derive(salt: "pepper") != key)
    #expect(try derive(cost: 32) != key)
  }
}
