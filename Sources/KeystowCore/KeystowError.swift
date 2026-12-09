import Security

/// What can go wrong, each case with the exit code that decision 0003 gives it.
///
/// No message holds a value. A name, folder or field name that breaks the rules is not repeated either, since a value
/// passed by mistake where one of them belongs would otherwise be printed.
public enum KeystowError: Error, Equatable, Sendable {
  /// A name that breaks the rules of decision 0002.
  case invalidName
  /// A folder that breaks the rules: a name, ending in `/`.
  case invalidFolder
  /// A field name that breaks the rules; it is not repeated.
  case invalidFieldName(reason: String)
  /// A field's contents that break the rules, under a valid field name.
  case invalidField(key: String, reason: String)
  /// The item does not exist.
  case notFound(ItemName)
  /// The item exists already.
  case alreadyExists(ItemName)
  /// A value that is empty, holds a NUL character or is not UTF-8.
  case valueRefused(reason: String)
  /// The store cannot be opened, unlocked or created.
  case storeUnavailable(reason: String)
  /// The item's document is in a format this version cannot read.
  case unreadable(ItemName)
  /// A Keychain call failed in a way keystow does not expect.
  case keychain(operation: String, status: OSStatus)
  /// A write that did not read back as written.
  case notVerified(ItemName)

  /// The exit code of decision 0003.
  public var exitCode: Int32 {
    switch self {
    case .invalidName, .invalidFolder, .invalidFieldName, .invalidField: 2
    case .notFound: 4
    case .alreadyExists: 5
    case .valueRefused: 6
    case .storeUnavailable, .unreadable: 7
    case .keychain, .notVerified: 1
    }
  }

  /// The message for standard error.
  public var message: String {
    switch self {
    case .invalidName:
      "a name is parts separated by /, each made of letters, digits, '.', '_' and '-'"
    case .invalidFolder:
      "a folder is a name that ends in /"
    case .invalidFieldName(let reason):
      "a field name \(reason)"
    case .invalidField(let key, let reason):
      "field \(key): \(reason)"
    case .notFound(let name):
      "\(name): no such item"
    case .alreadyExists(let name):
      "\(name): the item exists already"
    case .valueRefused(let reason):
      "the value \(reason)"
    case .storeUnavailable(let reason):
      "the store is unavailable: \(reason)"
    case .unreadable(let name):
      "\(name): the item is in a format this version of keystow cannot read"
    case .keychain(let operation, let status):
      "\(operation) failed: \(Self.describe(status))"
    case .notVerified(let name):
      "\(name): the item did not read back as written"
    }
  }

  /// A Keychain status with Apple's message for it.
  static func describe(_ status: OSStatus) -> String {
    let message = SecCopyErrorMessageString(status, nil) as String? ?? "unknown error"
    return "\(status) \(message)"
  }
}
