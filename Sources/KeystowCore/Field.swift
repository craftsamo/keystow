import Foundation

/// The fields that keystow acts on and checks (decision 0002).
public enum WellKnownField: String, CaseIterable, Sendable {
  case description, type, url, account, expires
}

/// A field's name: a well-known field, or a free-form name of letters, digits, `_` and `-` that starts with a letter.
///
/// `value` and `exposure` are refused, as is a free-form name that differs from one of them or from a well-known
/// field only in case (decision 0003).
public struct FieldKey: Hashable, Comparable, Sendable, CustomStringConvertible {
  /// The name as written.
  public let rawValue: String

  /// The names no field may take, in any case.
  static let reserved: Set<String> = ["value", "exposure"]

  public init(_ string: String) throws {
    if WellKnownField(rawValue: string) != nil {
      rawValue = string
      return
    }
    let lowered = string.lowercased()
    if Self.reserved.contains(lowered) {
      throw KeystowError.invalidFieldName(reason: "may not be value or exposure, in any case")
    }
    if WellKnownField(rawValue: lowered) != nil {
      throw KeystowError.invalidFieldName(reason: "of a well-known field is written in lowercase")
    }
    guard Self.isFreeForm(string) else {
      throw KeystowError.invalidFieldName(reason: "is letters, digits, '_' and '-', and starts with a letter")
    }
    rawValue = string
  }

  /// The key of a well-known field.
  public init(_ field: WellKnownField) {
    rawValue = field.rawValue
  }

  public var description: String { rawValue }

  /// The well-known field this key names, if any.
  public var wellKnown: WellKnownField? { WellKnownField(rawValue: rawValue) }

  public static func < (lhs: FieldKey, rhs: FieldKey) -> Bool {
    lhs.rawValue.utf8.lexicographicallyPrecedes(rhs.rawValue.utf8)
  }

  private static func isFreeForm(_ string: String) -> Bool {
    guard let first = string.utf8.first, first.isASCIILetter else { return false }
    return string.utf8.allSatisfy {
      $0.isASCIILetter || $0.isASCIIDigit || $0 == UInt8(ascii: "_") || $0 == UInt8(ascii: "-")
    }
  }
}

/// What a field holds: text, or a reference to another item.
public enum FieldValue: Hashable, Sendable {
  case text(String)
  case reference(ItemName)
}

/// Checks the rules a field's contents follow (decision 0003): text is one line with no control characters, line or
/// paragraph separators, or characters that change the direction of text, and each well-known field holds what
/// decision 0002 says.
public func validateField(_ key: FieldKey, _ value: FieldValue) throws {
  func refuse(_ reason: String) -> KeystowError { .invalidField(key: key.rawValue, reason: reason) }
  guard case .text(let text) = value else {
    switch key.wellKnown {
    case nil, .account?: return
    case .some: throw refuse("holds text, not a reference")
    }
  }
  guard !text.isEmpty else { throw refuse("is empty") }
  guard !text.unicodeScalars.contains(where: isRefusedInText) else {
    throw refuse("holds one line, with no control, separator or text-direction characters")
  }
  switch key.wellKnown {
  case .type?:
    guard ItemType(rawValue: text) != nil else {
      throw refuse("is one of " + ItemType.allCases.map(\.rawValue).joined(separator: ", "))
    }
  case .url?:
    guard let url = URLComponents(string: text), ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
      !(url.host ?? "").isEmpty
    else { throw refuse("is an absolute https: or http: URL") }
  case .expires?:
    guard isCalendarDate(text) else { throw refuse("is a date written YYYY-MM-DD") }
  case .description?, .account?, nil:
    break
  }
}

/// The characters that change the direction of text, which could make a listing read as something it is not.
private let textDirectionControls: Set<UInt32> = [
  0x061C, 0x200E, 0x200F, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E, 0x2066, 0x2067, 0x2068, 0x2069,
]

/// Whether field text refuses `scalar`: a control character, a line or paragraph separator, or a character that
/// changes the direction of text.
private func isRefusedInText(_ scalar: Unicode.Scalar) -> Bool {
  switch scalar.properties.generalCategory {
  case .control, .lineSeparator, .paragraphSeparator: true
  default: textDirectionControls.contains(scalar.value)
  }
}

/// Whether `text` is a real date written `YYYY-MM-DD`.
func isCalendarDate(_ text: String) -> Bool {
  let parts = text.split(separator: "-", omittingEmptySubsequences: false)
  guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
    parts.allSatisfy({ $0.utf8.allSatisfy(\.isASCIIDigit) }),
    let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2])
  else { return false }
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = TimeZone(identifier: "UTC")!
  return DateComponents(calendar: calendar, year: year, month: month, day: day).isValidDate
}

extension UInt8 {
  var isASCIILetter: Bool {
    (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(self) || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(self)
  }
  var isASCIIDigit: Bool { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(self) }
}
