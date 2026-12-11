import CryptoKit
import Foundation

/// The payload of an age file (c2sp.org/age): sixteen bytes of nonce, and the plaintext in chunks of at most 64 KiB,
/// each sealed with ChaCha20-Poly1305 under a key that the file key and the nonce give.
enum AgePayload {
  /// The payload was changed or cut short after it was written.
  struct Damaged: Error, Equatable, Sendable {}

  /// The size of the nonce that a payload begins with, in bytes.
  static let nonceSize = 16
  /// The plaintext that one chunk holds at most, and the bytes that a full chunk takes with its tag.
  static let chunkSize = 64 * 1024
  private static let sealedChunkSize = chunkSize + AgeFormat.tagSize
  /// The info of the key of the payload.
  private static let payloadInfo = Array("payload".utf8)

  /// The payload that holds `plaintext` under `fileKey`: a new nonce, and the chunks.
  static func seal(_ plaintext: [UInt8], fileKey: [UInt8]) throws -> [UInt8] {
    let nonce = AgeFormat.random(nonceSize)
    let key = AgeFormat.derivedKey(fileKey, salt: nonce, info: payloadInfo)
    var sealed = nonce
    var offset = 0
    var counter: UInt64 = 0
    // The last chunk is empty only for an empty payload.
    while true {
      let end = min(offset + chunkSize, plaintext.count)
      let isLast = end == plaintext.count
      let box = try ChaChaPoly.seal(plaintext[offset..<end], using: key, nonce: chunkNonce(counter, isLast: isLast))
      sealed += box.ciphertext + box.tag
      if isLast { return sealed }
      offset = end
      counter += 1
    }
  }

  /// The plaintext of `bytes`, the payload that follows a header, opened under `fileKey`, whole or not at all.
  /// Throws ``Damaged``.
  static func open(_ bytes: ArraySlice<UInt8>, fileKey: [UInt8]) throws -> [UInt8] {
    guard bytes.count >= nonceSize else { throw Damaged() }
    let sealed = bytes.dropFirst(nonceSize)
    guard !sealed.isEmpty else { throw Damaged() }
    let key = AgeFormat.derivedKey(fileKey, salt: Array(bytes.prefix(nonceSize)), info: payloadInfo)

    var plaintext: [UInt8] = []
    var offset = sealed.startIndex
    var counter: UInt64 = 0
    while true {
      let end = min(offset + sealedChunkSize, sealed.endIndex)
      let isLast = end == sealed.endIndex
      let piece = sealed[offset..<end]
      guard piece.count >= AgeFormat.tagSize, !(isLast && piece.count == AgeFormat.tagSize && counter > 0) else {
        throw Damaged()
      }
      guard
        let box = try? ChaChaPoly.SealedBox(
          nonce: chunkNonce(counter, isLast: isLast), ciphertext: piece.dropLast(AgeFormat.tagSize),
          tag: piece.suffix(AgeFormat.tagSize)),
        let opened = try? ChaChaPoly.open(box, using: key)
      else { throw Damaged() }
      plaintext.append(contentsOf: opened)
      if isLast { return plaintext }
      offset = end
      counter += 1
    }
  }

  /// The nonce of a chunk: its number in eleven big-endian bytes, then 1 for the last chunk and 0 for any other.
  private static func chunkNonce(_ counter: UInt64, isLast: Bool) throws -> ChaChaPoly.Nonce {
    var bytes = [UInt8](repeating: 0, count: AgeFormat.chaChaNonceSize)
    for index in 0..<8 { bytes[10 - index] = UInt8(truncatingIfNeeded: counter >> (8 * UInt64(index))) }
    bytes[AgeFormat.chaChaNonceSize - 1] = isLast ? 1 : 0
    return try ChaChaPoly.Nonce(data: bytes)
  }
}
