import Foundation
import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowCLI

@Suite struct LinkTests {
  private let fm = FileManager.default

  private func shims(_ home: URL) -> String { home.path + "/.local/share/keystow/shims" }

  /// An empty executable `name` in the directory `bin` under `home`; returns the directory's path.
  @discardableResult
  private func makeExecutable(_ home: URL, in bin: String = "bin", name: String = "keystow") throws -> String {
    let directory = home.path + "/" + bin
    try fm.createDirectory(atPath: directory, withIntermediateDirectories: true)
    fm.createFile(atPath: directory + "/" + name, contents: Data(), attributes: [.posixPermissions: 0o755])
    return directory
  }

  /// Writes a configuration with an entry for each of `names`, or `text` as it is.
  private func configure(_ home: URL, _ names: [String] = [], text: String? = nil) throws {
    let directory = home.path + "/.config/keystow"
    try fm.createDirectory(atPath: directory, withIntermediateDirectories: true)
    let body = text ?? names.map { "[commands.\($0)]\n" }.joined()
    try Data(body.utf8).write(to: URL(fileURLWithPath: directory + "/config.toml"))
  }

  private func link(_ home: URL, path: String, workingDirectory: String = "/", arguments: [String] = ["link"]) -> Run {
    runFinding(
      arguments, environment: ["HOME": home.path, "PATH": path], home: home.path, workingDirectory: workingDirectory)
  }

  private func destination(_ home: URL, _ name: String) -> String? {
    try? fm.destinationOfSymbolicLink(atPath: shims(home) + "/" + name)
  }

  @Test func noKeystowInPath() throws {
    try withTemporaryDirectory { home throws in
      try configure(home, ["gh"])
      let result = link(home, path: home.path + "/nowhere")
      #expect(result.code == 1)
      #expect(result.error == "keystow: PATH finds no keystow for the links to point at\n")
      #expect(!fm.fileExists(atPath: shims(home)))
    }
  }

  @Test func linksTheEntries() throws {
    try withTemporaryDirectory { home throws in
      let bin = try makeExecutable(home)
      try configure(home, ["terraform", "gh"])
      let result = link(home, path: "\(shims(home)):\(bin)")
      #expect(result.code == 0)
      #expect(result.output.isEmpty)
      #expect(result.error == "keystow: linked gh\nkeystow: linked terraform\n")
      #expect(destination(home, "gh") == bin + "/keystow")
      #expect(destination(home, "terraform") == bin + "/keystow")
      #expect(try fm.attributesOfItem(atPath: shims(home))[.posixPermissions] as? Int == 0o700)

      let again = link(home, path: "\(shims(home)):\(bin)")
      #expect(again.code == 0 && again.error.isEmpty && again.output.isEmpty)
      #expect(destination(home, "gh") == bin + "/keystow")
    }
  }

  @Test func theTargetIsNotResolved() throws {
    try withTemporaryDirectory { home throws in
      let versioned = try makeExecutable(home, in: "versions/1")
      let bin = home.path + "/bin"
      try fm.createDirectory(atPath: bin, withIntermediateDirectories: true)
      try fm.createSymbolicLink(atPath: bin + "/keystow", withDestinationPath: versioned + "/keystow")
      try configure(home, ["gh"])
      #expect(link(home, path: bin + "/").code == 0)
      #expect(destination(home, "gh") == bin + "/keystow")
    }
  }

  @Test func removesLinksNoEntryNamesAndKeepsOtherFiles() throws {
    try withTemporaryDirectory { home throws in
      let bin = try makeExecutable(home)
      try configure(home, ["gh", "terraform"])
      #expect(link(home, path: "\(shims(home)):\(bin)").code == 0)
      fm.createFile(atPath: shims(home) + "/notes", contents: Data())
      try configure(home, ["terraform"])
      let result = link(home, path: "\(shims(home)):\(bin)")
      #expect(result.code == 0)
      #expect(result.error == "keystow: removed gh\n")
      #expect(destination(home, "terraform") != nil)
      #expect(fm.fileExists(atPath: shims(home) + "/notes"))
    }
  }

  @Test func anEmptyConfigurationRemovesEveryLink() throws {
    try withTemporaryDirectory { home throws in
      let bin = try makeExecutable(home)
      try configure(home, ["gh", "terraform"])
      #expect(link(home, path: "\(shims(home)):\(bin)").code == 0)
      try configure(home, [])
      let result = link(home, path: "\(shims(home)):\(bin)")
      #expect(result.code == 0)
      #expect(result.error == "keystow: removed gh\nkeystow: removed terraform\n")
      #expect(try fm.contentsOfDirectory(atPath: shims(home)).isEmpty)
    }
  }

