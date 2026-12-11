// For decision 0006: keystow's own code for the Mac's keys, compiled from Sources/KeystowCore by keys.zsh behind a
// small command line, and run on this Mac's Secure Enclave as far as that goes with nobody there. Every context is
// forbidden to show a dialog, so nothing here can ask for Touch ID: where keystow would ask, this fails instead. The
// keys are made for one run, and what restores them lies in a directory that the caller removes, so they are gone
// afterwards. The one value is made up, and no keychain is touched.
// Usage: keys state                       (whether Touch ID can be asked for)
//        keys make DIRECTORY              (makes the two keys and writes what restores them)
//        keys own DIRECTORY VARIANT       (whether the keys are this Mac's own, with the bytes changed as VARIANT
//                                          says: asmade, bit:<percent>, half, empty, swapped, random)
//        keys open DIRECTORY              (seals a value to the keys and opens it with nobody to ask)
import CryptoKit
import Foundation
import LocalAuthentication

struct Refusal: Error, CustomStringConvertible {
  let description: String
}

@main
enum Keys {
  static func say(_ text: String) { FileHandle.standardOutput.write(Data((text + "\n").utf8)) }

  /// What `body` fails with, as the domain and the code of its error, which do not depend on the language of the
  /// Mac.
  static func failure(of body: () throws -> Void) -> String {
    do {
      try body()
      return "it worked"
    } catch {
      let bridged = error as NSError
      return "\(bridged.domain) \(bridged.code)"
    }
  }

  /// What restoring each key and one private operation of it fail with, under a context that may show no dialog:
  /// what `SecureEnclaveKeys` reads to tell whose keys the bytes are. The program asks CryptoKit itself here, since
  /// keystow's code keeps the errors to itself.
  static func refusals(_ representations: MacKeyRepresentations) -> String {
    let context = LAContext()
    context.interactionNotAllowed = true
    let curve = failure {
      let key = try SecureEnclave.P256.KeyAgreement.PrivateKey(
        dataRepresentation: Data(representations.curve), authenticationContext: context)
      _ = try key.sharedSecretFromKeyAgreement(with: P256.KeyAgreement.PrivateKey().publicKey)
    }
    let lattice = failure {
      let key = try SecureEnclave.MLKEM768.PrivateKey(
        dataRepresentation: Data(representations.lattice), authenticationContext: context)
      _ = try key.decapsulate(try key.publicKey.encapsulate().encapsulated)
    }
    return "the P-256 key: \(curve); the ML-KEM-768 key: \(lattice)"
  }

  static func milliseconds(since start: UInt64) -> String {
    String(format: "%.1f ms", Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
  }

  static func curveFile(_ directory: String) -> URL { URL(fileURLWithPath: directory).appendingPathComponent("p256") }
  static func latticeFile(_ directory: String) -> URL {
    URL(fileURLWithPath: directory).appendingPathComponent("mlkem768")
  }

  /// What restores the keys of `directory`, changed as `variant` says.
  static func representations(in directory: String, _ variant: String) throws -> MacKeyRepresentations {
    let curve = [UInt8](try Data(contentsOf: curveFile(directory)))
    let lattice = [UInt8](try Data(contentsOf: latticeFile(directory)))
    func changed(_ bytes: [UInt8], percent: Int) -> [UInt8] {
      var copy = bytes
      copy[min(copy.count - 1, copy.count * percent / 100)] ^= 0x01
      return copy
    }
    if variant == "asmade" { return MacKeyRepresentations(curve: curve, lattice: lattice) }
    if variant.hasPrefix("bit:"), let percent = Int(variant.dropFirst(4)) {
      return MacKeyRepresentations(
        curve: changed(curve, percent: percent), lattice: changed(lattice, percent: percent))
    }
    if variant == "half" {
      return MacKeyRepresentations(
        curve: Array(curve.prefix(curve.count / 2)), lattice: Array(lattice.prefix(lattice.count / 2)))
    }
    if variant == "empty" { return MacKeyRepresentations(curve: [], lattice: []) }
    if variant == "swapped" { return MacKeyRepresentations(curve: lattice, lattice: curve) }
    if variant == "random" {
      var generator = SystemRandomNumberGenerator()
      let noise = { (count: Int) in (0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) } }
      return MacKeyRepresentations(curve: noise(curve.count), lattice: noise(lattice.count))
    }
    throw Refusal(description: "no such variant")
  }

  static func main() {
    let arguments = Array(CommandLine.arguments.dropFirst())
    let keys = SecureEnclaveKeys.askingNobody
    do {
      switch (arguments.first, arguments.count) {
      case ("state", 1):
        say(keys.touchIDUnavailable().map { "Touch ID cannot be asked for: \($0)" } ?? "Touch ID can be asked for")
      case ("make", 2):
        let start = DispatchTime.now().uptimeNanoseconds
        let made = try keys.make()
        say(
          "made the two keys in \(milliseconds(since: start)), with no dialog: "
            + "\(made.curve.count) and \(made.lattice.count) bytes restore them")
        try Data(made.curve).write(to: curveFile(arguments[1]))
        try Data(made.lattice).write(to: latticeFile(arguments[1]))
      case ("own", 3):
        let changed = try representations(in: arguments[1], arguments[2])
        // Restoring alone gives the public halves, and asks nothing of the Secure Enclave.
        let restores = (try? keys.publicKeys(of: changed)) != nil
        let start = DispatchTime.now().uptimeNanoseconds
        let own = keys.areOwn(changed)
        say(
          "\(arguments[2]): \(restores ? "restores" : "does not restore"), and is "
            + "\(own ? "this Mac's own" : "not this Mac's own"), said in \(milliseconds(since: start))")
        say("  \(refusals(changed))")
      case ("open", 2):
        let made = try representations(in: arguments[1], "asmade")
        let sealed = try SealedValue.seal(
          try SecretValue(Array("not-a-real-value".utf8)), to: try keys.publicKeys(of: made),
          recovery: try RecoveryKey().recipient)
        say(
          "sealed a value to the keys, with no dialog: by its tag it is theirs: \(sealed.isSealed(to: try keys.publicKeys(of: made)))"
        )
        let start = DispatchTime.now().uptimeNanoseconds
        do {
          _ = try keys.open([sealed], with: made, reason: "run a check with nobody there")
          say("THE VALUE OPENED WITH NOBODY ASKED")
        } catch {
          say("with nobody to ask, the value did not open: \(error), said in \(milliseconds(since: start))")
        }
      default:
        say("usage: keys state | make DIRECTORY | own DIRECTORY VARIANT | open DIRECTORY")
        exit(2)
      }
    } catch {
      say("failed: \(error)")
      exit(1)
    }
  }
}
