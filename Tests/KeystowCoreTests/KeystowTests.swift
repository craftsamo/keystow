import Foundation
import Testing

@testable import KeystowCore

/// `Keystow.version`: that it is the version of the embedded `version.json`, a version as the releases number them,
/// and the one that `package.json` has, since a release sets both in one commit.
@Suite struct KeystowTests {
  /// The root of the repository, three directories above this file.
  private static let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

  @Test func theVersionIsMajorMinorAndPatch() {
    let parts = Keystow.version.split(separator: ".", omittingEmptySubsequences: false)
    #expect(parts.count == 3)
    #expect(
      parts.allSatisfy { !$0.isEmpty && $0.utf8.allSatisfy { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) } })
  }

  @Test func theVersionIsTheOneOfTheEmbeddedFile() throws {
    let file = try Data(contentsOf: Self.root.appendingPathComponent("Sources/KeystowCore/version.json"))
    #expect(Keystow.version(in: Array(file)) == Keystow.version)
  }

  @Test func theVersionIsTheOneOfThePackageFile() throws {
    let file = try Data(contentsOf: Self.root.appendingPathComponent("package.json"))
    #expect(Keystow.version(in: Array(file)) == Keystow.version)
  }

  @Test(arguments: [
    "", "{", "[]", "{}", "{\"version\": 1}", "{\"name\": \"keystow\"}", "{\"package\": {\"version\": \"1.2.3\"}}",
  ])
  func aDocumentWithoutAVersionHasNone(document: String) {
    #expect(Keystow.version(in: Array(document.utf8)) == nil)
  }

  @Test func readsTheTopLevelVersionOfADocument() {
    #expect(Keystow.version(in: Array("{\n  \"version\": \"1.2.3\"\n}\n".utf8)) == "1.2.3")
  }
}
