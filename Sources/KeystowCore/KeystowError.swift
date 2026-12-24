import Security

/// What can go wrong, each case with the exit code that decision 0003 gives it.
///
/// No message holds a value. A name, folder or field name that breaks the rules is not repeated either, since a value
/// passed by mistake where one of them belongs would otherwise be printed. A file's path is written so that it cannot
/// change how a terminal shows the message, since a directory in a repository that other people wrote may be named
/// anything.
public enum KeystowError: Error, Equatable, Sendable {
  /// A name that breaks the rules of decision 0002.
  case invalidName
  /// A folder that breaks the rules: a name, ending in `/`.
  case invalidFolder
  /// A field name that breaks the rules; it is not repeated.
  case invalidFieldName(reason: String)
  /// A field's contents that break the rules, under a valid field name.
  case invalidField(key: String, reason: String)
  /// A field assignment that is not `KEY=TEXT`; it is not repeated.
  case invalidAssignment
  /// An option, or a combination of arguments, that a command does not accept.
  case invalidUsage(reason: String)
  /// A prompt closed with no input.
  case cancelled
  /// A prompt that cannot be shown or cannot turn echo off.
  case promptUnavailable(reason: String)
  /// A reveal command while `KEYSTOW_NO_REVEAL` is set.
  case refused(reason: String)
  /// The item does not exist.
  case notFound(ItemName)
  /// The folder holds no item.
  case emptyFolder(Folder)
  /// The item has no `url` field to open.
  case noURL(ItemName)
  /// macOS could not open the URL.
  case openFailed
  /// The item exists already.
  case alreadyExists(ItemName)
  /// A value that is empty, holds a NUL character or is not UTF-8.
  case valueRefused(reason: String)
  /// The store cannot be opened, unlocked or created.
  case storeUnavailable(reason: String)
  /// The store is open while its keeper keeps no password for it any more.
  case passwordLost(path: String)
  /// The item's document is in a format this version cannot read.
  case unreadable(ItemName)
  /// A Keychain call failed in a way keystow does not expect.
  case keychain(operation: String, status: OSStatus)
  /// A write that did not read back as written.
  case notVerified(ItemName)
  /// keystow's configuration, or a declaration, that cannot be read: the file, the line when one is to blame, and why.
  case unreadableFile(path: String, line: Int?, reason: String)
  /// A file or a link of keystow's own that cannot be written or removed.
  case ownFileFailed(path: String, reason: String)
  /// `allow` found no declaration to allow: no repository here, or no `keystow.toml` at its root.
  case noDeclaration(reason: String)
  /// `link` found no `keystow` in `PATH` for the links to point at.
  case noKeystowInPath
  /// `export` was asked for a variant it cannot apply: the declaration lacks it, or the name is no variant's name.
  case noVariant(reason: String)
  /// `export` could not supply a `required` variable, and printed nothing.
  case requiredMissing([String])
  /// The file that a command was told to read does not exist.
  case noFile(path: String)
  /// `import` left lines of a dotenv file out; the rest was stored.
  case linesLeftOut(path: String, count: Int)
  /// The file that a command would write exists already.
  case fileExists(path: String)
  /// `backup` found no item in the store.
  case nothingToBackUp
  /// A backup's passphrase that breaks a value's rules or was not repeated the same.
  case passphraseRefused(reason: String)
  /// The passphrase does not open the backup that `restore` was given.
  case notOpened(path: String)
  /// The store's record of its keys, or its note of a replacement of the recovery key, is in a format this version
  /// cannot read.
  case keysRecordUnreadable
  /// The store's record of its keys, or its note of a replacement, did not read back as written or removed.
  case keysRecordNotVerified
  /// A value is to be protected in a store that has no recovery key yet.
  case noRecoveryKey
  /// A protected value is to be opened in a store that has no record of keys.
  case noKeysForThisMac
  /// The store's keys are not this Mac's own to use: another Mac's, or changed.
  case keysNotThisMacs
  /// The item is sealed to other keys than the store's.
  case sealedToOtherKeys(ItemName)
  /// What a protected item holds is no sealed value, or was changed after it was sealed.
  case sealedValueUnreadable(ItemName)
  /// Touch ID cannot be asked for.
  case touchIDUnavailable(TouchIDUnavailable)
  /// A Touch ID dialog was not approved.
  case notApproved(NotApproved)
  /// The Mac's keys were approved and refuse to work, as after fingers were added or removed.
  case keysRefused
  /// A recovery key that cannot be shown or typed where the command runs.
  case terminalNeeded(reason: String)
  /// The interface cannot write a value to the clipboard: AppKit does not load, or the pasteboard takes no value.
  case clipboardUnavailable(reason: String)
  /// A command's result cannot be written to standard output, as when it is closed.
  case outputUnwritable
  /// What was typed for a recovery key is none, or is not the key that was shown.
  case recoveryKeyRefused(reason: String)
  /// The store's record of its keys or its protected items changed while a command that replaces them ran.
  case tierChanged
  /// The item changed between the read that a command settled its write by and that write.
  case itemChanged(ItemName)
  /// The recovery key that was typed does not open the item.
  case notOpenedByRecoveryKey(ItemName)
  /// A backup's protected items are sealed to another recovery key than the store's.
  case otherRecoveryKey
  /// What a protected item holds was changed after it was sealed, or is no sealed value, as recovery finds it.
  case sealedValueDamaged(ItemName)

