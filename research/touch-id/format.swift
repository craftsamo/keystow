// The form in which decision 0006 keeps a protected value, as a prototype and not as part of keystow: an age file
// (c2sp.org/age) in its armored form, with one stanza for two keys of a Mac's Secure Enclave and one for a recovery
// key, either of which opens it. Nothing here asks for Touch ID or knows where a key is kept: the keys come in.
import CryptoKit
import Foundation

struct FormatError: Error, CustomStringConvertible {
  let description: String
}

/// Bech32 as BIP173 has it, without a limit on the length, which is how the age format writes its keys.
enum Bech32 {
  private static let alphabet = Array("qpzry9x8gf2tvdw0s3jn54khce6mua7l".utf8)
  private static let checksumLength = 6

  private static func polymod(_ values: [UInt8]) -> UInt32 {
    let generators: [UInt32] = [0x3b6a_57b2, 0x2650_8e6d, 0x1ea1_19fa, 0x3d42_33dd, 0x2a14_62b3]
    var checksum: UInt32 = 1
    for value in values {
      let top = checksum >> 25
      checksum = (checksum & 0x1ff_ffff) << 5 ^ UInt32(value)
      for (index, generator) in generators.enumerated() where (top >> UInt32(index)) & 1 == 1 {
        checksum ^= generator
      }
    }
    return checksum
  }

  private static func expanded(_ prefix: String) -> [UInt8] {
    prefix.utf8.map { $0 >> 5 } + [0] + prefix.utf8.map { $0 & 31 }
  }

  /// `bytes` after the human-readable part `prefix`, which is given in lower case.
  static func encode(_ bytes: [UInt8], prefix: String, uppercase: Bool) -> String {
    var values: [UInt8] = []
    var accumulator: UInt32 = 0
    var bits: UInt32 = 0
    for byte in bytes {
      accumulator = (accumulator << 8) | UInt32(byte)
      bits += 8
      while bits >= 5 {
        bits -= 5
        values.append(UInt8((accumulator >> bits) & 31))
      }
      accumulator &= (1 << bits) - 1
    }
    if bits > 0 { values.append(UInt8((accumulator << (5 - bits)) & 31)) }
    let checksum = polymod(expanded(prefix) + values + [UInt8](repeating: 0, count: checksumLength)) ^ 1
    let tail = (0..<checksumLength).map { UInt8((checksum >> (5 * UInt32(checksumLength - 1 - $0))) & 31) }
    let text = prefix + "1" + String(decoding: (values + tail).map { alphabet[Int($0)] }, as: UTF8.self)
    return uppercase ? text.uppercased() : text
  }

  /// The bytes that `text` holds, when its human-readable part is `prefix` and its checksum is right.
  static func decode(_ text: String, prefix: String) throws -> [UInt8] {
    let lowered = text.lowercased()
    guard text == lowered || text == text.uppercased() else { throw FormatError(description: "mixed case") }
    guard let separator = lowered.lastIndex(of: "1"), lowered[..<separator] == prefix else {
      throw FormatError(description: "not a key of this kind")
    }
    var values: [UInt8] = []
    for character in lowered[lowered.index(after: separator)...].utf8 {
      guard let value = alphabet.firstIndex(of: character) else { throw FormatError(description: "a bad character") }
      values.append(UInt8(value))
    }
    guard values.count >= checksumLength, polymod(expanded(prefix) + values) == 1 else {
      throw FormatError(description: "a checksum that does not hold")
    }
    var bytes: [UInt8] = []
    var accumulator: UInt32 = 0
    var bits: UInt32 = 0
    for value in values.dropLast(checksumLength) {
      accumulator = (accumulator << 5) | UInt32(value)
      bits += 5
      if bits >= 8 {
        bits -= 8
        bytes.append(UInt8((accumulator >> bits) & 0xff))
      }
      accumulator &= (1 << bits) - 1
    }
    guard bits < 5, accumulator == 0 else { throw FormatError(description: "bits left over") }
    return bytes
  }
}

/// Base64 without padding, as the format writes arguments and bodies, and in its canonical form only.
enum Base64 {
  static func encode(_ bytes: some Sequence<UInt8>) -> String {
    Data(bytes).base64EncodedString().replacingOccurrences(of: "=", with: "")
  }

  static func decode(_ text: String) throws -> [UInt8] {
    let padded = text + String(repeating: "=", count: (4 - text.count % 4) % 4)
    guard let data = Data(base64Encoded: padded), encode(data) == text else {
      throw FormatError(description: "base64 that is not canonical")
    }
    return [UInt8](data)
  }
}

