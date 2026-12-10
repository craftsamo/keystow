import CryptoKit
import Foundation

/// A file in the age format (c2sp.org/age) that is encrypted to one passphrase: the part of the format that a backup
/// uses (decision 0005). The reference `age` program opens what `seal` writes, and `open` opens what `age -p` writes.
public enum AgeFile {
  /// Why a file was not opened. No case carries anything of the file or of the passphrase.
  public enum Failure: Error, Equatable, Sendable {
    /// The passphrase does not open the file.
    case wrongPassphrase
    /// The file is in age's armored form, which this code does not read.
    case armored
    /// The file is not encrypted to one passphrase: it has another kind of recipient, or more than one.
    case notOnePassphrase
    /// The file names a work factor above ``largestWorkFactor``.
    case workFactorTooLarge
    /// The header is not one that the format allows.
    case malformedHeader
    /// The header or the payload was changed or cut short after the file was written.
    case damaged
    /// The memory that the work factor asks for could not be had.
    case outOfMemory
  }

  /// The work factor that `seal` writes, which the reference implementation writes too: scrypt's N is 2^18.
  public static let workFactor = 18
  /// The largest work factor that `open` takes, which is the largest the reference implementation opens.
  public static let largestWorkFactor = 22

  /// The first line of a file in the binary form, without its line feed.
  private static let version = Array("age-encryption.org/v1".utf8)
  /// The line that an armored file begins with.
  private static let armoredBeginning = Array("-----BEGIN AGE ENCRYPTED FILE-----".utf8)
  /// What a stanza's line begins with, and what the line of the MAC begins with.
  private static let stanzaMarker = Array("->".utf8)
  private static let macMarker = Array("---".utf8)
  /// The type of the one stanza that this code reads.
  private static let scryptType = Array("scrypt".utf8)
  /// What scrypt's salt begins with, ahead of the salt in the stanza.
  private static let scryptSaltLabel = Array("age-encryption.org/v1/scrypt".utf8)
  /// The info of the key that the MAC is under, and of the key of the payload.
  private static let headerInfo = Array("header".utf8)
  private static let payloadInfo = Array("payload".utf8)

  private static let lineFeed = UInt8(ascii: "\n")
  private static let carriageReturn = UInt8(ascii: "\r")
  private static let space = UInt8(ascii: " ")
  private static let zero = UInt8(ascii: "0")
  private static let nine = UInt8(ascii: "9")

  /// The sizes of the format, in bytes: the file key, the salt, the payload's nonce, the key that wraps the file key
  /// (and the MAC), and the tag of ChaCha20-Poly1305.
  private static let fileKeySize = 16
  private static let saltSize = 16
  private static let nonceSize = 16
  private static let keySize = 32
  private static let tagSize = 16
  /// The size of a ChaCha20-Poly1305 nonce, which the stanza's body and each chunk of the payload are given.
  private static let chaChaNonceSize = 12
  /// The body of the stanza: the wrapped file key and its tag.
  private static let wrappedKeySize = fileKeySize + tagSize
  /// The plaintext that one chunk of the payload holds at most, and the bytes that a full chunk takes with its tag.
  private static let chunkSize = 64 * 1024
  private static let sealedChunkSize = chunkSize + tagSize
  /// The r and p of scrypt in the age format.
  private static let scryptBlockSize = 8
  private static let scryptParallelization = 1

  /// Whether `bytes` begin as an age file does, in its binary form or its armored one.
  public static func isAgeFile(_ bytes: [UInt8]) -> Bool {
    bytes.starts(with: version) || bytes.starts(with: armoredBeginning)
  }

  /// An age file whose payload is `payload` and whose one recipient is `passphrase`. `passphrase` must not be empty,
  /// and `workFactor` lies between 1 and ``largestWorkFactor``. Throws `Failure.outOfMemory` only.
  public static func seal(_ payload: [UInt8], passphrase: [UInt8], workFactor: Int = AgeFile.workFactor) throws
    -> [UInt8]
  {
    precondition(!passphrase.isEmpty, "an age file is sealed to a passphrase that is not empty")
    precondition((1...largestWorkFactor).contains(workFactor), "the work factor lies between 1 and the largest")
    let fileKey = random(fileKeySize)
    let salt = random(saltSize)
    let wrapKey = try deriveWrapKey(passphrase: passphrase, salt: salt, workFactor: workFactor)
    let wrapped = try ChaChaPoly.seal(fileKey, using: wrapKey, nonce: zeroNonce())

    let versionLine = String(decoding: version, as: UTF8.self)
    var header = Array("\(versionLine)\n-> scrypt \(encodeBase64(salt)) \(workFactor)\n".utf8)
    header += Array(encodeBase64(wrapped.ciphertext + wrapped.tag).utf8) + [lineFeed] + macMarker
    let mac = HMAC<SHA256>.authenticationCode(for: header, using: derivedKey(fileKey, salt: [], info: headerInfo))
    header += [space] + Array(encodeBase64(mac).utf8) + [lineFeed]

    let nonce = random(nonceSize)
    let payloadKey = derivedKey(fileKey, salt: nonce, info: payloadInfo)
    return header + nonce + (try sealChunks(payload, key: payloadKey))
  }

