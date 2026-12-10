/// Text from a file, or the name of one, written so that it cannot change how a terminal shows the line it is printed
/// on.
public enum DisplayText {
  /// `text` between double quotes, with `"` and `\` each after a backslash, and every control character, line or
  /// paragraph separator and character that changes the direction of text written as `\u{…}` with its scalar value
  /// in uppercase hex.
  public static func quoted(_ text: String) -> String {
    var result = "\""
    for scalar in text.unicodeScalars {
      switch scalar {
      case "\"", "\\":
        result += "\\" + String(scalar)
      case _ where isRefusedInText(scalar):
        result += escape(scalar)
      default:
        result.unicodeScalars.append(scalar)
      }
    }
    return result + "\""
  }

  /// `text` with the same characters written as `\u{…}` and nothing else changed. It is for a path that a message
  /// names: a directory in a repository that other people wrote may be named anything.
  public static func escaped(_ text: String) -> String {
    guard text.unicodeScalars.contains(where: isRefusedInText) else { return text }
    var result = ""
    for scalar in text.unicodeScalars {
      if isRefusedInText(scalar) { result += escape(scalar) } else { result.unicodeScalars.append(scalar) }
    }
    return result
  }

  /// `scalar` written as `\u{…}`, with its value in uppercase hex.
  private static func escape(_ scalar: Unicode.Scalar) -> String {
    "\\u{" + String(scalar.value, radix: 16, uppercase: true) + "}"
  }
}
