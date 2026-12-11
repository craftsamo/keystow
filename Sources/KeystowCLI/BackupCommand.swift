import ArgumentParser
import KeystowCore

/// `keystow backup FILE`, a reveal command: writes every item, with its value, to a new file, encrypted to a
/// passphrase or as it is (decision 0005). A protected item is written as the store keeps it, sealed, with the
/// store's record of its keys, so a backup asks for no Touch ID and its passphrase opens no protected value
/// (decision 0006).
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
      guard item.document != nil else { throw KeystowError.unreadable(item.name) }
    }
    // A sealed value goes with the record of the keys that it is sealed to. A store that holds protected items and
    // no record would make a backup that restores nowhere, which shows before a passphrase is asked for.
    let record = try store.protectionRecord()
    try requireRecord(record, for: listed.compactMap(\.document))

    var passphrase: [UInt8]?
    if !plaintext { passphrase = try readPassphrase(confirming: true, context) }

    var bytes = BackupDocument.encode(try reveal(listed, from: store, record: record), protection: record)
    if let passphrase { bytes = try seal(bytes, to: passphrase, path: path, context) }
    guard bytes.count <= BackupDocument.maximumFileSize else {
      throw KeystowError.ownFileFailed(path: path, reason: Self.tooLarge)
    }
    try NewFile.write(bytes, to: path)
    let count = listed.count
    context.streams.error(
      "keystow: wrote \(count) \(count == 1 ? "item" : "items") to \(DisplayText.escaped(path))\n")
  }

  /// Throws unless the store has a `record` of its keys, or none of `documents` is a protected item's.
  private func requireRecord(_ record: ProtectionRecord?, for documents: [ItemDocument]) throws {
    guard record != nil || !documents.contains(where: { $0.exposure == .protected }) else {
      throw KeystowError.noKeysForThisMac
    }
  }

  /// Each of `listed` with the document and the data of one read, so that the exposure written is the one of the
  /// data written: a value, or for a protected item its sealed value, which must be one, since a backup is whole.
  /// The dates are the listing's.
  private func reveal(_ listed: [StoredItem], from store: Store, record: ProtectionRecord?) throws
    -> [(item: StoredItem, value: SecretValue)]
  {
    try listed.map { item in
      let (document, data) = try store.reveal(item.name)
      if document.exposure == .protected {
        try requireRecord(record, for: [document])
        _ = try Protection.sealedValue(of: item.name, in: data)
      }
      let revealed = StoredItem(name: item.name, document: document, created: item.created, modified: item.modified)
      return (item: revealed, value: data)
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