  /// Throws the ``Failure`` that `open` would throw for `file` before it needs a passphrase: an armored file, a file
  /// that is not for one passphrase, a work factor that is too large, or a header that the format does not allow. A
  /// file that passes may still be refused by `open`, for a passphrase that does not open it or a payload that is
  /// damaged.
  public static func checkHeader(_ file: [UInt8]) throws {
    _ = try readHeader(file)
  }

  /// The payload of `file`, opened with `passphrase`, whole or not at all. Throws a ``Failure``.
  public static func open(_ file: [UInt8], passphrase: [UInt8]) throws -> [UInt8] {
    let header = try readHeader(file)

    let wrapKey = try deriveWrapKey(passphrase: passphrase, salt: header.salt, workFactor: header.workFactor)
    guard
      let box = try? ChaChaPoly.SealedBox(
        nonce: zeroNonce(), ciphertext: header.wrappedKey.prefix(fileKeySize), tag: header.wrappedKey.suffix(tagSize)),
      let opened = try? ChaChaPoly.open(box, using: wrapKey)
    else { throw Failure.wrongPassphrase }
    let fileKey = [UInt8](opened)

    let macKey = derivedKey(fileKey, salt: [], info: headerInfo)
    guard
      HMAC<SHA256>.isValidAuthenticationCode(
        header.mac, authenticating: file[..<header.authenticatedLength], using: macKey)
    else { throw Failure.damaged }
    return try openPayload(file[header.payloadStart...], fileKey: fileKey)
  }

  /// The header of `file`, which must not be armored; what `open` and ``checkHeader(_:)`` both begin with.
  private static func readHeader(_ file: [UInt8]) throws -> Header {
    guard !file.starts(with: armoredBeginning) else { throw Failure.armored }
    return try Header(file)
  }

  /// The payload that follows a header: sixteen bytes of nonce and the chunks, opened under `fileKey`.
  static func openPayload(_ bytes: ArraySlice<UInt8>, fileKey: [UInt8]) throws -> [UInt8] {
    guard bytes.count >= nonceSize else { throw Failure.damaged }
    let sealed = bytes.dropFirst(nonceSize)
    guard !sealed.isEmpty else { throw Failure.damaged }
    let key = derivedKey(fileKey, salt: Array(bytes.prefix(nonceSize)), info: payloadInfo)

    var plaintext: [UInt8] = []
    var offset = sealed.startIndex
    var counter: UInt64 = 0
    while true {
      let end = min(offset + sealedChunkSize, sealed.endIndex)
      let isLast = end == sealed.endIndex
      let piece = sealed[offset..<end]
      guard piece.count >= tagSize, !(isLast && piece.count == tagSize && counter > 0) else { throw Failure.damaged }
      guard
        let box = try? ChaChaPoly.SealedBox(
          nonce: chunkNonce(counter, isLast: isLast), ciphertext: piece.dropLast(tagSize), tag: piece.suffix(tagSize)),
        let opened = try? ChaChaPoly.open(box, using: key)
      else { throw Failure.damaged }
      plaintext.append(contentsOf: opened)
      if isLast { return plaintext }
      offset = end
      counter += 1
    }
  }

  /// The parts of a header that `open` needs, read with every check that the format asks of a header.
  private struct Header {
    /// The salt of the stanza, sixteen bytes.
    let salt: [UInt8]
    /// The work factor of the stanza, between 1 and ``AgeFile/largestWorkFactor``.
    let workFactor: Int
    /// The body of the stanza: the wrapped file key and its tag.
    let wrappedKey: [UInt8]
    /// The MAC of the header, 32 bytes.
    let mac: [UInt8]
    /// How many bytes from the start of the file the MAC covers: through the `---` of the last line.
    let authenticatedLength: Int
    /// Where the payload begins: after the last line.
    let payloadStart: Int

