import Foundation
import Security

/// A keychain file that a test creates in a directory of its own under the temporary directory, and deletes with that
/// directory.
///
/// Its password is random and is never kept, so nothing can unlock the file once it is locked. A keychain made outside
/// `~/Library/Keychains` stays out of the search list, and the process refuses every dialog, so a test can neither
/// reach a keychain of the user nor wait on a prompt.
public final class ThrowawayKeychain {
  /// The directory that holds the keychain file and is deleted with it.
  public let directory: URL

  /// The keychain file's path.
  public let path: String

  /// The open, unlocked keychain.
  public let keychain: SecKeychain

  /// Creates an unlocked keychain in a new directory under the temporary directory.
  public init() throws {
    SecKeychainSetUserInteractionAllowed(false)
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("keystow-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    let keychainPath = directory.appendingPathComponent("test.keychain-db").path
    var password = [UInt8](repeating: 0, count: 32)
    var status = SecRandomCopyBytes(kSecRandomDefault, password.count, &password)
    var created: SecKeychain?
    if status == errSecSuccess {
      status = password.withUnsafeBufferPointer { buffer in
        SecKeychainCreate(keychainPath, UInt32(buffer.count), buffer.baseAddress, false, nil, &created)
      }
    }
    guard status == errSecSuccess, let created else {
      try? FileManager.default.removeItem(at: directory)
      throw KeychainStatusError(status: status)
    }
    path = keychainPath
    keychain = created
  }

  /// Deletes the keychain and its directory.
  public func delete() {
    SecKeychainDelete(keychain)
    try? FileManager.default.removeItem(at: directory)
  }
}

/// Runs `body` with a new throwaway keychain, and deletes the keychain when `body` returns or throws.
public func withThrowawayKeychain<Result>(_ body: (ThrowawayKeychain) throws -> Result) throws -> Result {
  let keychain = try ThrowawayKeychain()
  defer { keychain.delete() }
  return try body(keychain)
}

/// A Keychain call that returned something other than `errSecSuccess`.
public struct KeychainStatusError: Error, CustomStringConvertible {
  /// The status the call returned.
  public let status: OSStatus

  public var description: String {
    let message = SecCopyErrorMessageString(status, nil) as String? ?? "unknown error"
    return "\(status) \(message)"
  }
}
