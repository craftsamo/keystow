/// Text from a file, written so that it cannot change how a terminal shows the line it is printed on.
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
        result += "\\u{" + String(scalar.value, radix: 16, uppercase: true) + "}"
      default:
        result.unicodeScalars.append(scalar)
      }
    }
    return result + "\""
  }
}
