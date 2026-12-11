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

  /// The line that an armored file begins with.
  private static let armoredBeginning = Array("-----BEGIN AGE ENCRYPTED FILE-----".utf8)
  /// The type of the one stanza that this code reads.
  private static let scryptType = "scrypt"
  /// What scrypt's salt begins with, ahead of the salt in the stanza.
  private static let scryptSaltLabel = Array("age-encryption.org/v1/scrypt".utf8)

  private static let zero = UInt8(ascii: "0")
  private static let nine = UInt8(ascii: "9")

  /// The size of the salt, in bytes.
  private static let saltSize = 16
  /// The r and p of scrypt in the age format.
  private static let scryptBlockSize = 8
  private static let scryptParallelization = 1

  /// Whether `bytes` begin as an age file does, in its binary form or its armored one.
  public static func isAgeFile(_ bytes: [UInt8]) -> Bool {
    bytes.starts(with: AgeHeader.versionLine) || bytes.starts(with: armoredBeginning)
  }

  /// An age file whose payload is `payload` and whose one recipient is `passphrase`. `passphrase` must not be empty,
  /// and `workFactor` lies between 1 and ``largestWorkFactor``. Throws `Failure.outOfMemory` only.
  public static func seal(_ payload: [UInt8], passphrase: [UInt8], workFactor: Int = AgeFile.workFactor) throws
    -> [UInt8]
  {
    precondition(!passphrase.isEmpty, "an age file is sealed to a passphrase that is not empty")
    precondition((1...largestWorkFactor).contains(workFactor), "the work factor lies between 1 and the largest")
    let fileKey = AgeFormat.newFileKey()
    let salt = AgeFormat.random(saltSize)
    let wrapKey = try deriveWrapKey(passphrase: passphrase, salt: salt, workFactor: workFactor)
    let wrapped = try ChaChaPoly.seal(fileKey, using: wrapKey, nonce: zeroNonce())
    let stanza = AgeStanza(
      arguments: [scryptType, AgeFormat.encodeBase64(salt), String(workFactor)],
      body: [UInt8](wrapped.ciphertext + wrapped.tag))
    return AgeHeader.bytes(holding: [stanza], fileKey: fileKey) + (try AgePayload.seal(payload, fileKey: fileKey))
  }

  /// Throws the ``Failure`` that `open` would throw for `file` before it needs a passphrase: an armored file, a file
  /// that is not for one passphrase, a work factor that is too large, or a header that the format does not allow. A
  /// file that passes may still be refused by `open`, for a passphrase that does not open it or a payload that is
  /// damaged.
  public static func checkHeader(_ file: [UInt8]) throws {
    _ = try ScryptHeader(file)
  }

  /// The payload of `file`, opened with `passphrase`, whole or not at all. Throws a ``Failure``.
  public static func open(_ file: [UInt8], passphrase: [UInt8]) throws -> [UInt8] {
    let scrypt = try ScryptHeader(file)

    let wrapKey = try deriveWrapKey(passphrase: passphrase, salt: scrypt.salt, workFactor: scrypt.workFactor)
    guard
      let box = try? ChaChaPoly.SealedBox(
        nonce: zeroNonce(), ciphertext: scrypt.wrappedKey.prefix(AgeFormat.fileKeySize),
        tag: scrypt.wrappedKey.suffix(AgeFormat.tagSize)),
      let opened = try? ChaChaPoly.open(box, using: wrapKey)
    else { throw Failure.wrongPassphrase }
    let fileKey = [UInt8](opened)

    guard scrypt.header.isAuthentic(in: file, fileKey: fileKey) else { throw Failure.damaged }
    do {
      return try AgePayload.open(file[scrypt.header.payloadStart...], fileKey: fileKey)
    } catch is AgePayload.Damaged {
      throw Failure.damaged
    }
  }

  /// The header of a file for one passphrase: what `open` and ``checkHeader(_:)`` both begin with.
  private struct ScryptHeader {
    /// The header as the format has it.
    let header: AgeHeader
    /// The salt of the stanza, sixteen bytes.
    let salt: [UInt8]
    /// The work factor of the stanza, between 1 and ``AgeFile/largestWorkFactor``.
    let workFactor: Int
    /// The body of the stanza: the wrapped file key and its tag.
    let wrappedKey: [UInt8]

    /// Reads the header of `file`, which must not be armored and must hold one scrypt stanza and no other.
    init(_ file: [UInt8]) throws {
      guard !file.starts(with: armoredBeginning) else { throw Failure.armored }
      do {
        header = try AgeHeader(parsing: file)
      } catch {
        throw Failure.malformedHeader
      }
      let stanza = header.stanzas[0]
      guard stanza.type == scryptType else { throw Failure.notOnePassphrase }
      guard stanza.arguments.count == 3,
        let salt = AgeFormat.decodeBase64(Array(stanza.arguments[1].utf8), count: saltSize)
      else { throw Failure.malformedHeader }
      let digits = Array(stanza.arguments[2].utf8)
      guard let first = digits.first, first != zero, digits.allSatisfy({ ($0 >= zero) && ($0 <= nine) }),
        let workFactor = Int(stanza.arguments[2])
      else { throw Failure.malformedHeader }
      guard workFactor <= largestWorkFactor else { throw Failure.workFactorTooLarge }
      guard stanza.body.count == AgeFormat.wrappedFileKeySize else { throw Failure.malformedHeader }
      guard header.stanzas.count == 1 else { throw Failure.notOnePassphrase }

      self.salt = salt
      self.workFactor = workFactor
      wrappedKey = stanza.body
    }
  }

  /// The key that wraps the file key: scrypt of the passphrase, salted with the label and the stanza's salt. Throws
  /// `Failure.outOfMemory` when the work factor asks for more memory than there is.
  private static func deriveWrapKey(passphrase: [UInt8], salt: [UInt8], workFactor: Int) throws -> SymmetricKey {
    do {
      let derived = try Scrypt.deriveKey(
        password: passphrase, salt: scryptSaltLabel + salt, cost: 1 << workFactor, blockSize: scryptBlockSize,
        parallelization: scryptParallelization, length: AgeFormat.keySize)
      return SymmetricKey(data: derived)
    } catch is Scrypt.OutOfMemory {
      throw Failure.outOfMemory
    }
  }

  /// The nonce of the stanza's body: twelve bytes of zero, since its key is used once.
  private static func zeroNonce() throws -> ChaChaPoly.Nonce {
    try ChaChaPoly.Nonce(data: [UInt8](repeating: 0, count: AgeFormat.chaChaNonceSize))
  }
}
