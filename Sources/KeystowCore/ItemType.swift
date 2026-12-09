/// What kind of secret an item holds (decision 0002).
public enum ItemType: String, CaseIterable, Sendable {
  case apiKey = "api-key"
  case token
  case password
  case connection
  case privateKey = "private-key"
  case mnemonicPhrase = "mnemonic-phrase"
  case identifier
}

/// Who may reach an item's value (decision 0002).
public enum Exposure: String, CaseIterable, Sendable {
  /// A launch may receive the item.
  case inject
  /// Only an explicit read, or a run that names the item, reaches it.
  case explicit
  /// The item is behind Touch ID.
  case protected

  /// The exposure a new item gets when none is given: `explicit` for a private key or a mnemonic phrase, `inject`
  /// for any other type or none.
  public static func `default`(for type: ItemType?) -> Exposure {
    switch type {
    case .privateKey?, .mnemonicPhrase?: .explicit
    default: .inject
    }
  }
}

/// An item's value: UTF-8 text with no NUL character, possibly over several lines. It never shows itself when printed,
/// dumped or reflected.
public struct SecretValue: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible,
  CustomReflectable
{
  /// The value's bytes.
  public let data: [UInt8]

  /// Checks `data`: not empty, no NUL character, valid UTF-8.
  public init(_ data: [UInt8]) throws {
    guard !data.isEmpty else { throw KeystowError.valueRefused(reason: "is empty") }
    guard !data.contains(0) else { throw KeystowError.valueRefused(reason: "holds a NUL character") }
    guard String(validating: data, as: UTF8.self) != nil else {
      throw KeystowError.valueRefused(reason: "is not UTF-8")
    }
    self.data = data
  }

  public var description: String { "<value>" }
  public var debugDescription: String { "<value>" }
  public var customMirror: Mirror { Mirror(self, children: [:]) }
}
