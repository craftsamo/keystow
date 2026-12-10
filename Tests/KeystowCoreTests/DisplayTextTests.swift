import Testing

@testable import KeystowCore

@Suite struct DisplayTextTests {
  @Test(arguments: [
    ("debug", "\"debug\""),
    ("", "\"\""),
    ("a\"b\\c", "\"a\\\"b\\\\c\""),
    ("\u{1B}[2K", "\"\\u{1B}[2K\""),
    ("a\nb", "\"a\\u{A}b\""),
    ("\u{202E}", "\"\\u{202E}\""),
    ("\u{2028}", "\"\\u{2028}\""),
    ("\u{7F}", "\"\\u{7F}\""),
    ("a\tb", "\"a\\u{9}b\""),
    ("café ü 日本", "\"café ü 日本\""),
  ])
  func quotes(text: String, expected: String) {
    #expect(DisplayText.quoted(text) == expected)
  }
}
