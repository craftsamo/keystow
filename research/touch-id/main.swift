// A prototype for decision 0006, not part of keystow. It seals made-up values as format.swift has them, to two keys
// that it makes in this Mac's Secure Enclave and to a recovery key, and opens them each way: with Touch ID, which
// guided.swift measures with the owner of the Mac at it, and with the recovery key alone. It touches no keychain:
// what restores its keys, its recovery key and its values lie in the directory it is given, which the caller removes.
// Usage: probe selftest
//        probe setup DIRECTORY
//        probe guided DIRECTORY RESULTS_FILE
//        probe recover DIRECTORY
import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// Says `text` on standard output.
func say(_ text: String = "") {
  FileHandle.standardOutput.write(Data((text + "\n").utf8))
}

func milliseconds(since start: UInt64) -> Double {
  Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
}

func format(_ milliseconds: Double) -> String { String(format: "%.1f ms", milliseconds) }

/// What a run works with: values that stand for secrets and are none, and which of the two builds it is.
enum Probe {
  static let values = (1...3).map { Array("not-a-real-value-\($0)".utf8) }
  /// The characters of a recovery key's private half, `AGE-SECRET-KEY-PQ-1…`.
  static let identityLength = 77

  /// `run.zsh` builds the program twice, so that keys which one build made are used by another, as an upgrade of
  /// keystow would use them.
  #if REBUILT
    static let build = "the rebuilt program"
  #else
    static let build = "the program as first built"
  #endif
}

/// The files of a run, in the directory that the caller made for it.
struct Files {
  let directory: URL

  var curveKey: URL { directory.appendingPathComponent("mac-p256.key") }
  var latticeKey: URL { directory.appendingPathComponent("mac-mlkem768.key") }
  var identity: URL { directory.appendingPathComponent("recovery-identity.txt") }
  func value(_ number: Int) -> URL { directory.appendingPathComponent("value-\(number).age") }
}

/// The two keys of the Secure Enclave that a Mac's stanza is for.
struct MacKeys {
  let curve: SecureEnclave.P256.KeyAgreement.PrivateKey
  let lattice: SecureEnclave.MLKEM768.PrivateKey

  /// What the keys ask for before they work: Touch ID, with a finger that is enrolled now, and no password in its
  /// place.
  static func accessControl() throws -> SecAccessControl {
    var error: Unmanaged<CFError>?
    guard
      let control = SecAccessControlCreateWithFlags(
        kCFAllocatorDefault, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        [.privateKeyUsage, .biometryCurrentSet], &error)
    else { throw error?.takeRetainedValue() ?? FormatError(description: "no access control") }
    return control
  }

  /// Restores the keys from what `files` keep of them, to work under `context`. Restoring asks for nothing.
  init(_ files: Files, under context: LAContext) throws {
    curve = try SecureEnclave.P256.KeyAgreement.PrivateKey(
      dataRepresentation: try Data(contentsOf: files.curveKey), authenticationContext: context)
    lattice = try SecureEnclave.MLKEM768.PrivateKey(
      dataRepresentation: try Data(contentsOf: files.latticeKey), authenticationContext: context)
  }
}

/// With software keys in place of the Secure Enclave's: the format opens for each of its two stanzas and for
/// nothing else.
func selfTest() throws {
  let curve = P256.KeyAgreement.PrivateKey()
  let lattice = try MLKEM768.PrivateKey.generate()
  let recovery = try XWingMLKEM768X25519.PrivateKey.generate()
  let value = Probe.values[0]
  let sealed = try SealedValue.seal(value) { fileKey in
    [
      try MacStanza.wrap(fileKey, curve: curve.publicKey, lattice: lattice.publicKey),
      try RecoveryStanza.wrap(fileKey, to: recovery.publicKey),
    ]
  }

  func openForMac(_ curve: P256.KeyAgreement.PrivateKey, _ lattice: MLKEM768.PrivateKey, _ text: String) throws
    -> [UInt8]
  {
    var timing = MacStanza.Timing()
    return try SealedValue.open(text) { stanzas in
      try MacStanza.unwrap(
        SealedValue.stanza(MacStanza.type, among: stanzas), curve: curve, lattice: lattice, timing: &timing)
    }
  }
  func openForRecovery(_ key: XWingMLKEM768X25519.PrivateKey, _ text: String) throws -> [UInt8] {
    try SealedValue.open(text) { stanzas in
      try RecoveryStanza.unwrap(SealedValue.stanza(RecoveryStanza.type, among: stanzas), with: key)
    }
  }
  func check(_ holds: Bool, _ what: String) throws {
    guard holds else { throw FormatError(description: "the self-test failed: \(what)") }
    say("  \(what)")
  }

  let lines = sealed.split(separator: "\n").map(String.init)
  say("a value of \(value.count) bytes, sealed as \(sealed.utf8.count) bytes of text in \(lines.count) lines:")
  try check(try openForMac(curve, lattice, sealed) == value, "the Mac's two keys open it")
  try check(try openForRecovery(recovery, sealed) == value, "the recovery key opens it")
  try check((try? openForMac(P256.KeyAgreement.PrivateKey(), lattice, sealed)) == nil, "another P-256 key does not")
  try check((try? openForMac(curve, try MLKEM768.PrivateKey.generate(), sealed)) == nil, "another ML-KEM key does not")
  try check(
    (try? openForRecovery(try XWingMLKEM768X25519.PrivateKey.generate(), sealed)) == nil,
    "another recovery key does not")

  // One character of the armored text changed, in the header and in the payload.
  func changed(line index: Int) -> String {
    var copy = lines
    let first = copy[index].removeFirst()
    copy[index] = (first == "A" ? "B" : "A") + copy[index]
    return copy.joined(separator: "\n") + "\n"
  }
  try check(
    (try? openForRecovery(recovery, changed(line: 2))) == nil, "a header with one character changed does not open")
  try check(
    (try? openForRecovery(recovery, changed(line: lines.count - 2))) == nil,
    "a payload with one character changed does not open")

  let identity = RecoveryKey.identity(of: recovery)
  let restored = try RecoveryKey.key(fromIdentity: identity)
  try check(
    identity.count == Probe.identityLength
      && restored.publicKey.rawRepresentation == recovery.publicKey.rawRepresentation,
    "the recovery key's private half is \(identity.count) characters, and reads back as the same key")
  say("  its public half is \(RecoveryKey.recipient(of: recovery).count) characters")
}

