import Foundation

/// Reads the small files that keystow takes whole: its configuration, a declaration, a record.
public enum FileContents {
  /// The largest file keystow reads, in bytes. A configuration or a declaration is a few hundred bytes; a file
  /// beyond this is refused instead of read into memory.
  public static let maximumSize = 1 << 20

  /// How many bytes one `read` call asks for.
  private static let chunkSize = 1 << 16

  // Every reason this file gives. Each is a fixed phrase: none takes anything from the file's text.
  private static let notOpened = "the file cannot be opened"
  private static let notRead = "the file cannot be read"
  private static let notRegular = "this is not a regular file"

  /// The bytes of the file at `path`, or nil when there is no file there. Throws ``KeystowError/unreadableFile``
  /// when something is there that cannot be read, or that is larger than `maximumSize`, which is ``maximumSize`` unless
  /// a caller that reads larger files, such as `restore`, gives its own limit. A link at `path` is followed unless
  /// `followsLinks` is false, when it is a file that cannot be opened.
  public static func read(
    _ path: String, maximumSize: Int = FileContents.maximumSize, followsLinks: Bool = true
  ) throws -> [UInt8]? {
    // `O_NONBLOCK` keeps `open` from waiting on a FIFO that stands where a file belongs, as a repository that other
    // people wrote may hold one. It changes nothing for a regular file, the only kind that is read.
    let descriptor = open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | (followsLinks ? 0 : O_NOFOLLOW))
    guard descriptor >= 0 else {
      if errno == ENOENT || errno == ENOTDIR { return nil }
      throw refusal(path, notOpened)
    }
    defer { close(descriptor) }

    var status = stat()
    guard fstat(descriptor, &status) == 0 else { throw refusal(path, notRead) }
    guard status.st_mode & S_IFMT == S_IFREG else { throw refusal(path, notRegular) }
    guard status.st_size <= maximumSize else { throw tooLarge(path, maximumSize) }

    var contents: [UInt8] = []
    var chunk = [UInt8](repeating: 0, count: chunkSize)
    while true {
      let count = chunk.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
      if count < 0 {
        if errno == EINTR { continue }
        throw refusal(path, notRead)
      }
      if count == 0 { return contents }
      contents.append(contentsOf: chunk[..<count])
      // The file may have grown since `fstat`.
      guard contents.count <= maximumSize else { throw tooLarge(path, maximumSize) }
    }
  }

  private static func tooLarge(_ path: String, _ limit: Int) -> KeystowError {
    refusal(path, "the file is larger than \(limit) bytes")
  }

  private static func refusal(_ path: String, _ reason: String) -> KeystowError {
    .unreadableFile(path: path, line: nil, reason: reason)
  }
}
