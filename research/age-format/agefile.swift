// A probe for decision 0005, not part of keystow: the age format (c2sp.org/age) for one scrypt recipient, on CryptoKit
// and the scrypt beside it, to see whether the `age` program opens what it writes and it opens what `age` writes. It
// reads standard input and writes standard output. The passphrase comes from PROBE_PASSPHRASE and is a made-up
// string, never a secret.
// Usage: agefile encrypt FACTOR < plaintext > file
//        agefile decrypt < file > plaintext
//        agefile vector < a test vector of the format   (says whether the probe did what the vector expects)
import CryptoKit
import Foundation

enum AgeError: Error { case header(String), noMatch, mac, payload(String) }

enum Age {
  static let version = "age-encryption.org/v1"
  static let scryptLabel = "age-encryption.org/v1/scrypt"
  static let chunkSize = 64 * 1024
  static let tagSize = 16
  /// The largest work factor the reference implementation opens.
  static let largestWorkFactor = 22

  static func base64(_ bytes: some Sequence<UInt8>) -> String {
    Data(bytes).base64EncodedString().replacingOccurrences(of: "=", with: "")
  }

  /// Canonical unpadded base64 only: what encodes back to the same text.
  static func decodeBase64(_ text: Substring) -> [UInt8]? {
    guard !text.contains("=") else { return nil }
    let padded = String(text) + String(repeating: "=", count: (4 - text.count % 4) % 4)
    guard let data = Data(base64Encoded: padded) else { return nil }
    return base64(data) == text ? [UInt8](data) : nil
  }

  static func hkdf(_ input: [UInt8], salt: [UInt8], info: String) -> SymmetricKey {
    HKDF<SHA256>.deriveKey(
      inputKeyMaterial: SymmetricKey(data: input), salt: salt, info: Array(info.utf8), outputByteCount: 32)
  }

  static func random(_ count: Int) -> [UInt8] {
    var generator = SystemRandomNumberGenerator()
    return (0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
  }

  static func wrapKey(_ passphrase: [UInt8], salt: [UInt8], workFactor: Int) -> SymmetricKey {
    SymmetricKey(data: scrypt(passphrase, Array(scryptLabel.utf8) + salt, n: 1 << workFactor, r: 8, p: 1, length: 32))
  }

  static func zeroNonce() throws -> ChaChaPoly.Nonce { try ChaChaPoly.Nonce(data: [UInt8](repeating: 0, count: 12)) }

  /// STREAM's nonce: the chunk's number in eleven big-endian bytes, then 1 for the last chunk and 0 for any other.
  static func streamNonce(_ counter: UInt64, last: Bool) throws -> ChaChaPoly.Nonce {
    var bytes = [UInt8](repeating: 0, count: 12)
    for index in 0..<8 { bytes[10 - index] = UInt8(truncatingIfNeeded: counter >> (8 * UInt64(index))) }
    bytes[11] = last ? 1 : 0
    return try ChaChaPoly.Nonce(data: bytes)
  }

  static func sealStream(_ plaintext: [UInt8], key: SymmetricKey) throws -> [UInt8] {
    var sealed: [UInt8] = []
    var offset = 0
    var counter: UInt64 = 0
    while true {
      let end = min(offset + chunkSize, plaintext.count)
      let last = end == plaintext.count
      let box = try ChaChaPoly.seal(plaintext[offset..<end], using: key, nonce: streamNonce(counter, last: last))
      sealed.append(contentsOf: box.ciphertext)
      sealed.append(contentsOf: box.tag)
      if last { return sealed }
      offset = end
      counter += 1
    }
  }

  static func openStream(_ sealed: ArraySlice<UInt8>, key: SymmetricKey) throws -> [UInt8] {
    guard !sealed.isEmpty else { throw AgeError.payload("no chunk") }
    var plaintext: [UInt8] = []
    var offset = sealed.startIndex
    var counter: UInt64 = 0
    while true {
      let end = min(offset + chunkSize + tagSize, sealed.endIndex)
      let last = end == sealed.endIndex
      let piece = sealed[offset..<end]
      guard piece.count >= tagSize else { throw AgeError.payload("a chunk shorter than its tag") }
      if last, piece.count == tagSize, counter > 0 { throw AgeError.payload("an empty last chunk after others") }
      let box = try ChaChaPoly.SealedBox(
        nonce: streamNonce(counter, last: last), ciphertext: piece.dropLast(tagSize), tag: piece.suffix(tagSize))
      guard let opened = try? ChaChaPoly.open(box, using: key) else { throw AgeError.payload("a chunk does not open") }
      plaintext.append(contentsOf: opened)
      if last { return plaintext }
      offset = end
      counter += 1
    }
  }

  static func encrypt(_ plaintext: [UInt8], passphrase: [UInt8], workFactor: Int) throws -> [UInt8] {
    let fileKey = random(16)
    let salt = random(16)
    let wrapped = try ChaChaPoly.seal(
      fileKey, using: wrapKey(passphrase, salt: salt, workFactor: workFactor), nonce: zeroNonce())
    var header = "\(version)\n-> scrypt \(base64(salt)) \(workFactor)\n"
    header += base64(Array(wrapped.ciphertext) + Array(wrapped.tag)) + "\n---"
    let mac = HMAC<SHA256>.authenticationCode(for: Array(header.utf8), using: hkdf(fileKey, salt: [], info: "header"))
    header += " " + base64(mac) + "\n"
    let nonce = random(16)
    return Array(header.utf8) + nonce + (try sealStream(plaintext, key: hkdf(fileKey, salt: nonce, info: "payload")))
  }

  static func decrypt(_ file: [UInt8], passphrase: [UInt8]) throws -> [UInt8] {
    var index = 0
    func line() throws -> Substring {
      guard let end = file[index...].firstIndex(of: UInt8(ascii: "\n")) else {
        throw AgeError.header("a line is cut off")
      }
      defer { index = end + 1 }
      return Substring(String(decoding: file[index..<end], as: UTF8.self))
    }
    guard try line() == version else { throw AgeError.header("not version 1") }
    let arguments = try line().split(separator: " ", omittingEmptySubsequences: false)
    guard arguments.count == 4, arguments[0] == "->", arguments[1] == "scrypt" else {
      throw AgeError.header("the first stanza is not one scrypt stanza")
    }
    guard let salt = decodeBase64(arguments[2]), salt.count == 16 else { throw AgeError.header("the salt") }
    let digits = arguments[3]
    guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }), digits.first != "0",
      let workFactor = Int(digits), workFactor <= largestWorkFactor
    else { throw AgeError.header("the work factor") }
    guard let body = decodeBase64(try line()), body.count == 32 else { throw AgeError.header("the stanza's body") }
    let macStart = index
    let last = try line()
    guard last.hasPrefix("--- "), let mac = decodeBase64(last.dropFirst(4)), mac.count == 32 else {
      throw AgeError.header("a scrypt stanza is not alone, or the MAC line")
    }
    let box = try ChaChaPoly.SealedBox(nonce: zeroNonce(), ciphertext: body[..<16], tag: body[16...])
    let opened = try? ChaChaPoly.open(box, using: wrapKey(passphrase, salt: salt, workFactor: workFactor))
    guard let fileKey = opened.map({ [UInt8]($0) }) else { throw AgeError.noMatch }
    let macKey = hkdf(fileKey, salt: [], info: "header")
    guard HMAC<SHA256>.isValidAuthenticationCode(mac, authenticating: file[..<(macStart + 3)], using: macKey) else {
      throw AgeError.mac
    }
    guard file.count >= index + 16 else { throw AgeError.payload("no nonce") }
    let payloadKey = hkdf(fileKey, salt: Array(file[index..<(index + 16)]), info: "payload")
    return try openStream(file[(index + 16)...], key: payloadKey)
  }
}

