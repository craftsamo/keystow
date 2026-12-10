import ArgumentParser
import KeystowCore

/// `keystow backup FILE`, a reveal command: writes every item, with its value, to a new file, encrypted to a
/// passphrase or as it is (decision 0005).
struct BackupCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "backup",
    abstract: "Write every item to a new file, encrypted to a passphrase.")

  @Argument(help: "The file to write, which must not exist yet.")
  var file: String

  @Flag(help: "Write the items as they are, with no passphrase.")
  var plaintext = false

  // The reasons this file gives. Each is a fixed phrase: none holds a value or a passphrase.
  private static let tooLarge =
    "the backup would be larger than the \(BackupDocument.maximumFileSize) bytes that restore reads"
  private static let notEnoughMemory = "there is not enough memory to encrypt the backup"

  func run() throws {
    let context = Context.running
    try context.refuseWhileNotRevealing()
    let path = context.absolutePath(file)
    guard !NewFile.isTaken(path) else { throw KeystowError.fileExists(path: path) }

    let store = try context.makeStore()
    let listed = try store.items()
    guard !listed.isEmpty else { throw KeystowError.nothingToBackUp }
    for item in listed {
      guard let document = item.document else { throw KeystowError.unreadable(item.name) }
      guard document.exposure != .protected else { throw KeystowError.protected(item.name) }
    }

    var passphrase: [UInt8]?
    if !plaintext { passphrase = try readPassphrase(confirming: true, context) }

    var bytes = BackupDocument.encode(try reveal(listed, from: store))
    if let passphrase { bytes = try seal(bytes, to: passphrase, path: path, context) }
    guard bytes.count <= BackupDocument.maximumFileSize else {
      throw KeystowError.ownFileFailed(path: path, reason: Self.tooLarge)
    }
    try NewFile.write(bytes, to: path)
    let count = listed.count
    context.streams.error(
      "keystow: wrote \(count) \(count == 1 ? "item" : "items") to \(DisplayText.escaped(path))\n")
  }

  /// Each of `listed` with the document and value of one read, so that the exposure checked is the one of the value
  /// written. The dates are the listing's.
  private func reveal(_ listed: [StoredItem], from store: Store) throws -> [(item: StoredItem, value: SecretValue)] {
    try listed.map { item in
      let (document, value) = try store.reveal(item.name)
      guard document.exposure != .protected else { throw KeystowError.protected(item.name) }
      let revealed = StoredItem(name: item.name, document: document, created: item.created, modified: item.modified)
      return (item: revealed, value: value)
    }
  }

  /// `bytes` as an age file for `passphrase`; a work factor that asks for more memory than there is fails the backup.
  private func seal(_ bytes: [UInt8], to passphrase: [UInt8], path: String, _ context: Context) throws -> [UInt8] {
    do {
      return try AgeFile.seal(bytes, passphrase: passphrase, workFactor: context.backupWorkFactor)
    } catch AgeFile.Failure.outOfMemory {
      throw KeystowError.ownFileFailed(path: path, reason: Self.notEnoughMemory)
    }
  }
}
