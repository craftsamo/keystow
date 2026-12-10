import Foundation
import KeystowTestSupport
import Testing

@testable import KeystowCore

/// `NewFile`: the bytes arrive, the mode is 0600, a name that is taken is refused and left as it was, and no
/// temporary file stays behind. Every test works in a directory of its own.
@Suite struct NewFileTests {
  /// What can stand at the name that a write is refused for.
  enum Occupant: CaseIterable {
    case file, directory, linkToFile, danglingLink

    /// Puts this occupant at `path`; a link points at `target`, which holds a file only for `linkToFile`.
    func occupy(_ path: String, target: String) throws {
      let manager = FileManager.default
      switch self {
      case .file: try Data(NewFileTests.old).write(to: URL(fileURLWithPath: path))
      case .directory: try manager.createDirectory(atPath: path, withIntermediateDirectories: false)
      case .linkToFile:
        try Data(NewFileTests.old).write(to: URL(fileURLWithPath: target))
        try manager.createSymbolicLink(atPath: path, withDestinationPath: target)
      case .danglingLink: try manager.createSymbolicLink(atPath: path, withDestinationPath: target)
      }
    }

    /// Whether `path` and `target` are as `occupy` left them.
    func isAsItWas(_ path: String, target: String) -> Bool {
      let manager = FileManager.default
      switch self {
      case .file: return manager.contents(atPath: path).map([UInt8].init) == NewFileTests.old
      case .directory:
        var isDirectory: ObjCBool = false
        return manager.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
          && (try? manager.contentsOfDirectory(atPath: path))?.isEmpty == true
      case .linkToFile:
        return (try? manager.destinationOfSymbolicLink(atPath: path)) == target
          && manager.contents(atPath: target).map([UInt8].init) == NewFileTests.old
      case .danglingLink:
        return (try? manager.destinationOfSymbolicLink(atPath: path)) == target && !manager.fileExists(atPath: target)
      }
    }
  }

  /// What stands at a taken name before a write is tried.
  static let old = Array("not-a-real-backup".utf8)

  /// The names in `directory`, sorted.
  private func names(in directory: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
  }

  /// The permission bits of the file at `path`.
  private func mode(of path: String) throws -> Int {
    try #require(FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int)
  }

  @Test(arguments: [0, 7, 1 << 20])
  func writesTheBytesWithMode0600AndLeavesNothingElse(size: Int) throws {
    try withTemporaryDirectory { directory throws in
      let path = directory.appendingPathComponent("backup").path
      let bytes = (0..<size).map { UInt8(truncatingIfNeeded: $0 &* 31) }
      try NewFile.write(bytes, to: path)
      #expect(try Data(contentsOf: URL(fileURLWithPath: path)) == Data(bytes))
      #expect(try mode(of: path) == 0o600)
      #expect(try names(in: directory) == ["backup"])
    }
  }

  @Test(arguments: Occupant.allCases)
  func refusesANameThatIsTakenAndLeavesItAsItWas(occupant: Occupant) throws {
    try withTemporaryDirectory { directory throws in
      let path = directory.appendingPathComponent("backup").path
      let target = directory.appendingPathComponent("target").path
      try occupant.occupy(path, target: target)
      let before = try names(in: directory)

      #expect(NewFile.isTaken(path))
      #expect(throws: KeystowError.fileExists(path: path)) { try NewFile.write(Array("new".utf8), to: path) }
      #expect(occupant.isAsItWas(path, target: target))
      #expect(try names(in: directory) == before)
    }
  }

  @Test func failsWhereTheDirectoryDoesNotExistAndLeavesNothing() throws {
    try withTemporaryDirectory { directory throws in
      let path = directory.appendingPathComponent("missing/backup").path
      let failure = KeystowError.ownFileFailed(path: path, reason: "the file cannot be written")
      #expect(throws: failure) { try NewFile.write(Array("new".utf8), to: path) }
      #expect(try names(in: directory).isEmpty)
    }
  }

  @Test func writesInANestedDirectoryAndLeavesNoTemporaryFile() throws {
    try withTemporaryDirectory { directory throws in
      let nested = directory.appendingPathComponent("a/b", isDirectory: true)
      try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
      try NewFile.write(Array("new".utf8), to: nested.appendingPathComponent("backup").path)
      #expect(try names(in: nested) == ["backup"])
    }
  }

  @Test func countsAFreeNameAsFree() throws {
    try withTemporaryDirectory { directory throws in
      #expect(!NewFile.isTaken(directory.appendingPathComponent("backup").path))
      #expect(!NewFile.isTaken(directory.appendingPathComponent("missing/backup").path))
      #expect(NewFile.isTaken(directory.path))
    }
  }
}
