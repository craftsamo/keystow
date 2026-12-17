import Darwin
import Foundation
import KeystowCore

/// The bytes of a value that is typed or pasted, with one owner (decision 0008: "The value"). The decoder fills them for
/// a paste and hands them to a field, which copies what it needs and wipes them; a field's value is the same kind of
/// buffer, and a copy of it goes to the thread that stores the item, which wipes it when it is done.
///
/// The array that holds the bytes is never lent: it is read through `withBytes(_:)` as a pointer, and what is added is
/// copied in, so that no other reference to its storage exists and `wipe()` overwrites the storage itself. A growing
/// buffer moves to new storage, and overwrites the old one first.
///
/// The bytes cross threads, from the decoder to the loop to the thread that stores, and a lock guards every access, so
/// that a buffer may be wiped from a thread other than the one that reads it. That makes the class `Sendable` by its own
/// rule, which the compiler cannot check: `bytes` is touched only with the lock held. It prints, dumps and reflects as
/// `<value>`, and wipes what it holds when it is freed.
final class SecretBytes: @unchecked Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible,
  CustomReflectable
{
  /// The least room that the first byte reserves, so that a short value is not moved over and over as it grows.
  private static let minimumCapacity = 256

  private let lock = NSLock()
  private var bytes: [UInt8] = []

  init() {}

  /// A buffer that holds a copy of `bytes`.
  init(copying bytes: some Collection<UInt8>) {
    append(contentsOf: bytes)
  }

  deinit {
    wipe()
  }

  var count: Int { locked { $0.count } }

  var isEmpty: Bool { locked { $0.isEmpty } }

  var description: String { "<value>" }
  var debugDescription: String { "<value>" }
  var customMirror: Mirror { Mirror(self, children: [:]) }

  /// Whether both hold the same bytes. It takes the two locks in turn, so two threads that compare the same two buffers
  /// the other way round could wait for each other: tests compare, and the interface does not.
  static func == (lhs: SecretBytes, rhs: SecretBytes) -> Bool {
    if lhs === rhs { return true }
    return lhs.withBytes { left in
      rhs.withBytes { right in
        left.count == right.count && (left.isEmpty || memcmp(left.baseAddress, right.baseAddress, left.count) == 0)
      }
    }
  }

  /// Reads the bytes through `body`, which must not keep the pointer.
  func withBytes<Result>(_ body: (UnsafeRawBufferPointer) throws -> Result) rethrows -> Result {
    lock.lock()
    defer { lock.unlock() }
    return try bytes.withUnsafeBytes(body)
  }

  /// Copies `added` to the end.
  func append(contentsOf added: some Collection<UInt8>) {
    locked { bytes in
      if bytes.count + added.count > bytes.capacity {
        var grown: [UInt8] = []
        grown.reserveCapacity(max(bytes.count + added.count, bytes.capacity * 2, Self.minimumCapacity))
        grown.append(contentsOf: bytes)
        Self.overwrite(&bytes)
        bytes = grown
      }
      bytes.append(contentsOf: added)
    }
  }

  /// Removes the last `count` bytes, or all there are, each overwritten first.
  func removeLast(_ count: Int) {
    locked { bytes in
      let removed = min(max(count, 0), bytes.count)
      let kept = bytes.count - removed
      bytes.withUnsafeMutableBytes { buffer in
        if let base = buffer.baseAddress { _ = memset_s(base + kept, removed, 0, removed) }
      }
      bytes.removeLast(removed)
    }
  }

  /// Overwrites every byte in place, and empties the buffer.
  func wipe() {
    locked { bytes in
      Self.overwrite(&bytes)
      bytes = []
    }
  }

  /// The bytes as a value, checked as `set` checks it. The value is a copy with storage of its own.
  func secretValue() throws -> SecretValue {
    try SecretValue(withBytes { Array($0) })
  }

  /// Runs `body` on the bytes with the lock held.
  private func locked<Result>(_ body: (inout [UInt8]) -> Result) -> Result {
    lock.lock()
    defer { lock.unlock() }
    return body(&bytes)
  }

  /// Overwrites `bytes` with zeros, in a way the compiler may not drop. The array is this buffer's own, so the writes are
  /// made in place.
  private static func overwrite(_ bytes: inout [UInt8]) {
    bytes.withUnsafeMutableBytes { buffer in
      if let base = buffer.baseAddress { _ = memset_s(base, buffer.count, 0, buffer.count) }
    }
  }
}
