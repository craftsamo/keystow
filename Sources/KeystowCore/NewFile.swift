import Foundation

/// A file that must be new, private and whole, as a backup is (decision 0005): it never takes the place of what
/// stands at its name, it has mode 0600 from its first byte, and it has its name only once all of it is written.
public enum NewFile {
  /// The mode of the file.
  private static let mode: mode_t = 0o600

  /// How a file is created: for writing, failing where anything stands, a symbolic link included, and never through
  /// a link.
  private static let creationFlags = O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC

  /// The ends of the temporary file's name, which is no name that a backup would be given.
  private static let temporaryPrefix = "."
  private static let temporarySuffix = ".tmp"

  /// The one reason this file gives for a file that cannot be written.
  private static let notWritten = "the file cannot be written"

  /// Whether anything stands at `path`: a file, a directory or a symbolic link, wherever the link points.
  public static func isTaken(_ path: String) -> Bool {
    var status = stat()
    return lstat(path, &status) == 0
  }

  /// Writes `bytes` to a new file at `path`, an absolute path. They go to a temporary file beside it, created with
  /// mode 0600. Then the name is claimed by a creation that fails where anything stands, a symbolic link included,
  /// and the finished file is renamed onto it. Throws `KeystowError.fileExists` when the name is taken, and
  /// `KeystowError.ownFileFailed` when the file cannot be written; neither leaves the temporary file behind.
  public static func write(_ bytes: [UInt8], to path: String) throws {
    let failure = KeystowError.ownFileFailed(path: path, reason: notWritten)
    let temporary = temporaryPath(beside: path)
    guard writeTemporary(bytes, at: temporary) else { throw failure }

    let claim = open(path, creationFlags, mode)
    guard claim >= 0 else {
      let taken = errno == EEXIST
      unlink(temporary)
      throw taken ? KeystowError.fileExists(path: path) : failure
    }
    defer { close(claim) }

    // Only what this call created is removed again: by the time rename fails, the name may hold another file.
    var claimed = stat()
    guard fstat(claim, &claimed) == 0, rename(temporary, path) == 0 else {
      unlink(temporary)
      if stands(claimed, at: path) { unlink(path) }
      throw failure
    }
  }

  /// The name of the temporary file for `path`: in the same directory, so that `rename` stays on one file system.
  private static func temporaryPath(beside path: String) -> String {
    let name = "\(temporaryPrefix)\((path as NSString).lastPathComponent).\(UUID().uuidString)\(temporarySuffix)"
    return ((path as NSString).deletingLastPathComponent as NSString).appendingPathComponent(name)
  }

  /// Creates the temporary file and writes all of `bytes` to disk. Where it fails after creating it, the file is
  /// removed.
  private static func writeTemporary(_ bytes: [UInt8], at temporary: String) -> Bool {
    let descriptor = open(temporary, creationFlags, mode)
    guard descriptor >= 0 else { return false }
    let written = writeAll(descriptor, bytes) && fsync(descriptor) == 0
    let closed = close(descriptor) == 0
    guard written, closed else {
      unlink(temporary)
      return false
    }
    return true
  }

  /// Whether the file at `path` is the one that `status` describes: it has the same device and inode.
  private static func stands(_ status: stat, at path: String) -> Bool {
    var current = stat()
    return lstat(path, &current) == 0 && current.st_dev == status.st_dev && current.st_ino == status.st_ino
  }

  /// Writes every byte of `bytes` to `descriptor`, going on after a call that a signal interrupted.
  private static func writeAll(_ descriptor: Int32, _ bytes: [UInt8]) -> Bool {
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
