import Foundation
import Security

/// Keeps the password that unlocks a store, outside the store.
public protocol StorePasswordKeeper {
  /// The password kept for the store at `storePath`, or `nil` when none is kept.
  func password(for storePath: String) throws -> String?

  /// Keeps `password` for the store at `storePath`. It refuses when a password is kept for that store already, so a
  /// kept password is never replaced.
  func keep(_ password: String, for storePath: String) throws

  /// Forgets the password kept for the store at `storePath`, if one is kept.
  func forget(for storePath: String) throws
}

/// A keeper that is made only when its store asks for a password. A launch whose store is already unlocked then never
/// looks for the login keychain.
public struct DeferredPasswordKeeper: StorePasswordKeeper {
  private let make: () throws -> any StorePasswordKeeper

  /// A keeper that calls `make` each time it is asked for something, and passes the call on to what `make` returns.
  public init(_ make: @escaping () throws -> any StorePasswordKeeper) {
    self.make = make
  }

  public func password(for storePath: String) throws -> String? {
    try make().password(for: storePath)
  }

  public func keep(_ password: String, for storePath: String) throws {
    try make().keep(password, for: storePath)
  }

  public func forget(for storePath: String) throws {
    try make().forget(for: storePath)
  }
}

/// Keeps store passwords as generic passwords in a keychain file, written and read through Apple's `security` command,
/// whose partition stays the same when keystow is rebuilt (decision 0002).
///
/// The password reaches `security` on the standard input of `security -i`, never on a command line, and comes back on
/// the standard output of `security find-generic-password -w`. A locked keychain is refused before `security` runs,
/// since `security` would ask for its password in a dialog.
public struct SecurityToolPasswordKeeper: StorePasswordKeeper, Sendable {
  /// The service of the generic passwords it keeps; the account is the store's path.
  public static let service = "keystow"

  /// The keychain that holds the passwords: the login keychain, or a throwaway one in tests.
  public let keychainPath: String

  /// A keeper for the keychain at `keychainPath`, an absolute path. A bare file name would be looked up among the
  /// user's keychains.
  public init(keychainPath: String) throws {
    guard keychainPath.hasPrefix("/"), isQuotable(keychainPath) else {
      throw KeystowError.storeUnavailable(
        reason: "the keychain path is not absolute, or holds a quote or a control character")
    }
    self.keychainPath = keychainPath
  }

  /// The keeper that uses the login keychain, which macOS keeps at `~/Library/Keychains/login.keychain-db`.
  public static func login() throws -> SecurityToolPasswordKeeper {
    let path = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Keychains/login.keychain-db").path
    guard FileManager.default.fileExists(atPath: path) else {
      throw KeystowError.storeUnavailable(reason: "the login keychain cannot be found")
    }
    return try SecurityToolPasswordKeeper(keychainPath: path)
  }

  public func password(for storePath: String) throws -> String? {
    try requireUnlocked()
    let result = try SecurityTool.run([
      "find-generic-password", "-s", Self.service, "-a", storePath, "-w", keychainPath,
    ])
    switch result.status {
    case 0:
      var output = result.output
      if output.last == UInt8(ascii: "\n") { output.removeLast() }
      return String(decoding: output, as: UTF8.self)
    case SecurityTool.itemNotFound:
      return nil
    default:
      throw KeystowError.storeUnavailable(reason: "its password cannot be read from \(keychainPath)")
    }
  }

  public func keep(_ password: String, for storePath: String) throws {
    guard !password.isEmpty, password.utf8.allSatisfy({ $0.isASCIILetter || $0.isASCIIDigit }) else {
      throw KeystowError.storeUnavailable(reason: "a store password is letters and digits")
    }
    guard isQuotable(storePath) else {
      throw KeystowError.storeUnavailable(reason: "the store path holds a quote or a control character")
    }
    try requireUnlocked()
    let command = "add-generic-password -s \(Self.service) -a \"\(storePath)\" -w \(password) \"\(keychainPath)\"\n"
    switch try SecurityTool.run(["-i"], input: command).status {
    case 0:
      return
    case SecurityTool.duplicateItem:
      throw KeystowError.storeUnavailable(reason: "a password is kept for it already in \(keychainPath)")
    default:
      throw KeystowError.storeUnavailable(reason: "its password cannot be kept in \(keychainPath)")
    }
  }

  public func forget(for storePath: String) throws {
    try requireUnlocked()
    let result = try SecurityTool.run([
      "delete-generic-password", "-s", Self.service, "-a", storePath, keychainPath,
    ])
    guard result.status == 0 || result.status == SecurityTool.itemNotFound else {
      throw KeystowError.storeUnavailable(reason: "its password cannot be removed from \(keychainPath)")
    }
  }

  /// Refuses a keychain that is locked or cannot be read, before `security` could ask for its password.
  private func requireUnlocked() throws {
    var keychain: SecKeychain?
    var state: SecKeychainStatus = 0
    guard SecKeychainOpen(keychainPath, &keychain) == errSecSuccess, let keychain,
      SecKeychainGetStatus(keychain, &state) == errSecSuccess
    else { throw KeystowError.storeUnavailable(reason: "\(keychainPath) cannot be read") }
    guard state & SecKeychainStatus(kSecUnlockStateStatus) != 0 else {
      throw KeystowError.storeUnavailable(reason: "\(keychainPath), which keeps its password, is locked")
    }
  }
}

/// Whether `path` can go between double quotes on a `security -i` command line.
func isQuotable(_ path: String) -> Bool {
  !path.isEmpty
    && !path.unicodeScalars.contains { $0 == "\"" || $0 == "\\" || $0.properties.generalCategory == .control }
}

/// Runs Apple's `security` command.
enum SecurityTool {
  /// The exit status of `security` for an item that does not exist: the low byte of `errSecItemNotFound`.
  static let itemNotFound: Int32 = 44

  /// The exit status of `security` for an item that exists already: the low byte of `errSecDuplicateItem`.
  static let duplicateItem: Int32 = 45

  struct Result {
    let status: Int32
    let output: [UInt8]
  }

  /// Runs `security` with `arguments` and, when given, `input` on its standard input. Its standard error, which
  /// holds only messages, is dropped.
  static func run(_ arguments: [String], input: String? = nil) throws -> Result {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
    process.arguments = arguments
    let output = Pipe()
    let standardInput = Pipe()
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    process.standardInput = input == nil ? FileHandle.nullDevice : standardInput
    do {
      try process.run()
    } catch {
      throw KeystowError.storeUnavailable(reason: "Apple's security command cannot be started")
    }
    if let input {
      standardInput.fileHandleForWriting.write(Data(input.utf8))
      try? standardInput.fileHandleForWriting.close()
    }
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return Result(status: process.terminationStatus, output: Array(data))
  }
}
