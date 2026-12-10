import Foundation
import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowCLI

/// Every test works in a throwaway directory that is both `HOME` and the account's home, so nothing of the user is read.
@Suite struct ConfiguredStoreTests {
  private let token = "not-a-real-token"

  /// Writes `contents` to `config.toml` in `directory`, and returns the file's path.
  @discardableResult
  private func writeConfiguration(_ contents: String, in directory: String) throws -> String {
    try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    let path = directory + "/config.toml"
    try Data(contents.utf8).write(to: URL(fileURLWithPath: path))
    return path
  }

  /// Writes `contents` to `<home>/.config/keystow/config.toml`, and returns the file's path.
  @discardableResult
  private func writeConfiguration(_ contents: String, home: URL) throws -> String {
    try writeConfiguration(contents, in: home.path + "/.config/keystow")
  }

  private func environment(_ home: URL) -> [String: String] {
    ["HOME": home.path]
  }

  private func checked(_ environment: [String: String], home: URL, store: TestStore? = nil) throws -> [String: String] {
    let check =
      try store.map { runFinding(["check", "--json"], environment: environment, home: home.path, store: $0) }
      ?? withTestStore { keeping in
        runFinding(["check", "--json"], environment: environment, home: home.path, store: keeping)
      }
    #expect(check.code == 0)
    let json = try #require(try JSONSerialization.jsonObject(with: Data(check.output.utf8)) as? [String: Any])
    return try #require(json["store"] as? [String: String])
  }

  @Test func usesTheDefaultPathWithoutAConfigurationFile() throws {
    try withTemporaryDirectory { home throws in
      let store = try checked(environment(home), home: home)
      #expect(
        store == [
          "path": home.path + "/Library/Application Support/keystow/keystow.keychain-db", "state": "absent",
        ])
    }
  }

  @Test func opensTheStoreTheConfigurationNames() throws {
    try withTemporaryDirectory { home throws in
      try withTestStore { testStore throws in
        try writeConfiguration("store = \"\(testStore.path)\"\n", home: home)
        let environment = environment(home)
        let input = FakeInput(standardInput: Array(token.utf8))
        let set = runFinding(
          ["set", "a"], environment: environment, home: home.path, store: testStore, input: input)
        #expect(set.code == 0)
        let list = runFinding(["ls"], environment: environment, home: home.path, store: testStore)
        #expect(list.output == "a\n")
        let store = try checked(environment, home: home, store: testStore)
        #expect(store == ["path": testStore.path, "state": "unlocked"])
      }
    }
  }

  @Test func expandsTheHomeDirectoryInTheConfiguredPath() throws {
    try withTemporaryDirectory { home throws in
      try writeConfiguration("store = \"~/elsewhere/keystow.keychain-db\"\n", home: home)
      let store = try checked(environment(home), home: home)
      #expect(store == ["path": home.path + "/elsewhere/keystow.keychain-db", "state": "absent"])
    }
  }

  @Test func readsTheConfigurationFromAnAbsoluteXDGConfigHome() throws {
    try withTemporaryDirectory { home throws in
      let base = home.path + "/xdg"
      try writeConfiguration("store = \"/xdg/keystow.keychain-db\"\n", in: base + "/keystow")
      try writeConfiguration("store = \"/dot-config/keystow.keychain-db\"\n", home: home)
      let store = try checked(["HOME": home.path, "XDG_CONFIG_HOME": base], home: home)
      #expect(store["path"] == "/xdg/keystow.keychain-db")
    }
  }

  @Test func ignoresARelativeXDGConfigHome() throws {
    try withTemporaryDirectory { home throws in
      try writeConfiguration("store = \"/xdg/keystow.keychain-db\"\n", in: home.path + "/relative/keystow")
      try writeConfiguration("store = \"/dot-config/keystow.keychain-db\"\n", home: home)
      let store = try checked(["HOME": home.path, "XDG_CONFIG_HOME": "relative"], home: home)
      #expect(store["path"] == "/dot-config/keystow.keychain-db")
    }
  }

  @Test(arguments: [
    ["ls"], ["ls", "--json"], ["show", "a"], ["check"], ["check", "--json"], ["open", "a"], ["get", "a"],
    ["edit", "a", "url=https://example.com"], ["mv", "a", "b"], ["rm", "a"], ["set", "a"],
  ])
  func failsACommandThatNeedsAConfigurationItCannotRead(arguments: [String]) throws {
    try withTemporaryDirectory { home throws in
      let path = try writeConfiguration("store = 1\n", home: home)
      let result = runFinding(arguments, environment: environment(home), home: home.path)
      #expect(result.code == 1)
      #expect(result.output.isEmpty)
      let prefix = "keystow: \(path): line 1: "
      #expect(result.error.hasPrefix(prefix))
      #expect(!result.error.dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
  }

  @Test(arguments: [["--help"], ["--version"], ["help"], ["help", "ls"]])
  func doesNotReadTheConfigurationForHelpOrTheVersion(arguments: [String]) throws {
    try withTemporaryDirectory { home throws in
      try writeConfiguration("store = 1\n", home: home)
      let result = runFinding(arguments, environment: environment(home), home: home.path)
      #expect(result.code == 0)
    }
  }

  @Test func refusesToRevealBeforeReadingTheConfiguration() throws {
    try withTemporaryDirectory { home throws in
      try writeConfiguration("store = 1\n", home: home)
      var environment = environment(home)
      environment["KEYSTOW_NO_REVEAL"] = "1"
      let result = runFinding(["get", "a"], environment: environment, home: home.path)
      #expect(result.code == 8)
    }
  }

  @Test func namesTheLineOfAnUnknownKey() throws {
    try withTemporaryDirectory { home throws in
      let path = try writeConfiguration("store = \"/a/keystow.keychain-db\"\n\nunknown = \"x\"\n", home: home)
      let result = runFinding(["ls"], environment: environment(home), home: home.path)
      #expect(result.code == 1)
      #expect(result.error == "keystow: \(path): line 3: a key that is not known here\n")
    }
  }
}