  /// The exit code of decision 0003.
  public var exitCode: Int32 {
    switch self {
    case .invalidName, .invalidFolder, .invalidFieldName, .invalidField, .invalidAssignment, .invalidUsage: 2
    case .cancelled, .notApproved: 3
    case .notFound, .emptyFolder, .noURL, .noDeclaration, .noVariant, .noFile, .nothingToBackUp: 4
    case .alreadyExists, .fileExists: 5
    case .valueRefused, .linesLeftOut, .passphraseRefused, .recoveryKeyRefused: 6
    case .storeUnavailable, .passwordLost, .unreadable, .keysRecordUnreadable, .noRecoveryKey, .noKeysForThisMac,
      .keysNotThisMacs, .sealedToOtherKeys, .sealedValueUnreadable, .touchIDUnavailable, .keysRefused,
      .otherRecoveryKey:
      7
    case .refused: 8
    case .requiredMissing: 10
    case .notOpened, .notOpenedByRecoveryKey, .sealedValueDamaged: 11
    case .keychain, .notVerified, .promptUnavailable, .openFailed, .unreadableFile, .ownFileFailed, .noKeystowInPath,
      .keysRecordNotVerified, .terminalNeeded, .clipboardUnavailable, .tierChanged, .itemChanged, .outputUnwritable:
      1
    }
  }