@main
enum AgeFile {
  /// Runs one test vector of C2SP/CCTV, which is lines of `key: value`, an empty line and an age file, and says
  /// whether the probe did what the vector expects: 0 when it did, 1 when it did not, 3 when the vector was skipped.
  static func runVector(_ input: [UInt8]) -> Int32 {
    let emptyLine = Array("\n\n".utf8)
    guard let split = input.indices.first(where: { input[$0...].starts(with: emptyLine) }) else {
      print("not a test vector")
      return 1
    }
    var fields: [String: [String]] = [:]
    for line in String(decoding: input[..<split], as: UTF8.self).split(separator: "\n") {
      guard let colon = line.range(of: ": ") else { continue }
      fields[String(line[..<colon.lowerBound]), default: []].append(String(line[colon.upperBound...]))
    }
    if fields["compressed"] != nil || fields["armored"] != nil {
      print("skipped: compressed or armored")
      return 3
    }
    let file = Array(input[(split + emptyLine.count)...])
    var opened: [UInt8]?
    var said = ""
    for passphrase in fields["passphrase"] ?? [""] {
      do {
        opened = try Age.decrypt(file, passphrase: Array(passphrase.utf8))
        break
      } catch { said = "\(error)" }
    }
    let expect = fields["expect"]?.first ?? ""
    if expect == "success" {
      let digest = opened.map { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() }
      let asExpected = digest != nil && digest == fields["payload"]?.first
      print("expects success: \(asExpected ? "opened, with the payload it names" : "DIFFERS \(said)")")
      return asExpected ? 0 : 1
    }
    print("expects \(expect): \(opened == nil ? "refused, \(said)" : "OPENED, THOUGH IT SHOULD NOT")")
    return opened == nil ? 0 : 1
  }

  static func main() {
    let arguments = CommandLine.arguments.dropFirst()
    let passphrase = Array((ProcessInfo.processInfo.environment["PROBE_PASSPHRASE"] ?? "").utf8)
    let input = [UInt8](FileHandle.standardInput.readDataToEndOfFile())
    do {
      switch arguments.first {
      case "encrypt":
        let factor = arguments.dropFirst().first.flatMap { Int($0) } ?? 18
        FileHandle.standardOutput.write(Data(try Age.encrypt(input, passphrase: passphrase, workFactor: factor)))
      case "decrypt":
        FileHandle.standardOutput.write(Data(try Age.decrypt(input, passphrase: passphrase)))
      case "vector":
        exit(runVector(input))
      default:
        FileHandle.standardError.write(Data("usage: agefile encrypt FACTOR | decrypt | vector\n".utf8))
        exit(2)
      }
    } catch {
      FileHandle.standardError.write(Data("agefile: \(error)\n".utf8))
      exit(1)
    }
  }
}
