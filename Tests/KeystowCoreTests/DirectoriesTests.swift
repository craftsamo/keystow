import KeystowTestSupport
import Testing

@testable import KeystowCore

@Suite struct DirectoriesTests {
  /// Directories found through `environment`, with the account's home directory as given and a count of the asks.
  private func directories(_ environment: [String: String], account: String = "/Users/account") -> (Directories, Int) {
    var asked = 0
    let found = Directories(environment: Environment(environment)) {
      asked += 1
      return account
    }
    return (found, asked)
  }

  @Test func defaultsUnderHome() {
    let (found, _) = directories(["HOME": "/Users/me"])
    #expect(found.home == "/Users/me")
    #expect(found.configuration == "/Users/me/.config/keystow")
    #expect(found.data == "/Users/me/.local/share/keystow")
  }

  @Test func usesAbsoluteXDGValues() {
    let (found, _) = directories(["HOME": "/Users/me", "XDG_CONFIG_HOME": "/c", "XDG_DATA_HOME": "/d"])
    #expect(found.configuration == "/c/keystow")
    #expect(found.data == "/d/keystow")
    #expect(found.home == "/Users/me")
  }

  @Test(arguments: ["", "relative/dir", "~/dir", "."])
  func ignoresEmptyAndRelativeXDGValues(_ value: String) {
    let (found, _) = directories(["HOME": "/Users/me", "XDG_CONFIG_HOME": value, "XDG_DATA_HOME": value])
    #expect(found.configuration == "/Users/me/.config/keystow")
    #expect(found.data == "/Users/me/.local/share/keystow")
  }

  @Test(arguments: [nil, "", "relative", "~"] as [String?])
  func asksTheAccountWhenHomeIsNoAbsolutePath(_ value: String?) {
    let (found, asked) = directories(value.map { ["HOME": $0] } ?? [:])
    #expect(found.home == "/Users/account")
    #expect(found.configuration == "/Users/account/.config/keystow")
    #expect(asked == 1)
  }

  @Test func doesNotAskTheAccountWhenHomeIsAbsolute() {
    let (found, asked) = directories(["HOME": "/Users/me", "XDG_CONFIG_HOME": "/c", "XDG_DATA_HOME": "/d"])
    #expect(found.home == "/Users/me")
    #expect(asked == 0)
  }

  @Test func dropsFinalSlashes() {
    let (found, _) = directories(["HOME": "/Users/me//", "XDG_CONFIG_HOME": "/c/", "XDG_DATA_HOME": "/d///"])
    #expect(found.home == "/Users/me")
    #expect(found.configuration == "/c/keystow")
    #expect(found.data == "/d/keystow")
    #expect(found.defaultStorePath == "/Users/me/Library/Application Support/keystow/keystow.keychain-db")
  }

  @Test func joinsWithoutDoublingTheRoot() {
    let (found, _) = directories(["HOME": "/"])
    #expect(found.configuration == "/.config/keystow")
    #expect(found.data == "/.local/share/keystow")
    #expect(found.expanding("~/x") == "/x")
    let (moved, _) = directories(["HOME": "/Users/me", "XDG_CONFIG_HOME": "/", "XDG_DATA_HOME": "//"])
    #expect(moved.configuration == "/keystow")
    #expect(moved.data == "/keystow")
  }

  @Test func derivesItsPaths() {
    let (found, _) = directories(["HOME": "/Users/me", "XDG_CONFIG_HOME": "/c", "XDG_DATA_HOME": "/d"])
    #expect(found.configurationFile == "/c/keystow/config.toml")
    #expect(found.shims == "/d/keystow/shims")
    #expect(found.allowed == "/d/keystow/allowed")
    #expect(found.defaultStorePath == "/Users/me/Library/Application Support/keystow/keystow.keychain-db")
  }

  @Test(arguments: [
    ("~/a b", "/Users/me/a b"), ("/abs", "/abs"), ("/abs/~/x", "/abs/~/x"), ("~/.config/x", "/Users/me/.config/x"),
  ])
  func expandsAbsoluteAndHomePaths(_ path: String, _ expected: String) {
    let (found, _) = directories(["HOME": "/Users/me"])
    #expect(found.expanding(path) == expected)
  }

  @Test(arguments: ["~", "~other/x", "rel", "", "./x", "a/~/b"])
  func refusesOtherPaths(_ path: String) {
    let (found, _) = directories(["HOME": "/Users/me"])
    #expect(found.expanding(path) == nil)
  }
}