/// The recovery key: an identity of age's post-quantum kind, a seed of 32 bytes for ML-KEM-768 with X25519.
enum RecoveryKey {
  private static let identityPrefix = "age-secret-key-pq-"
  private static let recipientPrefix = "age1pq"

  /// The private half as `age-keygen -pq` writes it, `AGE-SECRET-KEY-PQ-1…`.
  static func identity(of key: XWingMLKEM768X25519.PrivateKey) -> String {
    Bech32.encode([UInt8](key.seedRepresentation), prefix: identityPrefix, uppercase: true)
  }

  /// The public half, `age1pq1…`.
  static func recipient(of key: XWingMLKEM768X25519.PrivateKey) -> String {
    Bech32.encode([UInt8](key.publicKey.rawRepresentation), prefix: recipientPrefix, uppercase: false)
  }

  /// The key that an identity names.
  static func key(fromIdentity text: String) throws -> XWingMLKEM768X25519.PrivateKey {
    let seed = try Bech32.decode(text, prefix: identityPrefix)
    return try XWingMLKEM768X25519.PrivateKey(seedRepresentation: Data(seed), publicKey: nil)
  }
}

/// One stanza of a header: its arguments, of which the first is its type, and its body.
struct Stanza {
  let arguments: [String]
  let body: [UInt8]

  var type: String { arguments[0] }
}

/// The stanza for one Mac, which is keystow's own: HPKE (RFC 9180) in its mode with a pre-shared key. The KEM is
/// DHKEM(P-256, HKDF-SHA256) to the Mac's P-256 key, and the pre-shared key is the shared secret of an ML-KEM-768
/// encapsulation to its ML-KEM key, so the file key stays wrapped for as long as either algorithm holds.
enum MacStanza {
  /// A fully-qualified name, as the format advises for a stanza that is not native. It is the HPKE's `info` too.
  static let type = "github.com/craftsamo/keystow/mlkem768p256"
  private static let suite = HPKE.Ciphersuite(kem: .P256_HKDF_SHA256, kdf: .HKDF_SHA256, aead: .chaChaPoly)
  private static let info = Data(type.utf8)

  /// The sizes, in bytes, of an ML-KEM-768 encapsulation, of an uncompressed P-256 point and of a wrapped file key.
  private static let latticeSize = 1088
  private static let pointSize = 65
  private static let bodySize = 32

  /// The private operation that failed, and why.
  struct Failure: Error {
    let step: String
    let underlying: any Error
  }

  /// How long the two private operations took, in milliseconds.
  struct Timing {
    var lattice = 0.0
    var curve = 0.0
  }

  /// Wraps `fileKey` with the public halves alone, so nothing is asked of anyone.
  static func wrap(_ fileKey: [UInt8], curve: P256.KeyAgreement.PublicKey, lattice: MLKEM768.PublicKey) throws
    -> Stanza
  {
    let encapsulation = try lattice.encapsulate()
    var sender = try HPKE.Sender(
      recipientKey: curve, ciphersuite: suite, info: info, presharedKey: encapsulation.sharedSecret,
      presharedKeyIdentifier: encapsulation.encapsulated)
    let body = try sender.seal(Data(fileKey))
    return Stanza(
      arguments: [type, Base64.encode(encapsulation.encapsulated), Base64.encode(sender.encapsulatedKey)],
      body: [UInt8](body))
  }

  /// The file key, by one operation of each private key: software keys in a self-test, and keys of the Secure
  /// Enclave otherwise.
  static func unwrap<Curve: HPKEDiffieHellmanPrivateKey, Lattice: KEMPrivateKey>(
    _ stanza: Stanza, curve: Curve, lattice: Lattice, timing: inout Timing
  ) throws -> [UInt8] {
    guard stanza.arguments.count == 3, stanza.body.count == bodySize else {
      throw FormatError(description: "not a stanza for a Mac")
    }
    let encapsulation = try Base64.decode(stanza.arguments[1])
    let point = try Base64.decode(stanza.arguments[2])
    guard encapsulation.count == latticeSize, point.count == pointSize else {
      throw FormatError(description: "not a stanza for a Mac")
    }
    var start = DispatchTime.now().uptimeNanoseconds
    let shared: SymmetricKey
    do {
      shared = try lattice.decapsulate(Data(encapsulation))
    } catch {
      throw Failure(step: "the ML-KEM key", underlying: error)
    }
    timing.lattice = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
    start = DispatchTime.now().uptimeNanoseconds
    do {
      var recipient = try HPKE.Recipient(
        privateKey: curve, ciphersuite: suite, info: info, encapsulatedKey: Data(point), presharedKey: shared,
        presharedKeyIdentifier: Data(encapsulation))
      timing.curve = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
      return [UInt8](try recipient.open(Data(stanza.body)))
    } catch {
      throw Failure(step: "the P-256 key", underlying: error)
    }
  }
}

