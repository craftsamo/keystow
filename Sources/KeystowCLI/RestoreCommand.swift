import ArgumentParser
import KeystowCore

/// `keystow restore FILE`, a write command: stores the items of a backup, which it opens with a passphrase when it
/// is an age file (decision 0005). It takes values in and prints none, so `KEYSTOW_NO_REVEAL` does not refuse it.
/// A protected item is stored as the backup holds it, sealed, and a store that has no record of keys takes the
/// backup's, so nothing is opened and no Touch ID is asked for (decision 0006).
struct RestoreCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "restore",
    abstract: "Store the items of a backup.")

  @Argument(help: "The backup to read.")
  var file: String

  @Flag(help: "Replace the items that exist already with the backup's.")
  var replace = false

  // The reasons a file that begins as an age file is refused. Each is a fixed phrase: none holds anything of the
  // file or of the passphrase.
  private static let armored = "it is an armored age file, and keystow reads the binary form"
  private static let notOnePassphrase = "it is not encrypted to one passphrase"
  private static let workFactorTooLarge =
    "its work factor is above \(AgeFile.largestWorkFactor), the most that keystow opens"
  private static let malformedHeader = "its header is not one that the age format allows"
  private static let damaged = "it was changed or cut short after it was written"
  private static let outOfMemory = "there is not enough memory to open it"
  private static let nothingToRestore = "no item to restore"
  private static let recoverMakesKeys = "keystow recover makes keys for this Mac, with the recovery key"

  func run() throws {
    let context = Context.running
    let path = context.absolutePath(file)
    guard let bytes = try FileContents.read(path, maximumSize: BackupDocument.maximumFileSize) else {
      throw KeystowError.noFile(path: path)
    }
    let document = AgeFile.isAgeFile(bytes) ? try open(bytes, path: path, context) : bytes
    let backup = try decode(document, path: path)
    let items = backup.items
    guard !items.isEmpty else {
      context.streams.error("keystow: \(DisplayText.escaped(path)): \(Self.nothingToRestore)\n")
      return
    }

    let store = try context.makeStore()
    let protected = Set(items.filter { $0.document.exposure == .protected }.map(\.name))
    // A store has one recovery key, which opens every protected value that it holds. Protected items that are
    // sealed to another would be out of its reach, so they are refused before anything is written.
    if !protected.isEmpty, let own = try store.protectionRecord(), own.recovery != backup.protection?.recovery {
      throw KeystowError.otherRecoveryKey
    }
    let entries = items.map { ItemsToWrite.Entry(name: $0.name, value: $0.value, document: $0.document) }
    let before = try ItemsToWrite(entries: entries, protection: backup.protection)
      .write(to: store, replacing: replace, context)
    let names = before.union(items.map(\.name))
    for item in items {
      report(missingReferenceNotices(item.document.references, of: item.name, among: names), to: context.streams)
    }
    let count = items.count
    context.streams.error(
      "keystow: restored \(count) \(count == 1 ? "item" : "items") from \(DisplayText.escaped(path))\n")
    try noteWhatThisMacCannotOpen(of: protected, in: store, context)
  }

  /// Says on standard error how many of the protected items that were restored this Mac's keys do not open, as on a
  /// Mac other than the one that made the backup, and that `keystow recover` is the way on. It asks for nothing.
  private func noteWhatThisMacCannotOpen(of restored: Set<ItemName>, in store: Store, _ context: Context) throws {
    guard !restored.isEmpty else { return }
    let closed = try context.protection(of: store).unopenable(
      among: try store.items().filter { restored.contains($0.name) })
    guard !closed.isEmpty else { return }
    let count = closed.count
    context.streams.error(
      "keystow: this Mac's keys do not open \(count) protected \(count == 1 ? "item" : "items") of the backup: "
        + "\(Self.recoverMakesKeys)\n")
  }

  /// The document that the age file `file` holds. Its header is checked before a passphrase is asked for, so that a
  /// file that no passphrase opens is refused without one. A passphrase that does not open it is the exit code 11.
  private func open(_ file: [UInt8], path: String, _ context: Context) throws -> [UInt8] {
    do {
      try AgeFile.checkHeader(file)
      let passphrase = try readPassphrase(confirming: false, context)
      return try AgeFile.open(file, passphrase: passphrase)
    } catch let failure as AgeFile.Failure {
      throw Self.error(for: failure, path: path)
    }
  }

  /// What `document` holds, or the error that says why the file at `path` is no backup that this version restores.
  private func decode(_ document: [UInt8], path: String) throws -> BackupDocument.Contents {
    do {
      return try BackupDocument.decode(document)
    } catch let refusal as BackupDocument.Refusal {
      throw KeystowError.unreadableFile(path: path, line: nil, reason: refusal.reason)
    }
  }

  /// The error for `failure`, an age file at `path` that was not opened.
  private static func error(for failure: AgeFile.Failure, path: String) -> KeystowError {
    let reason: String
    switch failure {
    case .wrongPassphrase: return .notOpened(path: path)
    case .armored: reason = armored
    case .notOnePassphrase: reason = notOnePassphrase
    case .workFactorTooLarge: reason = workFactorTooLarge
    case .malformedHeader: reason = malformedHeader
    case .damaged: reason = damaged
    case .outOfMemory: reason = outOfMemory
    }
    return .unreadableFile(path: path, line: nil, reason: reason)
  }
}
