/// An item's name: a path of parts separated by `/`, such as `acme/web/DATABASE_URL` (decision 0002).
///
/// A part holds ASCII letters, digits, `.`, `_` and `-`, and case matters. A name has no `/` at either end and no
/// empty part.
public struct ItemName: Hashable, Comparable, Sendable, CustomStringConvertible {
  /// The name as written.
  public let rawValue: String

  /// Checks `string` against the rules above.
  public init(_ string: String) throws {
    guard Self.isValidPath(string) else { throw KeystowError.invalidName }
    rawValue = string
  }

  public var description: String { rawValue }

  /// Names sort by their bytes.
  public static func < (lhs: ItemName, rhs: ItemName) -> Bool {
    lhs.rawValue.utf8.lexicographicallyPrecedes(rhs.rawValue.utf8)
  }

  /// Whether `string` is parts separated by `/`, each one valid.
  static func isValidPath(_ string: String) -> Bool {
    !string.isEmpty && string.split(separator: "/", omittingEmptySubsequences: false).allSatisfy(isValidPart)
  }

  private static func isValidPart(_ part: Substring) -> Bool {
    !part.isEmpty && part.utf8.allSatisfy(isNameByte)
  }

  private static func isNameByte(_ byte: UInt8) -> Bool {
    switch byte {
    case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
      UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "."), UInt8(ascii: "_"), UInt8(ascii: "-"):
      true
    default:
      false
    }
  }
}

/// A folder: the items whose names start with its path and a `/`, at any depth. It is written as a name that ends in
/// `/`, such as `acme/web/`.
public struct Folder: Hashable, Sendable, CustomStringConvertible {
  /// The folder's path without its final `/`; empty for the folder that holds every item.
  public let path: String

  /// The folder that holds every item.
  public static let all = Folder(checkedPath: "")

  /// Checks `string`, a folder written with its final `/`. When `requiresFinalSlash` is false, as for `ls`, the final
  /// `/` may be left out.
  public init(_ string: String, requiresFinalSlash: Bool = true) throws {
    var path = string
    if path.hasSuffix("/") {
      path.removeLast()
    } else if requiresFinalSlash {
      throw KeystowError.invalidFolder
    }
    guard ItemName.isValidPath(path) else { throw KeystowError.invalidFolder }
    self.path = path
  }

  private init(checkedPath: String) {
    path = checkedPath
  }

  public var description: String { path + "/" }

  /// Whether `name` lies in this folder, at any depth.
  public func contains(_ name: ItemName) -> Bool {
    path.isEmpty || name.rawValue.hasPrefix(path + "/")
  }

  /// Whether `other` is this folder or lies inside it.
  public func contains(_ other: Folder) -> Bool {
    path.isEmpty || other.path == path || other.path.hasPrefix(path + "/")
  }

  /// The name that `name`, which must lie in this folder, takes when the folder is renamed to `destination`.
  public func rename(_ name: ItemName, to destination: Folder) throws -> ItemName {
    precondition(contains(name), "\(name) does not lie in \(self)")
    let rest = path.isEmpty ? name.rawValue : String(name.rawValue.dropFirst(path.count + 1))
    return try ItemName(destination.path.isEmpty ? rest : destination.path + "/" + rest)
  }
}