  @Test func aFileInThePlaceOfALinkFailsTheRest() throws {
    try withTemporaryDirectory { home throws in
      let bin = try makeExecutable(home)
      try configure(home, ["gh", "terraform"])
      try fm.createDirectory(atPath: shims(home), withIntermediateDirectories: true)
      fm.createFile(atPath: shims(home) + "/gh", contents: Data())
      let result = link(home, path: "\(shims(home)):\(bin)")
      #expect(result.code == 1)
      #expect(result.error.contains("keystow: \(shims(home))/gh: is not a link, so gh is not wrapped\n"))
      #expect(destination(home, "terraform") == bin + "/keystow")
    }
  }

  @Test func aLinkThatPointsElsewhereIsMadeAgain() throws {
    try withTemporaryDirectory { home throws in
      let bin = try makeExecutable(home)
      try configure(home, ["gh"])
      try fm.createDirectory(atPath: shims(home), withIntermediateDirectories: true)
      try fm.createSymbolicLink(atPath: shims(home) + "/gh", withDestinationPath: "/elsewhere")
      let result = link(home, path: "\(shims(home)):\(bin)")
      #expect(result.code == 0)
      #expect(result.error == "keystow: linked gh\n")
      #expect(destination(home, "gh") == bin + "/keystow")
    }
  }

  @Test(arguments: [
    (false, true, "gh, terraform"), (true, true, "gh"), (true, false, ""),
  ])
  func warnsWhenPathDoesNotFindTheLinksFirst(shimsFirst: Bool, shimsLast: Bool, listed: String) throws {
    try withTemporaryDirectory { home throws in
      let bin = try makeExecutable(home)
      try makeExecutable(home, name: "gh")
      try configure(home, ["gh", "terraform"])
      let shims = shims(home)
      let path = !shimsFirst ? bin : shimsLast ? "\(bin):\(shims)" : "\(shims):\(bin)"
      let result = link(home, path: path)
      let warning =
        "keystow: warning: PATH does not find keystow's links first for: \(listed); put \(shims) before the other directories in PATH\n"
      #expect(result.code == 0)
      #expect(listed.isEmpty ? !result.error.contains("warning") : result.error.hasSuffix(warning))
    }
  }

  @Test func aKeystowInTheShimsIsPassedOver() throws {
    try withTemporaryDirectory { home throws in
      let bin = try makeExecutable(home)
      try fm.createDirectory(atPath: shims(home), withIntermediateDirectories: true)
      fm.createFile(atPath: shims(home) + "/keystow", contents: Data(), attributes: [.posixPermissions: 0o755])
      try configure(home, ["gh"])
      #expect(link(home, path: "\(shims(home)):\(bin)").code == 0)
      #expect(destination(home, "gh") == bin + "/keystow")
    }
  }

  @Test func aRelativePathEntryIsMadeAbsolute() throws {
    try withTemporaryDirectory { home throws in
      try makeExecutable(home)
      try configure(home, ["gh"])
      #expect(link(home, path: "bin", workingDirectory: home.path).code == 0)
      #expect(destination(home, "gh") == home.path + "/bin/keystow")
    }
  }

  @Test func aConfigurationThatCannotBeRead() throws {
    try withTemporaryDirectory { home throws in
      let bin = try makeExecutable(home)
      try configure(home, text: "store = 1\n")
      #expect(link(home, path: "\(shims(home)):\(bin)").code == 1)
      #expect(!fm.fileExists(atPath: shims(home)))
    }
  }

  @Test(arguments: [["link", "extra"], ["link", "--json"]])
  func takesNoArgumentsOrOptions(arguments: [String]) {
    #expect(run(arguments).code == 2)
  }

  @Test func aNameWithEscapeIsShownEscaped() throws {
    try withTemporaryDirectory { home throws in
      let bin = try makeExecutable(home)
      try configure(home, text: "[commands.\"a\\u001Bb\"]\n")
      let result = link(home, path: "\(shims(home)):\(bin)")
      #expect(result.code == 0)
      #expect(result.error.contains("keystow: linked a\\u{1B}b\n"))
      #expect(!result.error.unicodeScalars.contains("\u{1B}"))
    }
  }
}