    /// Reads the header of `file`, which must be one version 1 header with one scrypt stanza.
    init(_ file: [UInt8]) throws {
      var position = 0
      /// The next line without its line feed, which must be there, and which may not hold a carriage return.
      func nextLine() throws -> ArraySlice<UInt8> {
        guard let end = file[position...].firstIndex(of: lineFeed) else { throw Failure.malformedHeader }
        let line = file[position..<end]
        guard !line.contains(carriageReturn) else { throw Failure.malformedHeader }
        position = end + 1
        return line
      }

      guard try nextLine().elementsEqual(version) else { throw Failure.malformedHeader }
      let arguments = try nextLine().split(separator: space, omittingEmptySubsequences: false)
      guard arguments.count >= 2, arguments[0].elementsEqual(stanzaMarker) else { throw Failure.malformedHeader }
      guard arguments[1].elementsEqual(scryptType) else { throw Failure.notOnePassphrase }
      guard arguments.count == 4, let salt = decodeBase64(arguments[2], count: saltSize) else {
        throw Failure.malformedHeader
      }
      let digits = arguments[3]
      guard let first = digits.first, first != zero, digits.allSatisfy({ ($0 >= zero) && ($0 <= nine) }),
        let workFactor = Int(String(decoding: digits, as: UTF8.self))
      else { throw Failure.malformedHeader }
      guard workFactor <= largestWorkFactor else { throw Failure.workFactorTooLarge }
      guard let wrappedKey = decodeBase64(try nextLine(), count: wrappedKeySize) else { throw Failure.malformedHeader }

      let macLineStart = position
      let macLine = try nextLine()
      guard !macLine.starts(with: stanzaMarker + [space]) else { throw Failure.notOnePassphrase }
      let prefix = macMarker + [space]
      guard macLine.starts(with: prefix), let mac = decodeBase64(macLine.dropFirst(prefix.count), count: keySize)
      else { throw Failure.malformedHeader }

      self.salt = salt
      self.workFactor = workFactor
      self.wrappedKey = wrappedKey
      self.mac = mac
      authenticatedLength = macLineStart + macMarker.count
      payloadStart = position
    }
  }

  /// The key that wraps the file key: scrypt of the passphrase, salted with the label and the stanza's salt. Throws
  /// `Failure.outOfMemory` when the work factor asks for more memory than there is.
  private static func deriveWrapKey(passphrase: [UInt8], salt: [UInt8], workFactor: Int) throws -> SymmetricKey {
    do {
      let derived = try Scrypt.deriveKey(
        password: passphrase, salt: scryptSaltLabel + salt, cost: 1 << workFactor, blockSize: scryptBlockSize,
        parallelization: scryptParallelization, length: keySize)
      return SymmetricKey(data: derived)
    } catch is Scrypt.OutOfMemory {
      throw Failure.outOfMemory
    }
  }

  /// HKDF-SHA-256 of `input`, 32 bytes, as the format derives the key of the MAC and the key of the payload.
  private static func derivedKey(_ input: [UInt8], salt: [UInt8], info: [UInt8]) -> SymmetricKey {
    HKDF<SHA256>.deriveKey(
      inputKeyMaterial: SymmetricKey(data: input), salt: salt, info: info, outputByteCount: keySize)
  }

  /// `count` bytes from the system's generator of random numbers.
  private static func random(_ count: Int) -> [UInt8] {
    var generator = SystemRandomNumberGenerator()
    return (0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
  }

  /// The nonce of the stanza's body: twelve bytes of zero, since its key is used once.
  private static func zeroNonce() throws -> ChaChaPoly.Nonce {
    try ChaChaPoly.Nonce(data: [UInt8](repeating: 0, count: chaChaNonceSize))
  }

  /// The nonce of a chunk: its number in eleven big-endian bytes, then 1 for the last chunk and 0 for any other.
  private static func chunkNonce(_ counter: UInt64, isLast: Bool) throws -> ChaChaPoly.Nonce {
    var bytes = [UInt8](repeating: 0, count: chaChaNonceSize)
    for index in 0..<8 { bytes[10 - index] = UInt8(truncatingIfNeeded: counter >> (8 * UInt64(index))) }
    bytes[chaChaNonceSize - 1] = isLast ? 1 : 0
    return try ChaChaPoly.Nonce(data: bytes)
  }

  /// `plaintext` in chunks of at most 64 KiB, each with its tag. The last chunk is empty only for an empty payload.
  private static func sealChunks(_ plaintext: [UInt8], key: SymmetricKey) throws -> [UInt8] {
    var sealed: [UInt8] = []
    var offset = 0
    var counter: UInt64 = 0
    while true {
      let end = min(offset + chunkSize, plaintext.count)
      let isLast = end == plaintext.count
      let box = try ChaChaPoly.seal(
        plaintext[offset..<end], using: key, nonce: chunkNonce(counter, isLast: isLast))
      sealed += box.ciphertext + box.tag
      if isLast { return sealed }
      offset = end
      counter += 1
    }
  }

  /// `bytes` in base64 without padding, as the format writes it.
  private static func encodeBase64(_ bytes: some Sequence<UInt8>) -> String {
    Data(bytes).base64EncodedString().replacingOccurrences(of: "=", with: "")
  }

  /// The `count` bytes that `text` holds, when it is canonical unpadded base64: what encodes back to the same text.
  private static func decodeBase64(_ text: ArraySlice<UInt8>, count: Int) -> [UInt8]? {
    let string = String(decoding: text, as: UTF8.self)
    let padded = string + String(repeating: "=", count: (4 - string.count % 4) % 4)
    guard let data = Data(base64Encoded: padded), data.count == count, encodeBase64(data) == string else { return nil }
    return [UInt8](data)
  }
}
