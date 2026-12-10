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

  @Test(arguments: [
    ("/repo/a b/keystow.toml", "/repo/a b/keystow.toml"),
    ("/repo/a\"b\\c", "/repo/a\"b\\c"),
    ("/re\u{1B}[2Kpo", "/re\\u{1B}[2Kpo"),
    ("/re\npo", "/re\\u{A}po"),
    ("/\u{202E}po", "/\\u{202E}po"),
    ("/café/日本", "/café/日本"),
  ])
  func escapesAPathAndChangesNothingElse(text: String, expected: String) {
    #expect(DisplayText.escaped(text) == expected)
  }

  @Test func aMessageNeverShowsAPathAsItIsWritten() {
    let path = "/re\u{1B}[2Kpo/keystow.toml"
    let messages = [
      KeystowError.unreadableFile(path: path, line: 2, reason: "a reason").message,
      KeystowError.unreadableFile(path: path, line: nil, reason: "a reason").message,
      KeystowError.ownFileFailed(path: path, reason: "a reason").message,
    ]
    for message in messages {
      #expect(!message.unicodeScalars.contains("\u{1B}"))
      #expect(message.hasPrefix("/re\\u{1B}[2Kpo/keystow.toml: "))
    }
  }
}