/// Makes the keys and seals the values. Nothing here asks for Touch ID: a key is made, and a value is sealed to
/// public halves, without an approval.
func setUp(_ files: Files) throws {
  guard SecureEnclave.isAvailable else { throw FormatError(description: "this Mac has no Secure Enclave") }
  let control = try MacKeys.accessControl()
  var start = DispatchTime.now().uptimeNanoseconds
  let curve = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: control)
  say(
    "made a P-256 key in the Secure Enclave in \(format(milliseconds(since: start))): "
      + "\(curve.dataRepresentation.count) bytes restore it")
  start = DispatchTime.now().uptimeNanoseconds
  let lattice = try SecureEnclave.MLKEM768.PrivateKey(accessControl: control)
  say(
    "made an ML-KEM-768 key in the Secure Enclave in \(format(milliseconds(since: start))): "
      + "\(lattice.dataRepresentation.count) bytes restore it")
  try curve.dataRepresentation.write(to: files.curveKey)
  try lattice.dataRepresentation.write(to: files.latticeKey)

  // keystow would show the private half once and keep it nowhere. The prototype's key guards nothing, and lies in
  // the throwaway directory for `age` to read, as `age-keygen` writes one.
  let recovery = try XWingMLKEM768X25519.PrivateKey.generate()
  let identityFile = "# public key: \(RecoveryKey.recipient(of: recovery))\n\(RecoveryKey.identity(of: recovery))\n"
  FileManager.default.createFile(
    atPath: files.identity.path, contents: Data(identityFile.utf8), attributes: [.posixPermissions: 0o600])

  for (index, value) in Probe.values.enumerated() {
    start = DispatchTime.now().uptimeNanoseconds
    let sealed = try SealedValue.seal(value) { fileKey in
      [
        try MacStanza.wrap(fileKey, curve: curve.publicKey, lattice: lattice.publicKey),
        try RecoveryStanza.wrap(fileKey, to: recovery.publicKey),
      ]
    }
    let time = milliseconds(since: start)
    try Data(sealed.utf8).write(to: files.value(index + 1))
    say("value \(index + 1): sealed in \(format(time)) as \(sealed.utf8.count) bytes of text, with no dialog")
  }
}

/// Opens every value with the recovery key alone: no key of the Mac, and no Touch ID.
func recover(_ files: Files) throws {
  let text = try String(contentsOf: files.identity, encoding: .utf8)
  guard let identity = text.split(separator: "\n").first(where: { !$0.hasPrefix("#") }) else {
    throw FormatError(description: "no identity in the file")
  }
  let key = try RecoveryKey.key(fromIdentity: String(identity))
  for (index, value) in Probe.values.enumerated() {
    let sealed = try String(contentsOf: files.value(index + 1), encoding: .utf8)
    let opened = try SealedValue.open(sealed) { stanzas in
      try RecoveryStanza.unwrap(SealedValue.stanza(RecoveryStanza.type, among: stanzas), with: key)
    }
    guard opened == value else { throw FormatError(description: "value \(index + 1) is not what was sealed") }
  }
  say("the recovery key alone opens all \(Probe.values.count) values")
}

let arguments = Array(CommandLine.arguments.dropFirst())
do {
  switch (arguments.first, arguments.count) {
  case ("selftest", 1):
    try selfTest()
  case ("setup", 2):
    try setUp(Files(directory: URL(fileURLWithPath: arguments[1])))
  case ("guided", 3):
    try guided(Files(directory: URL(fileURLWithPath: arguments[1])), resultsPath: arguments[2])
  case ("recover", 2):
    try recover(Files(directory: URL(fileURLWithPath: arguments[1])))
  default:
    say("usage: probe selftest | setup DIRECTORY | guided DIRECTORY RESULTS_FILE | recover DIRECTORY")
    exit(2)
  }
} catch {
  say("failed: \(error)")
  exit(1)
}
