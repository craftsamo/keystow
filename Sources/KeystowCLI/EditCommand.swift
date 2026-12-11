import ArgumentParser
import KeystowCore

/// `keystow edit NAME [KEY=TEXT...]`, a write command: changes an item's fields and exposure, never its value
/// (decision 0003). An exposure that becomes `protected` seals the value that the item has, and one that stops being
/// `protected` opens it, which asks for Touch ID (decision 0006).
struct EditCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "edit",
    abstract: "Change an item's fields or exposure, never its value.")

  @Argument(help: "The item's name.")
  var name: String

  @Argument(help: "Fields to set, as KEY=TEXT; KEY= removes one.")
  var assignments: [String] = []

  @Option(name: .customLong("ref"), help: "A field that refers to another item, as KEY=NAME.")
  var references: [String] = []

  @Option(help: "Who may reach the value: inject, explicit or protected.")
  var exposure: String?

  func run() throws {
    let context = Context.running
    let name = try ItemName(self.name)
    let changes = try FieldChanges(assignments: assignments, references: references, exposure: exposure)
    guard !changes.isEmpty else {
      throw KeystowError.invalidUsage(reason: "edit needs a field, a --ref or an --exposure to change")
    }
    let store = try context.makeStore()
    // An exposure that is given may take the item into protection or out of it, and what the item holds changes with
    // that. Its data is then read with its document, in one read, so that the document is about that very data.
    let document: ItemDocument
    var held: SecretValue?
    if changes.exposure == nil {
      guard let found = try store.item(name).document else { throw KeystowError.unreadable(name) }
      document = found
    } else {
      (document, held) = try store.reveal(name)
    }
    let changed = changes.applied(to: document)
    let data = try held.flatMap {
      try dataAcrossProtection(of: name, holding: $0, from: document.exposure, to: changed.exposure, in: store, context)
    }
    // A change that changes nothing, such as removing a field the item lacks, still succeeds.
    if changed != document || data != nil { try store.update(name, value: data, document: changed) }
    try store.warnAboutMissingReferences(changes.writtenReferences, of: name, to: context.streams)
  }

  /// What the item named `name`, which holds `data`, is to hold once its exposure went from `old` to `new`: its value
  /// sealed when it becomes protected, which asks for nothing, its value opened when it stops being protected, which
  /// asks for Touch ID, and `nil` when what it holds stays as it is.
  private func dataAcrossProtection(
    of name: ItemName, holding data: SecretValue, from old: Exposure, to new: Exposure, in store: Store,
    _ context: Context
  ) throws -> SecretValue? {
    guard (old == .protected) != (new == .protected) else { return nil }
    let protection = context.protection(of: store)
    if new == .protected { return try protection.seal(data).itemData }
    let sealed = try Protection.sealedValue(of: name, in: data)
    return try protection.open([(name, sealed)], reason: Protection.reasonToUnprotect(name))[0]
  }
}
