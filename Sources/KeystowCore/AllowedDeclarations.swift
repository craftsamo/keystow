import CryptoKit
import Foundation

/// The records of the declarations that the user has allowed (decision 0004).
///
/// A record is a file named by the SHA-256 of the declaration's path, a NUL byte and its content, so any change to
/// the file, or a move of the repository, needs another record. The path is the repository's own: its root with every
/// link resolved, and the declaration's name, whatever the file there links to. The record holds the path, so that the
/// records of repositories whose directory is gone can be removed.
public struct AllowedDeclarations: Equatable, Sendable {
  /// The mode of a record.
  private static let recordMode: mode_t = 0o600

  /// The length of a record's name: a SHA-256 as hex digits.
  private static let nameLength = 64

  /// The prefix of the temporary name a record has until it is renamed into place. It is no record's name.
  private static let temporaryPrefix = ".writing-"

  /// The ASCII bytes of the digits, and of the lowercase letters, that a hex digit is written with.
  private static let hexDigitBytes = UInt8(ascii: "0")...UInt8(ascii: "9")
  private static let hexLetterBytes = UInt8(ascii: "a")...UInt8(ascii: "f")

  /// The byte that ends the path in a record.
  private static let newline = UInt8(ascii: "\n")

  // The one reason this file gives for a record that cannot be written.
  private static let notWritten = "cannot be written"

  /// The directory that holds the records.
  public let directory: String

  /// Records kept in `directory`.
  public init(directory: String) {
    self.directory = directory
  }

  /// The name of the record for the declaration at `path`, which is its path under the repository's own path, or in a
  /// linked worktree the path it has in the main worktree, where the file need not exist, that holds `content`: the
  /// SHA-256 of the path's UTF-8 bytes, one NUL byte and the content, as 64 lowercase hex digits.
  public static func recordName(path: String, content: [UInt8]) -> String {
    var hash = SHA256()
    hash.update(data: Array(path.utf8))
    hash.update(data: [0])
    hash.update(data: content)
    return hash.finalize().map { String(format: "%02x", $0) }.joined()
  }

  /// Whether the declaration at `path` with `content` has been allowed: whether its record exists.
  public func isAllowed(path: String, content: [UInt8]) -> Bool {
    var status = stat()
    guard lstat(recordPath(path: path, content: content), &status) == 0 else { return false }
    return status.st_mode & S_IFMT == S_IFREG
  }

  /// Records the declaration at `path` with `content` as allowed.
  public func allow(path: String, content: [UInt8]) throws {
    let record = recordPath(path: path, content: content)
    let failure = KeystowError.ownFileFailed(path: record, reason: Self.notWritten)
    guard Paths.createDirectories(directory) else { throw failure }

    let temporary = "\(directory)/\(Self.temporaryPrefix)\(UUID().uuidString)"
    let descriptor = open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, Self.recordMode)
    guard descriptor >= 0 else { throw failure }
    let bytes = Array((path + "\n").utf8)
    let written = writeAll(descriptor, bytes)
    let closed = close(descriptor) == 0
    guard written, closed, rename(temporary, record) == 0 else {
      unlink(temporary)
      throw failure
    }
  }

  /// Removes the records whose directory is gone or is no directory any more, and returns the paths they held. A
  /// record outlives a declaration that is deleted for as long as its directory stays.
  @discardableResult
  public func prune() -> [String] {
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory) else { return [] }
    var removed: [String] = []
    for name in names where Self.isRecordName(name) {
      let record = "\(directory)/\(name)"
      guard let bytes = (try? FileContents.read(record)) ?? nil else { continue }
      let text = String(decoding: bytes.last == Self.newline ? bytes.dropLast() : bytes[...], as: UTF8.self)
      guard Self.isNoDirectory((text as NSString).deletingLastPathComponent) else { continue }
      if unlink(record) == 0 { removed.append(text) }
    }
    return removed.sorted()
  }

  /// Whether nothing that is a directory, or leads to one, stands at `path`. A trailing `/` makes `lstat` follow a
  /// final link and fail for a file (`ENOTDIR`) and for a link to nothing (`ENOENT`). Any other failure leaves the
  /// answer unknown, which is no.
  private static func isNoDirectory(_ path: String) -> Bool {
    var status = stat()
    let asDirectory = path.isEmpty || path.hasSuffix("/") ? path : path + "/"
    return lstat(asDirectory, &status) != 0 && (errno == ENOENT || errno == ENOTDIR)
  }

  private func recordPath(path: String, content: [UInt8]) -> String {
    "\(directory)/\(Self.recordName(path: path, content: content))"
  }

  private static func isRecordName(_ name: String) -> Bool {
    name.utf8.count == nameLength
      && name.utf8.allSatisfy { hexDigitBytes.contains($0) || hexLetterBytes.contains($0) }
  }

  private func writeAll(_ descriptor: Int32, _ bytes: [UInt8]) -> Bool {
    var offset = 0
    while offset < bytes.count {
      let count = bytes[offset...].withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
      if count < 0 {
        if errno == EINTR { continue }
        return false
      }
      offset += count
    }
    return true
  }
}
