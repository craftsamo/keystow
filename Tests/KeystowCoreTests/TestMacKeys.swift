import CryptoKit

@testable import KeystowCore

/// Two keys of software that stand for a Mac's keys of the Secure Enclave in tests: a P-256 key and an ML-KEM-768
/// key, made anew for each test.
struct TestMacKeys {
  let curve = P256.KeyAgreement.PrivateKey()
  let lattice: MLKEM768.PrivateKey

  init() throws {
    lattice = try MLKEM768.PrivateKey.generate()
  }

  /// The public halves, which a value is sealed to.
  var publicKeys: MacPublicKeys { MacPublicKeys(curve: curve.publicKey, lattice: lattice.publicKey) }
}