/// The stanza for the recovery key, which is age's `mlkem768x25519`: HPKE in its base mode with ML-KEM-768 and
/// X25519, HKDF-SHA256 and ChaCha20-Poly1305. The `age` program reads it.
enum RecoveryStanza {
  static let type = "mlkem768x25519"
  private static let suite = HPKE.Ciphersuite(kem: .XWingMLKEM768X25519, kdf: .HKDF_SHA256, aead: .chaChaPoly)
  private static let info = Data("age-encryption.org/mlkem768x25519".utf8)
  private static let encapsulationSize = 1120
  private static let bodySize = 32

  static func wrap(_ fileKey: [UInt8], to recipient: XWingMLKEM768X25519.PublicKey) throws -> Stanza {
    var sender = try HPKE.Sender(recipientKey: recipient, ciphersuite: suite, info: info)
    let body = try sender.seal(Data(fileKey))
    return Stanza(arguments: [type, Base64.encode(sender.encapsulatedKey)], body: [UInt8](body))
  }

  static func unwrap(_ stanza: Stanza, with key: XWingMLKEM768X25519.PrivateKey) throws -> [UInt8] {
    guard stanza.arguments.count == 2, stanza.body.count == bodySize else {
      throw FormatError(description: "not a stanza for a recovery key")
    }
    let encapsulation = try Base64.decode(stanza.arguments[1])
    guard encapsulation.count == encapsulationSize else {
      throw FormatError(description: "not a stanza for a recovery key")
    }
    var recipient = try HPKE.Recipient(
      privateKey: key, ciphersuite: suite, info: info, encapsulatedKey: Data(encapsulation))
    return [UInt8](try recipient.open(Data(stanza.body)))
  }
}

/// A value as it is kept: an age file whose payload is the value, in the armored form, which is text.
enum SealedValue {
  private static let version = "age-encryption.org/v1"
  private static let firstLine = "-----BEGIN AGE ENCRYPTED FILE-----"
  private static let lastLine = "-----END AGE ENCRYPTED FILE-----"
  private static let stanzaMarker = "-> "
  private static let headerLabel = "header"
  private static let payloadLabel = "payload"
  private static let lineLength = 64
  private static let fileKeySize = 16
  private static let nonceSize = 16
  private static let tagSize = 16
  private static let derivedKeySize = 32
  private static let chunkSize = 64 * 1024

  /// Seals `value` under a new file key, which `wrap` puts into the stanzas of the header.
  static func seal(_ value: [UInt8], wrap: (_ fileKey: [UInt8]) throws -> [Stanza]) throws -> String {
    let fileKey = random(fileKeySize)
    var header = version + "\n"
    for stanza in try wrap(fileKey) {
      header += stanzaMarker + stanza.arguments.joined(separator: " ") + "\n"
      let body = Array(Base64.encode(stanza.body))
      // A body ends with a line of fewer than 64 characters, which is empty when the body fills its lines.
      for start in stride(from: 0, through: body.count, by: lineLength) {
        header += String(body[start..<min(start + lineLength, body.count)]) + "\n"
      }
    }
    header += "---"
    let mac = HMAC<SHA256>.authenticationCode(for: Data(header.utf8), using: derivedKey(fileKey, [], headerLabel))
    header += " " + Base64.encode(mac) + "\n"

    let nonce = random(nonceSize)
    let payload = try sealChunks(value, key: derivedKey(fileKey, nonce, payloadLabel))
    let file = Data(Array(header.utf8) + nonce + payload)
    let text = file.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
    return firstLine + "\n" + text + "\n" + lastLine + "\n"
  }

