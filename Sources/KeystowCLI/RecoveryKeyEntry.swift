import KeystowCore

/// A recovery key at the terminal (decision 0006): a new one, shown once on the terminal's alternate screen and typed
/// back, or one that exists, typed in. A recovery key is never read from standard input or a file, and never written
/// to standard output, to standard error or to a file.
enum RecoveryKeyEntry {
  /// How many times a key may be typed before the command gives up.
  static let tries = 3

  // The fixed phrases. None holds a key: only `screen(_:)` does, which the alternate screen alone shows.
  private static let noTerminal = "a recovery key is shown and typed at a terminal, and standard input is none"
  private static let noAlternateScreen =
    "this terminal cannot show a recovery key once: TERM names none that has an alternate screen"
  private static let typeBackPrompt = "Type the key to go on: "
  private static let notThisKey = "What was typed is not this key.\n\n"
  private static let notTypedBack = "was not typed back as it was shown, so nothing is changed"
  private static let typeInPrompt = "Recovery key: "
  private static let anotherPrompt = "Another recovery key, or Return to go on without one: "
  private static let replacePrompt = "Another recovery key, or Return to replace them all the same: "
  private static let mistyped = "A character of that key is wrong, missing or added. "
  private static let notAKey = "That is not written as a recovery key is. "
  private static let notTypedIn = "was not typed in as one is written, so nothing is changed"

  /// Throws unless a recovery key can be typed where the command runs: at a terminal, which standard input must be.
  /// With `showing`, the terminal must also be able to show a key once, on its alternate screen, which a terminal
  /// that names itself `dumb`, or not at all, has none of.
  static func requireTerminal(showing: Bool, _ context: Context) throws {
    guard context.input.isTerminal else { throw KeystowError.terminalNeeded(reason: noTerminal) }
    guard showing else { return }
    guard context.hasAlternateScreen else { throw KeystowError.terminalNeeded(reason: noAlternateScreen) }
  }

  /// A new recovery key, once its owner has typed it back: the key is shown on the alternate screen, and after a try
  /// that fails it is shown again. Throws `KeystowError.recoveryKeyRefused` after the last try, and
  /// `KeystowError.cancelled` for a prompt that is closed.
  static func made(_ context: Context) throws -> RecoveryKey {
    let key = try RecoveryKey()
    var text = screen(key)
    for _ in 0..<tries {
      switch try context.input.show(text, prompt: typeBackPrompt) {
      case .cancelled: throw KeystowError.cancelled
      case .line(let line):
        if (try? RecoveryKey(text: String(decoding: line, as: UTF8.self)))?.text == key.text { return key }
      case .severalLines, .controlCharacter: break
      }
      text = notThisKey + screen(key)
    }
    throw KeystowError.recoveryKeyRefused(reason: notTypedBack)
  }

  /// A recovery key that exists, as its owner types it in at a prompt that does not echo. After a try that is no
  /// key, the prompt says why and asks again. Throws `KeystowError.recoveryKeyRefused` after the last try, and
  /// `KeystowError.cancelled` for a prompt that is closed.
  static func typedIn(_ context: Context) throws -> RecoveryKey {
    // An empty line is a try that fails here, so the answer is never that there is no key.
    guard let key = try typed(context, asking: typeInPrompt, takingNone: false) else {
      throw KeystowError.recoveryKeyRefused(reason: notTypedIn)
    }
    return key
  }

  /// One more recovery key, typed in as ``typedIn(_:)`` has it, or `nil` for an empty line, by which its owner goes
  /// on without one. With `replacingThisMacsKeys` the prompt says that going on replaces keys that may still be of use.
  static func another(_ context: Context, replacingThisMacsKeys: Bool) throws -> RecoveryKey? {
    try typed(context, asking: replacingThisMacsKeys ? replacePrompt : anotherPrompt, takingNone: true)
  }

  /// The key that is typed at the prompt `question` in ``tries`` tries, or `nil` for an empty line when `takingNone`.
  private static func typed(_ context: Context, asking question: String, takingNone: Bool) throws -> RecoveryKey? {
    var prompt = question
    for _ in 0..<tries {
      switch try context.input.prompt(prompt) {
      case .cancelled: throw KeystowError.cancelled
      case .line(let line):
        if takingNone, line.isEmpty { return nil }
        do {
          return try RecoveryKey(text: String(decoding: line, as: UTF8.self))
        } catch RecoveryKey.Failure.mistyped {
          prompt = mistyped + question
        } catch {
          prompt = notAKey + question
        }
      case .severalLines, .controlCharacter: prompt = notAKey + question
      }
    }
    throw KeystowError.recoveryKeyRefused(reason: notTypedIn)
  }

  /// What the alternate screen shows of a new key: its private half, and what it is for.
  private static func screen(_ key: RecoveryKey) -> String {
    """
    The recovery key of this store:

      \(key.text)

    It opens every protected item without this Mac and without Touch ID.
    keystow shows it this once and keeps it nowhere, so keep a copy of it
    that is not on this Mac.


    """
  }
}
