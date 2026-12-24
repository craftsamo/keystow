import ArgumentParser
import KeystowCore

/// `keystow ls [FOLDER]`, a read command: lists the names of items, never their values (decision 0003).
struct LsCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "ls",
    abstract: "List the names of the items in a folder, or of every item.")

  @Argument(help: "The folder to list, with or without its final /; every item when left out.")
  var folder: String?

  @Option(help: "Keep the items of this type.")
  var type: String?

  @Option(help: "Keep the items with this exposure.")
  var exposure: String?

  @Option(name: .customLong("field"), help: "Keep the items that have the field KEY, or hold exactly TEXT in it.")
  var fields: [String] = []

  @Option(name: .customLong("refers-to"), help: "Keep the items that refer to NAME, whether or not it exists.")
  var refersTo: String?

  @Option(name: .customLong("expires-before"), help: "Keep the items that expire before DATE, written YYYY-MM-DD.")
  var expiresBefore: String?

  @Flag(help: "Print a JSON document instead of names.")
  var json = false

  func run() throws {
    let context = Context.running
    let filter = try ListFilter(
      folder: folder, type: type, exposure: exposure, fields: fields, refersTo: refersTo,
      expiresBefore: expiresBefore)
    let items = try context.makeStore().items().filter(filter.matches)
    if json {
      try context.streams.output(
        JSONOutput.encode(["format": JSONOutput.format, "items": items.map(JSONOutput.item)]))
    } else {
      for item in items { try context.streams.output(item.name.rawValue + "\n") }
    }
  }
}

/// What `ls` keeps: the items in a folder that pass every option given (decision 0003).
struct ListFilter {
  let folder: Folder
  let type: ItemType?
  let exposure: Exposure?
  /// Each `--field`: a field the item must have, and the exact text it must hold when one is given.
  let fields: [(key: FieldKey, text: String?)]
  let refersTo: ItemName?
  let expiresBefore: String?

  init(
    folder: String?, type: String?, exposure: String?, fields: [String], refersTo: String?, expiresBefore: String?
  ) throws {
    self.folder = try folder.map { try Folder($0, requiresFinalSlash: false) } ?? .all
    self.type = try type.map { name in
      guard let type = ItemType(rawValue: name) else {
        throw KeystowError.invalidUsage(
          reason: "the type is one of " + ItemType.allCases.map(\.rawValue).joined(separator: ", "))
      }
      return type
    }
    self.exposure = try exposure.map { name in
      guard let exposure = Exposure(rawValue: name) else {
        throw KeystowError.invalidUsage(reason: "the exposure is inject, explicit or protected")
      }
      return exposure
    }
    self.fields = try fields.map { filter in
      guard let equals = filter.firstIndex(of: "=") else { return (try FieldKey(filter), nil) }
      let text = String(filter[filter.index(after: equals)...])
      guard !text.isEmpty else {
        throw KeystowError.invalidUsage(reason: "a field filter is written --field KEY or --field KEY=TEXT")
      }
      return (try FieldKey(String(filter[..<equals])), text)
    }
    self.refersTo = try refersTo.map { try ItemName($0) }
    if let expiresBefore, (try? validateField(FieldKey(.expires), .text(expiresBefore))) == nil {
      throw KeystowError.invalidUsage(reason: "--expires-before takes a date written YYYY-MM-DD")
    }
    self.expiresBefore = expiresBefore
  }

  /// Whether no option but the folder was given.
  private var onlyFolder: Bool {
    type == nil && exposure == nil && fields.isEmpty && refersTo == nil && expiresBefore == nil
  }

  /// Whether `item` is listed. An item whose document this version cannot read passes no option but the folder.
  func matches(_ item: StoredItem) -> Bool {
    guard folder.contains(item.name) else { return false }
    guard let document = item.document else { return onlyFolder }
    if let type, document.type != type { return false }
    if let exposure, document.exposure != exposure { return false }
    for (key, text) in fields {
      guard let value = document.fields[key] else { return false }
      // Exactly: byte for byte, not the canonical equivalence of Swift's string comparison.
      if let text {
        guard case .text(let stored) = value, stored.utf8.elementsEqual(text.utf8) else { return false }
      }
    }
    if let refersTo, !document.references.contains(where: { $0.target == refersTo }) { return false }
    if let expiresBefore {
      guard case .text(let expires)? = document.fields[FieldKey(.expires)], expires < expiresBefore else {
        return false
      }
    }
    return true
  }
}
