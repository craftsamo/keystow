import KeystowCore

/// The fixed phrases of the passphrase prompts and of their refusals.
private enum PassphraseText {
  static let prompt = "Passphrase for the backup: "
  static let repeatPrompt = "The same passphrase again: "
  static let severalLines = "came as several lines at the prompt"
  static let controlCharacter =
    "came with a control character at the prompt, such as an arrow key adds; "
    + "a passphrase that holds one comes on standard input"
  static let notRepeated = "was not repeated the same"
}

/// A backup's passphrase (decision 0005): from a prompt that does not echo when standard input is a terminal, asked
/// for a second time when `confirming`, and otherwise from standard input, as `set` reads a value. It follows a
/// value's rules: not empty, no NUL character, UTF-8.
func readPassphrase(confirming: Bool, _ context: Context) throws -> [UInt8] {
  guard context.input.isTerminal else { return try checked(readStandardInput(context)) }

  let passphrase: [UInt8]
  switch try context.input.prompt(PassphraseText.prompt) {
  case .line(let line): passphrase = try checked(line)
  case .cancelled: throw KeystowError.cancelled
  case .severalLines: throw KeystowError.passphraseRefused(reason: PassphraseText.severalLines)
  case .controlCharacter: throw KeystowError.passphraseRefused(reason: PassphraseText.controlCharacter)
  }
  guard confirming else { return passphrase }

  switch try context.input.prompt(PassphraseText.repeatPrompt) {
  case .line(let again) where again == passphrase: return passphrase
  case .cancelled: throw KeystowError.cancelled
  case .line, .severalLines, .controlCharacter: throw KeystowError.passphraseRefused(reason: PassphraseText.notRepeated)
  }
}

/// `bytes` when they follow a value's rules, and otherwise the refusal that says which, as a passphrase's.
private func checked(_ bytes: [UInt8]) throws -> [UInt8] {
  do {
    return try SecretValue(bytes).data
  } catch KeystowError.valueRefused(let reason) {
    throw KeystowError.passphraseRefused(reason: reason)
  }
}
