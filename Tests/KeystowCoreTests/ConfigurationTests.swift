import Foundation
import KeystowTestSupport
import Testing

@testable import KeystowCore

@Suite struct ConfigurationTests {
  private let path = "/config/config.toml"
  private let directories = Directories(
    environment: Environment(["HOME": "/Users/me"]), accountHome: { "/Users/account" })

  private func parse(_ text: String) throws -> Configuration {
    try Configuration.parse(Array(text.utf8), file: path, directories: directories)
  }

  /// The line and reason that reading `text` is refused with, if it is.
  private func refusal(_ text: String) -> (line: Int?, reason: String)? {
    do {
      _ = try parse(text)
      return nil
    } catch KeystowError.unreadableFile(let file, let line, let reason) {
      #expect(file == path)
      return (line, reason)
    } catch {
      Issue.record("not an unreadable file: \(error)")
      return nil
    }
  }

  /// A configuration directory under `directory`, and the directories that find it there.
  private func directories(in directory: URL) -> Directories {
    Directories(
      environment: Environment(["HOME": directory.path, "XDG_CONFIG_HOME": directory.path]), accountHome: { "/" })
  }

  @Test func readsAnExample() throws {
    let text = """
      store = "~/Library/Application Support/keystow/keystow.keychain-db"

      [commands.terraform]
      folders = ["acme/aws/"]

      [commands.gh]
      repository = false

      [commands.gh.secrets]
      GH_TOKEN = "github/TOKEN"
      """
    let expected = Configuration(
      store: "/Users/me/Library/Application Support/keystow/keystow.keychain-db",
      commands: [
        "terraform": CommandEntry(declaration: Declaration(base: Mappings(folders: [try Folder("acme/aws/")]))),
        "gh": CommandEntry(
          takesRepository: false,
          declaration: Declaration(base: Mappings(secrets: ["GH_TOKEN": try ItemName("github/TOKEN")]))),
      ])
    #expect(try parse(text) == expected)
  }

  @Test func readsAnEmptyFileAsAnEmptyConfiguration() throws {
    #expect(try parse("") == Configuration())
    #expect(try parse("[commands.gh]").commands == ["gh": CommandEntry()])
  }

  @Test func keepsAnAbsoluteStore() throws {
    #expect(try parse("store = \"/volume/store.keychain-db\"").store == "/volume/store.keychain-db")
  }

  @Test(arguments: [
    ("store = \"relative/store\"", 1), ("\nstore = \"~\"", 2), ("store = \"\"", 1), ("store = \"~other/x\"", 1),
    ("store = true", 1), ("store = [\"/a\"]", 1), ("commands = \"gh\"", 1), ("\n\nother = \"x\"", 3),
    ("[commands.gh]\nrepository = \"no\"", 2), ("[commands.gh]\nrepository = [\"no\"]", 2),
    ("[commands.gh]\nrepositry = false", 2), ("[commands]\ngh = true", 2), ("[commands]\ngh = \"x\"", 2),
    ("[commands.\"keystow\"]", 1), ("[commands.\".\"]", 1), ("[commands.'..']", 1), ("[commands.\"a/b\"]", 1),
    ("[commands.\"\"]", 1), ("[commands.\"a\\u0000b\"]", 1), ("[commands.gh]\n[commands.\"/\"]", 2),
    ("[commands.gh.secrets]\nA = \"a b\"", 2), ("[commands.gh.settings]\nKEYSTOW_A = \"a\"", 2),
    ("[commands.gh]\nfolders = [\"acme\"]", 2), ("[commands.gh.variants.a b]", 1),
    ("[commands.gh]\nrequired = \"A\"", 2),
    ("a = ", 1), ("[commands.gh]\n[commands.gh]", 2),
  ])
  func refusesAtItsLine(_ text: String, _ line: Int) {
    #expect(refusal(text)?.line == line)
  }

  @Test func neverRepeatsTheFilesText() {
    let marker = "not-a-real-token"
    for text in ["\(marker) = 1", "[commands.\"\(marker)/\"]", "store = \"\(marker)\"", "[commands.a]\n\(marker) = 1"] {
      guard let found = refusal(text) else {
        Issue.record("not refused")
        continue
      }
      #expect(!found.reason.contains(marker))
    }
  }

  @Test(arguments: ["gh", "terraform", "a b", ".hidden", "...", "keystow2", "Keystow", "é"])
  func acceptsCommandNames(_ name: String) {
    #expect(Configuration.isCommandName(name))
  }

  @Test(arguments: ["", "keystow", ".", "..", "a/b", "/", "a\u{0}b"])
  func refusesCommandNames(_ name: String) {
    #expect(!Configuration.isCommandName(name))
  }

