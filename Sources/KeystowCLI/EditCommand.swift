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
    report(try edit(name, changes: changes, in: context), to: context.streams)
  }
}