  /// The value of a sealed file, whose file key `unwrap` finds in the stanzas of the header.
  static func open(_ armored: String, unwrap: (_ stanzas: [Stanza]) throws -> [UInt8]) throws -> [UInt8] {
    let file = try unarmored(armored)
    var position = 0
    func nextLine() throws -> String {
      guard let end = file[position...].firstIndex(of: UInt8(ascii: "\n")) else {
        throw FormatError(description: "a header that ends early")
      }
      defer { position = end + 1 }
      return String(decoding: file[position..<end], as: UTF8.self)
    }

    guard try nextLine() == version else { throw FormatError(description: "not an age file of version 1") }
    var stanzas: [Stanza] = []
    var macLineStart = position
    var line = try nextLine()
    while line.hasPrefix(stanzaMarker) {
      let arguments = line.dropFirst(stanzaMarker.count).split(separator: " ", omittingEmptySubsequences: false).map(
        String.init)
      guard !arguments.contains("") else { throw FormatError(description: "a stanza with an empty argument") }
      var body = ""
      var piece = try nextLine()
      while piece.count == lineLength {
        body += piece
        piece = try nextLine()
      }
      guard piece.count < lineLength else { throw FormatError(description: "a body with a line that is too long") }
      stanzas.append(Stanza(arguments: arguments, body: try Base64.decode(body + piece)))
      macLineStart = position
      line = try nextLine()
    }
    guard !stanzas.isEmpty, line.hasPrefix("--- ") else { throw FormatError(description: "a header with no end") }

    let fileKey = try unwrap(stanzas)
    let authenticated = file[..<(macLineStart + 3)]
    guard
      HMAC<SHA256>.isValidAuthenticationCode(
        try Base64.decode(String(line.dropFirst(4))), authenticating: authenticated,
        using: derivedKey(fileKey, [], headerLabel))
    else { throw FormatError(description: "a header that was changed") }

    let rest = file[position...]
    guard rest.count > nonceSize else { throw FormatError(description: "a payload that ends early") }
    let key = derivedKey(fileKey, Array(rest.prefix(nonceSize)), payloadLabel)
    return try openChunks(rest.dropFirst(nonceSize), key: key)
  }

  /// The one stanza of `type` among those of a header.
  static func stanza(_ type: String, among stanzas: [Stanza]) throws -> Stanza {
    let matching = stanzas.filter { $0.type == type }
    guard matching.count == 1 else { throw FormatError(description: "not one \(type) stanza") }
    return matching[0]
  }

  /// The bytes inside the strict PEM of RFC 7468, which is all that the armored form allows.
  private static func unarmored(_ text: String) throws -> [UInt8] {
    var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    guard lines.count >= 4, lines.removeFirst() == firstLine, lines.removeLast().isEmpty,
      lines.removeLast() == lastLine, lines.dropLast().allSatisfy({ $0.count == lineLength }),
      let final = lines.last, (1...lineLength).contains(final.count), let data = Data(base64Encoded: lines.joined()),
      data.base64EncodedString() == lines.joined()
    else { throw FormatError(description: "not an armored age file") }
    return [UInt8](data)
  }

  private static func derivedKey(_ input: [UInt8], _ salt: [UInt8], _ info: String) -> SymmetricKey {
    HKDF<SHA256>.deriveKey(
      inputKeyMaterial: SymmetricKey(data: input), salt: salt, info: Array(info.utf8), outputByteCount: derivedKeySize)
  }

  private static func random(_ count: Int) -> [UInt8] {
    var generator = SystemRandomNumberGenerator()
    return (0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
  }

  /// The nonce of a chunk: its number in eleven big-endian bytes, then 1 for the last chunk and 0 for any other.
  private static func chunkNonce(_ counter: UInt64, isLast: Bool) throws -> ChaChaPoly.Nonce {
    var bytes = [UInt8](repeating: 0, count: 12)
    for index in 0..<8 { bytes[10 - index] = UInt8(truncatingIfNeeded: counter >> (8 * UInt64(index))) }
    bytes[11] = isLast ? 1 : 0
    return try ChaChaPoly.Nonce(data: bytes)
  }

  /// `plaintext` in chunks of at most 64 KiB, each with its tag. The last is empty only for an empty payload.
  private static func sealChunks(_ plaintext: [UInt8], key: SymmetricKey) throws -> [UInt8] {
    var sealed: [UInt8] = []
    var offset = 0
    var counter: UInt64 = 0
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

  private static func openChunks(_ sealed: ArraySlice<UInt8>, key: SymmetricKey) throws -> [UInt8] {
    var plaintext: [UInt8] = []
    var offset = sealed.startIndex
    var counter: UInt64 = 0
    while true {
      let end = min(offset + chunkSize + tagSize, sealed.endIndex)
      let isLast = end == sealed.endIndex
      let piece = sealed[offset..<end]
      guard piece.count >= tagSize, !(isLast && piece.count == tagSize && counter > 0) else {
        throw FormatError(description: "a payload that ends early")
      }
      let box = try ChaChaPoly.SealedBox(
        nonce: chunkNonce(counter, isLast: isLast), ciphertext: piece.dropLast(tagSize), tag: piece.suffix(tagSize))
      plaintext.append(contentsOf: try ChaChaPoly.open(box, using: key))
      if isLast { return plaintext }
      offset = end
      counter += 1
    }
  }
}
