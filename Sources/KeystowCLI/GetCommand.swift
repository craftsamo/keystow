import ArgumentParser
import KeystowCore

/// `keystow get NAME`, the one reveal command: writes an item's value to standard output (decision 0003). A
/// protected item's value is opened first, which asks for Touch ID once (decision 0006).
struct GetCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "get",
    abstract: "Write an item's value to standard output.")

  @Argument(help: "The item's name.")
  var name: String

  func run() throws {
    let context = Context.running
    // The command line is read first, so a usage error and --help behave the same under the variable.
    let name = try ItemName(self.name)
    try context.refuseWhileNotRevealing()
    let store = try context.makeStore()
    // The exposure is checked on the same read that returns the value.
    let (document, data) = try store.reveal(name)
    var bytes = try value(of: name, document: document, data: data, in: store, context).data
    if context.outputIsTerminal, bytes.last != UInt8(ascii: "\n") { bytes.append(UInt8(ascii: "\n")) }
    try context.streams.output(String(decoding: bytes, as: UTF8.self))
  }

  /// The item's value: its data, or for a protected item what its data opens to, after one dialog.
  private func value(
    of name: ItemName, document: ItemDocument, data: SecretValue, in store: Store, _ context: Context
  ) throws -> SecretValue {
    guard document.exposure == .protected else { return data }
    let sealed = try Protection.sealedValue(of: name, in: data)
    return try context.protection(of: store).open([(name, sealed)], reason: Protection.reasonToRead([name]))[0]
  }
}
