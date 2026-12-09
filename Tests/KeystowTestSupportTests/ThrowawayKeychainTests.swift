import Foundation
import KeystowTestSupport
import Security
import Testing

@Suite struct ThrowawayKeychainTests {
  @Test func createsTheKeychainInADirectoryOfItsOwnUnderTheTemporaryDirectory() throws {
    try withThrowawayKeychain { keychain in
      let temporary = FileManager.default.temporaryDirectory.standardizedFileURL.path
      #expect(keychain.directory.standardizedFileURL.path.hasPrefix(temporary))
      #expect(keychain.directory.lastPathComponent.hasPrefix("keystow-test-"))
      #expect(FileManager.default.fileExists(atPath: keychain.path))
    }
  }

  @Test func deletesTheKeychainAndItsDirectory() throws {
    let keychain = try ThrowawayKeychain()
    keychain.delete()
    #expect(!FileManager.default.fileExists(atPath: keychain.path))
    #expect(!FileManager.default.fileExists(atPath: keychain.directory.path))
  }

  @Test func staysOutOfTheSearchList() throws {
    try withThrowawayKeychain { keychain in
      #expect(!searchListPaths().contains(keychain.path))
    }
  }

  @Test(arguments: 0..<4) func worksInParallel(_ index: Int) throws {
    let path = try withThrowawayKeychain { keychain in keychain.path }
    #expect(!FileManager.default.fileExists(atPath: path))
  }
}

/// The paths of the keychains in the user's search list.
private func searchListPaths() -> [String] {
  var list: CFArray?
  guard SecKeychainCopySearchList(&list) == errSecSuccess, let keychains = list as? [SecKeychain] else { return [] }
  return keychains.compactMap { keychain in
    var length = UInt32(PATH_MAX)
    var buffer = [CChar](repeating: 0, count: Int(length))
    guard SecKeychainGetPath(keychain, &length, &buffer) == errSecSuccess else { return nil }
    return String(cString: buffer)
  }
}
