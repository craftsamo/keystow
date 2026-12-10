import ArgumentParser
import KeystowCore

/// `keystow set NAME [KEY=TEXT...]`, a write command: stores a new item, or replaces one with `--replace`
/// (decision 0003).
struct SetCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "set",
    abstract: "Store a new item, its value read from standard input or a hidden prompt.")

  @Argument(help: "The item's name.")
  var name: String

  @Argument(help: "Fields to set, as KEY=TEXT; KEY= removes one.")
  var assignments: [String] = []

  @Option(name: .customLong("ref"), help: "A field that refers to another item, as KEY=NAME.")
  var references: [String] = []

  @Option(help: "Who may reach the value: inject or explicit.")
  var exposure: String?

  @Flag(help: "Replace an existing item's value, or create the item when it is missing.")
  var replace = false

  func run() throws {
    let context = Context.running
    let name = try ItemName(self.name)
    let changes = try FieldChanges(assignments: assignments, references: references, exposure: exposure)
    let store = try context.makeStore()
    // The name is checked before the value is asked for, so a refusal never wastes a typed or piped value.
    var existing: ItemDocument?
    do {
      let item = try store.item(name)
      guard replace else { throw KeystowError.alreadyExists(name) }
      guard let document = item.document else { throw KeystowError.unreadable(name) }
      // A protected item is left alone until Touch ID exists, so its exposure cannot be lowered by replacing it.
      guard document.exposure != .protected else { throw KeystowError.protected(name) }
      existing = document
    } catch KeystowError.notFound {
      existing = nil
    }
    let value = try readValue(for: name, context)
    if let existing {
      try store.update(name, value: value, document: changes.isEmpty ? nil : changes.applied(to: existing))
    } else {
      let document = ItemDocument(exposure: changes.exposure ?? .default(for: changes.type))
      try store.add(name, value: value, document: changes.applied(to: document))
    }
    try store.warnAboutMissingReferences(changes.writtenReferences, of: name, to: context.streams)
  }
}

/// The value for `name`: one line from a hidden prompt when standard input is a terminal, or else standard input to
/// its end, whose final newline is removed when it is the only one.
func readValue(for name: ItemName, _ context: Context) throws -> SecretValue {
  if context.input.isTerminal {
    switch try context.input.prompt("Value for \(name): ") {
    case .line(let line):
      return try SecretValue(line)
    case .cancelled:
      throw KeystowError.cancelled
    case .severalLines:
      throw KeystowError.valueRefused(
        reason: "came as several lines at the prompt; a value with several lines comes on standard input")
    }
  }
  return try SecretValue(readStandardInput(context))
}

/// Everything on standard input, read once, whose final newline is removed when it is the only one.
func readStandardInput(_ context: Context) throws -> [UInt8] {
  var bytes = try context.input.readAll()
  if bytes.last == UInt8(ascii: "\n"), !bytes.dropLast().contains(UInt8(ascii: "\n")) { bytes.removeLast() }
  return bytes
}