  /// The message for standard error.
  public var message: String {
    switch self {
    case .invalidName:
      "a name is parts separated by /, each made of letters, digits, '.', '_' and '-'"
    case .invalidFolder:
      "a folder is a name that ends in /"
    case .invalidFieldName(let reason):
      "a field name \(reason)"
    case .invalidField(let key, let reason):
      "field \(key): \(reason)"
    case .invalidAssignment:
      "a field is written KEY=TEXT, or KEY= to remove it"
    case .invalidUsage(let reason):
      reason
    case .cancelled:
      "cancelled"
    case .promptUnavailable(let reason):
      "nothing can be asked for at the terminal: \(reason)"
    case .refused(let reason):
      reason
    case .notFound(let name):
      "\(name): no such item"
    case .emptyFolder(let folder):
      "\(folder): the folder holds no item"
    case .noURL(let name):
      "\(name): the item has no url field to open"
    case .openFailed:
      "the URL cannot be opened"
    case .alreadyExists(let name):
      "\(name): the item exists already"
    case .valueRefused(let reason):
      "the value \(reason)"
    case .storeUnavailable(let reason):
      "the store is unavailable: \(reason)"
    case .passwordLost(let path):
      "run keystow backup now: the login keychain no longer keeps the store's password, so nothing opens the store "
        + "once it is locked, as logging out does; then move \(DisplayText.escaped(path)) away and run keystow restore, "
        + "which makes a new store"
    case .unreadable(let name):
      "\(name): the item is in a format this version of keystow cannot read"
    case .keychain(let operation, let status):
      "\(operation) failed: \(Self.describe(status))"
    case .notVerified(let name):
      "\(name): the item did not read back as written"
    case .unreadableFile(let path, let line?, let reason):
      "\(DisplayText.escaped(path)): line \(line): \(reason)"
    case .unreadableFile(let path, nil, let reason):
      "\(DisplayText.escaped(path)): \(reason)"
    case .ownFileFailed(let path, let reason):
      "\(DisplayText.escaped(path)): \(reason)"
    case .noDeclaration(let reason):
      reason
    case .noKeystowInPath:
      "PATH finds no keystow for the links to point at"
    case .noVariant(let reason):
      reason
    case .requiredMissing(let names):
      "nothing is printed: required and not supplied: \(names.map(DisplayText.escaped).joined(separator: ", "))"
    case .noFile(let path):
      "\(DisplayText.escaped(path)): no such file"
    case .linesLeftOut(let path, let count):
      "\(DisplayText.escaped(path)): \(count == 1 ? "1 line was" : "\(count) lines were") left out"
    case .fileExists(let path):
      "\(DisplayText.escaped(path)): the file exists already"
    case .nothingToBackUp:
      "the store holds no item to back up"
    case .passphraseRefused(let reason):
      "the passphrase \(reason)"
    case .notOpened(let path):
      "\(DisplayText.escaped(path)): the passphrase does not open this backup"
    case .keysRecordUnreadable:
      "the store's record of its keys is in a format this version of keystow cannot read"
    case .keysRecordNotVerified:
      "the store's record of its keys did not read back as written"
    case .noRecoveryKey:
      "the store has no recovery key yet, which a protected item needs: keystow rekey makes one"
    case .noKeysForThisMac:
      "the store has no keys for this Mac to open a protected item with: \(Self.recoverMakesKeys)"
    case .keysNotThisMacs:
      "the store's keys are another Mac's, or were changed: \(Self.recoverMakesKeys)"
    case .sealedToOtherKeys(let name):
      "\(name): the item is sealed to other keys than this Mac's: "
        + "keystow recover opens it with the recovery key and seals it to this Mac's"
    case .sealedValueUnreadable(let name):
      "\(name): what the item holds is not a sealed value that this Mac's keys open"
    case .touchIDUnavailable(let why):
      "Touch ID cannot be asked for: \(Self.describe(why))"
    case .notApproved(let why):
      "not approved: \(Self.describe(why))"
    case .keysRefused:
      "this Mac's keys no longer work, as after fingers were added or removed: \(Self.recoverMakesKeys)"
    case .terminalNeeded(let reason):
      reason
    case .clipboardUnavailable(let reason):
      "the clipboard cannot be written to: \(reason)"
    case .outputUnwritable:
      "the result cannot be written to standard output"
    case .recoveryKeyRefused(let reason):
      "the recovery key \(reason)"
    case .tierChanged:
      "the store's keys or its protected items changed meanwhile, so nothing is changed"
    case .itemChanged(let name):
      "\(name): the item changed meanwhile, so it is left as it is"
    case .notOpenedByRecoveryKey(let name):
      "\(name): the recovery key does not open the item"
    case .otherRecoveryKey:
      "the backup holds protected items, and its recovery key is another than the store's: "
        + "keystow rekey --existing gives the store the backup's key first"
    case .sealedValueDamaged(let name):
      "\(name): what the item holds was changed after it was sealed, and no key opens it"
    }
  }

  /// The way on for a store whose keys this Mac cannot use.
  private static let recoverMakesKeys = "keystow recover makes keys for this Mac, with the recovery key"

  /// Why Touch ID cannot be asked for, in words.
  private static func describe(_ why: TouchIDUnavailable) -> String {
    switch why {
    case .notInReach: "none is in reach"
    case .noFinger: "no finger is enrolled"
    case .lockedOut: "it is locked after tries that failed, until the Mac is unlocked with its password"
    case .other(let code): "macOS gave the code \(code)"
    }
  }

  /// Why a Touch ID dialog was not approved, in words.
  private static func describe(_ why: NotApproved) -> String {
    switch why {
    case .cancelled: "the Touch ID dialog was cancelled"
    case .unanswered: "the Touch ID dialog had no answer in \(TouchIDDialog.answerLimit) seconds"
    case .takenAway: "macOS took the Touch ID dialog away, as it does behind a locked screen"
    case .noMatch: "Touch ID met no finger that it knows"
    }
  }

  /// A Keychain status with Apple's message for it.
  static func describe(_ status: OSStatus) -> String {
    let message = SecCopyErrorMessageString(status, nil) as String? ?? "unknown error"
    return "\(status) \(message)"
  }
}
