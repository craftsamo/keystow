import ArgumentParser
import KeystowCore

/// `keystow edit NAME [KEY=TEXT...]`, a write command: changes an item's fields and exposure, never its value
/// (decision 0003).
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

  @Option(help: "Who may reach the value: inject or explicit.")
  var exposure: String?

  func run() throws {
    let context = Context.running
    let name = try ItemName(self.name)
    let changes = try FieldChanges(assignments: assignments, references: references, exposure: exposure)
    guard !changes.isEmpty else {
      throw KeystowError.invalidUsage(reason: "edit needs a field, a --ref or an --exposure to change")
    }
    let store = try context.makeStore()
    guard let document = try store.item(name).document else { throw KeystowError.unreadable(name) }
    // A protected item is left alone until Touch ID exists, so its exposure cannot be lowered.
    guard document.exposure != .protected else { throw KeystowError.protected(name) }
    let changed = changes.applied(to: document)
    // A change that changes nothing, such as removing a field the item lacks, still succeeds.
    if changed != document { try store.update(name, document: changed) }
    try store.warnAboutMissingReferences(changes.writtenReferences, of: name, to: context.streams)
  }
}
