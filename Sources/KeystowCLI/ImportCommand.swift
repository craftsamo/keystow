import ArgumentParser
import KeystowCore

/// `keystow import FILE FOLDER`, a write command: stores the variables of a dotenv file as the items of a folder,
/// naming every line it leaves out (decision 0005).
struct ImportCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "import",
    abstract: "Store the variables of a dotenv file as the items of a folder.")

  private static let nothingToImport = "no variable to import"

  @Argument(help: "The dotenv file to read.")
  var file: String

  @Argument(help: "The folder that takes the items; each is named FOLDER/NAME.")
  var folder: String

  @Flag(help: "Replace the values of the items that exist already.")
  var replace = false

  /// A variable of the file with the item it becomes.
  private struct Import {
    let name: ItemName
    let value: SecretValue
  }

  func run() throws {
    let context = Context.running
    // The folder is checked before the file is read, so a usage error is one whatever the file holds.
    let folder = try Folder(self.folder, requiresFinalSlash: false)
    let path = file.hasPrefix("/") ? file : context.workingDirectory + "/" + file
    guard let dotenv = try DotenvFile.read(path) else { throw KeystowError.noFile(path: path) }
    for leftOut in dotenv.leftOut { context.streams.error("keystow: \(leftOut.message(file: path))\n") }
    let refusals = dotenv.leftOut.filter(\.isRefusal).count
    let imports = try dotenv.variables.map {
      Import(name: try ItemName(folder.path + "/" + $0.name), value: try SecretValue($0.value))
    }
    guard !imports.isEmpty else {
      guard refusals == 0 else { throw KeystowError.linesLeftOut(path: path, count: refusals) }
      context.streams.error("keystow: \(DisplayText.escaped(path)): \(Self.nothingToImport)\n")
      return
    }

    let store = try context.makeStore()
    let existing = Dictionary(uniqueKeysWithValues: try store.items().map { ($0.name, $0) })
    try checkTakenNames(imports, existing: existing, context)
    try write(imports, existing: existing, to: store, context)
    let count = imports.count
    context.streams.error("keystow: stored \(count) \(count == 1 ? "item" : "items") in \(folder)\n")
    if refusals > 0 { throw KeystowError.linesLeftOut(path: path, count: refusals) }
  }

  /// Refuses the names that are taken before anything is written. Without `--replace` every one is named and the
  /// command exits with 5. With it, an item this version cannot read, or a protected one, stops it with 7.
  private func checkTakenNames(_ imports: [Import], existing: [ItemName: StoredItem], _ context: Context) throws {
    let taken = imports.map(\.name).filter { existing[$0] != nil }
    guard replace else {
      for name in taken { context.streams.error("keystow: \(KeystowError.alreadyExists(name).message)\n") }
      if let first = taken.first { throw ExitCode(KeystowError.alreadyExists(first).exitCode) }
      return
    }
    for name in taken {
      guard let document = existing[name]?.document else { throw KeystowError.unreadable(name) }
      guard document.exposure != .protected else { throw KeystowError.protected(name) }
    }
  }

  /// Writes the items in the file's order: a name that is taken keeps its document and takes the new value, any other
  /// is added with the default exposure. A failure after the first write lists what was stored.
  private func write(
    _ imports: [Import], existing: [ItemName: StoredItem], to store: Store, _ context: Context
  ) throws {
    var stored: [ItemName] = []
    do {
      for item in imports {
        if existing[item.name] != nil {
          try store.update(item.name, value: item.value)
        } else {
          try store.add(item.name, value: item.value, document: ItemDocument(exposure: .default(for: nil)))
        }
        stored.append(item.name)
      }
    } catch {
      // Once something is stored, the code of the cause would mislead: it says that nothing was.
      guard !stored.isEmpty else { throw error }
      reportPartialFailure(error, changes: stored.map { "\($0) was stored" }, to: context.streams)
      throw ExitCode(1)
    }
  }
}