  @Test func readsTheFileOfItsDirectories() throws {
    try withTemporaryDirectory { directory in
      let found = directories(in: directory)
      try FileManager.default.createDirectory(atPath: found.configuration, withIntermediateDirectories: true)
      try Data("store = \"~/store\"\n[commands.gh]".utf8).write(to: URL(fileURLWithPath: found.configurationFile))
      let configuration = try Configuration.read(found)
      #expect(configuration.store == directory.path + "/store")
      #expect(configuration.commands == ["gh": CommandEntry()])
    }
  }

  @Test func readsAMissingFileAsAnEmptyConfiguration() throws {
    try withTemporaryDirectory { directory in
      let configuration = try Configuration.read(directories(in: directory))
      #expect(configuration == Configuration())
    }
  }

  @Test func refusesADirectoryWhereTheFileShouldBe() throws {
    try withTemporaryDirectory { directory in
      let found = directories(in: directory)
      try FileManager.default.createDirectory(atPath: found.configurationFile, withIntermediateDirectories: true)
      let expected = KeystowError.unreadableFile(
        path: found.configurationFile, line: nil, reason: "this is not a regular file")
      #expect(throws: expected) { try Configuration.read(found) }
    }
  }

  @Test func refusesAFileLargerThanTheLimit() throws {
    try withTemporaryDirectory { directory in
      let found = directories(in: directory)
      try FileManager.default.createDirectory(atPath: found.configuration, withIntermediateDirectories: true)
      let url = URL(fileURLWithPath: found.configurationFile)
      try Data(repeating: UInt8(ascii: "#"), count: FileContents.maximumSize + 1).write(to: url)
      do {
        _ = try Configuration.read(found)
        Issue.record("read a file beyond the limit")
      } catch KeystowError.unreadableFile(let file, let line, _) {
        #expect(file == found.configurationFile)
        #expect(line == nil)
      }
      try Data(repeating: UInt8(ascii: "#"), count: FileContents.maximumSize).write(to: url)
      #expect(try Configuration.read(found) == Configuration())
    }
  }
}

@Suite struct FileContentsTests {
  @Test func readsAFile() throws {
    try withTemporaryDirectory { directory in
      let url = directory.appendingPathComponent("file")
      try Data("a = 1\n".utf8).write(to: url)
      #expect(try FileContents.read(url.path) == Array("a = 1\n".utf8))
      try Data().write(to: url)
      #expect(try FileContents.read(url.path) == [])
    }
  }

  @Test func findsNoFileWhereNothingIsOrWhereAFileStandsInTheWay() throws {
    try withTemporaryDirectory { directory in
      #expect(try FileContents.read(directory.appendingPathComponent("missing").path) == nil)
      let file = directory.appendingPathComponent("file")
      try Data("x".utf8).write(to: file)
      #expect(try FileContents.read(file.path + "/inside") == nil)
    }
  }

  @Test func readsThroughALinkByDefault() throws {
    try withTemporaryDirectory { directory in
      let file = directory.appendingPathComponent("file")
      let link = directory.appendingPathComponent("link").path
      try Data("a = 1\n".utf8).write(to: file)
      try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: file.path)
      #expect(try FileContents.read(link) == Array("a = 1\n".utf8))
      #expect(try FileContents.read(link, followsLinks: true) == Array("a = 1\n".utf8))
    }
  }

  @Test func refusesALinkWhenAskedNotToFollowIt() throws {
    try withTemporaryDirectory { directory throws in
      let file = directory.appendingPathComponent("file")
      try Data("a = 1\n".utf8).write(to: file)
      let expected = { (path: String) in
        KeystowError.unreadableFile(path: path, line: nil, reason: "the file cannot be opened")
      }
      for target in [file.path, directory.path + "/missing"] {
        let link = directory.path + "/link"
        try? FileManager.default.removeItem(atPath: link)
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: target)
        #expect(throws: expected(link)) { try FileContents.read(link, followsLinks: false) }
      }
      #expect(try FileContents.read(file.path, followsLinks: false) == Array("a = 1\n".utf8))
    }
  }

  @Test func refusesAFIFOWithoutWaitingForAWriter() throws {
    try withTemporaryDirectory { directory throws in
      let path = directory.appendingPathComponent("pipe").path
      #expect(mkfifo(path, 0o600) == 0)
      let expected = KeystowError.unreadableFile(path: path, line: nil, reason: "this is not a regular file")
      #expect(throws: expected) { try FileContents.read(path) }
    }
  }
}
