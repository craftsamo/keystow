// For decision 0006: keystow's own code for sealed values, compiled from Sources/KeystowCore by check.zsh behind a
// small command line, so that the `age` program can be set against it. Every value is made up, and so is every key:
// a recovery key that this program makes guards nothing, and is written to a file only so that `age` can read it,
// where keystow shows a recovery key once and keeps it nowhere. The keys that stand for a Mac's are keys of software,
// made for one run and thrown away, so no Secure Enclave and no Touch ID is asked for anything.
// Usage: sealed newkey IDENTITY_FILE             (makes a recovery key, writes it as age-keygen does, prints its
//                                                 public half)
//        sealed recipient IDENTITY_FILE          (prints the public half of the key in the file)
//        sealed seal RECIPIENT < value > sealed  (seals standard input to keys of software and to RECIPIENT)
//        sealed open IDENTITY_FILE < sealed      (opens a sealed value with the recovery key)
//        sealed openage IDENTITY_FILE < file     (opens an armored file that `age` wrote for the key alone)
import CryptoKit
import Foundation

struct Refusal: Error, CustomStringConvertible {
  let description: String
}

@main
enum Sealed {
  static func input() -> [UInt8] { [UInt8](FileHandle.standardInput.readDataToEndOfFile()) }

  static func output(_ bytes: [UInt8]) { FileHandle.standardOutput.write(Data(bytes)) }

  /// The key in an identity file as `age-keygen` writes one: the first line that is no comment.
  static func key(in path: String) throws -> RecoveryKey {
    let text = try String(contentsOfFile: path, encoding: .utf8)
    guard let line = text.split(separator: "\n").first(where: { !$0.hasPrefix("#") }) else {
      throw Refusal(description: "no identity in the file")
    }
    return try RecoveryKey(text: String(line))
  }

  static func main() {
    let arguments = Array(CommandLine.arguments.dropFirst())
    do {
      switch (arguments.first, arguments.count) {
      case ("newkey", 2):
        let key = try RecoveryKey()
        let file = "# public key: \(key.recipient.text)\n\(key.text)\n"
        guard
          FileManager.default.createFile(
            atPath: arguments[1], contents: Data(file.utf8), attributes: [.posixPermissions: 0o600])
        else { throw Refusal(description: "the identity file cannot be written") }
        print(key.recipient.text)
      case ("recipient", 2):
        print(try key(in: arguments[1]).recipient.text)
      case ("seal", 2):
        let keys = MacPublicKeys(
          curve: P256.KeyAgreement.PrivateKey().publicKey, lattice: try MLKEM768.PrivateKey.generate().publicKey)
        let sealed = try SealedValue.seal(
          try SecretValue(input()), to: keys, recovery: try RecoveryRecipient(text: arguments[1]))
        output(Array(sealed.text.utf8))
      case ("open", 2):
        let sealed = try SealedValue(text: String(decoding: input(), as: UTF8.self))
        output(try sealed.open(with: try key(in: arguments[1])).data)
      case ("openage", 2):
        // What `age` wrote has one stanza, for the recovery key, so it is no sealed value of keystow's. The same
        // parts open it: the armor, the header, the stanza and the payload.
        let file = try AgeArmor.decode(input())
        let header = try AgeHeader(parsing: file)
        let recoveryKey = try key(in: arguments[1])
        guard
          let fileKey = try header.stanzas.lazy.compactMap({ try RecoveryStanza.unwrap($0, with: recoveryKey) }).first
        else { throw Refusal(description: "no stanza opens for the key") }
        guard header.isAuthentic(in: file, fileKey: fileKey) else {
          throw Refusal(description: "the MAC does not hold")
        }
        output(try AgePayload.open(file[header.payloadStart...], fileKey: fileKey))
      default:
        FileHandle.standardError.write(
          Data("usage: sealed newkey FILE | recipient FILE | seal RECIPIENT | open FILE | openage FILE\n".utf8))
        exit(2)
      }
    } catch {
      FileHandle.standardError.write(Data("sealed: \(error)\n".utf8))
      exit(1)
    }
  }
}
