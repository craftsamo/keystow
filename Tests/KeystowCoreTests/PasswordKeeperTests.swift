import Foundation
import KeystowTestSupport
import Security
import Testing

@testable import KeystowCore

/// Every keeper here uses a throwaway keychain that stands in for the login keychain; none uses the login keychain.
@Suite struct PasswordKeeperTests {
  private let storePath = "/tmp/a store path with spaces/keystow.keychain-db"

  @Test func keepsAPasswordAndReadsItBack() throws {
    try withThrowawayKeychain { keychain in
      let keeper = try SecurityToolPasswordKeeper(keychainPath: keychain.path)
      let password = randomPassword()
      try keeper.keep(password, for: storePath)
      #expect(try keeper.password(for: storePath) == password)
    }
  }

  @Test func neverReplacesAKeptPassword() throws {
    try withThrowawayKeychain { keychain in
      let keeper = try SecurityToolPasswordKeeper(keychainPath: keychain.path)
      let password = randomPassword()
      try keeper.keep(password, for: storePath)
      #expect(throws: KeystowError.self) { try keeper.keep(randomPassword(), for: storePath) }
      #expect(try keeper.password(for: storePath) == password)
    }
  }

  @Test func forgetsAKeptPassword() throws {
    try withThrowawayKeychain { keychain in
      let keeper = try SecurityToolPasswordKeeper(keychainPath: keychain.path)
      try keeper.keep(randomPassword(), for: storePath)
      try keeper.forget(for: storePath)
      #expect(try keeper.password(for: storePath) == nil)
      try keeper.forget(for: storePath)
    }
  }

  @Test func refusesALockedKeychainInsteadOfAsking() throws {
    try withThrowawayKeychain { keychain in
      let keeper = try SecurityToolPasswordKeeper(keychainPath: keychain.path)
      try keeper.keep(randomPassword(), for: storePath)
      SecKeychainLock(keychain.keychain)
      do {
        _ = try keeper.password(for: storePath)
        Issue.record("a locked keychain was read")
      } catch let error as KeystowError {
        #expect(error.exitCode == 7)
      }
    }
  }

  @Test func refusesARelativeKeychainPath() {
    #expect(throws: KeystowError.self) { try SecurityToolPasswordKeeper(keychainPath: "login.keychain-db") }
  }

  @Test func findsNothingForAnotherStore() throws {
    try withThrowawayKeychain { keychain in
      let keeper = try SecurityToolPasswordKeeper(keychainPath: keychain.path)
      try keeper.keep(randomPassword(), for: storePath)
      #expect(try keeper.password(for: "/tmp/another/keystow.keychain-db") == nil)
    }
  }

  @Test(arguments: ["two words", "quote\"", ""])
  func refusesAPasswordThatIsNotLettersAndDigits(_ password: String) throws {
    try withThrowawayKeychain { keychain in
      let keeper = try SecurityToolPasswordKeeper(keychainPath: keychain.path)
      #expect(throws: KeystowError.self) { try keeper.keep(password, for: storePath) }
    }
  }

  @Test(arguments: ["/tmp/quote\"d/k.keychain-db", "/tmp/back\\slash/k.keychain-db", "/tmp/new\nline/k.keychain-db"])
  func refusesPathsThatCannotBeQuoted(_ path: String) throws {
    #expect(throws: KeystowError.self) { try SecurityToolPasswordKeeper(keychainPath: path) }
    try withThrowawayKeychain { keychain in
      let keeper = try SecurityToolPasswordKeeper(keychainPath: keychain.path)
      #expect(throws: KeystowError.self) { try keeper.keep(randomPassword(), for: path) }
    }
  }
}

/// A password of the form the store makes: random hex digits.
func randomPassword() -> String {
  (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
}
