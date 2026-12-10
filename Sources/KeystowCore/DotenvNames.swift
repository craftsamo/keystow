/// The names that a project's `.env` files give values to (decision 0004). Only names are read; no value is kept.
public enum DotenvNames {
  /// The files in which a project keeps its developer's own settings.
  public static let fileNames = [".env", ".env.local"]

  private static let lineFeed = UInt8(ascii: "\n")
  private static let space = UInt8(ascii: " ")
  private static let tab = UInt8(ascii: "\t")
  private static let carriageReturn = UInt8(ascii: "\r")
  private static let backslash = UInt8(ascii: "\\")
  private static let equals = UInt8(ascii: "=")
  private static let colon = UInt8(ascii: ":")
  private static let quotes = [UInt8(ascii: "'"), UInt8(ascii: "\""), UInt8(ascii: "`")]
  private static let exportKeyword = Array("export".utf8)

  /// The names in `bytes`, the content of one file, read as the dotenv package reads keys.
  public static func names(in bytes: [UInt8]) -> Set<String> {
    var names = Set<String>()
    var index = 0
    while index < bytes.count {
      var position = skip(bytes, from: index, where: { $0 == space || $0 == tab || $0 == carriageReturn })
      var found: (key: Range<Int>, valueStart: Int)?
      if hasExportPrefix(bytes, at: position) {
        let afterExport = skip(bytes, from: position + exportKeyword.count, where: isBlank)
        found = keyAndSeparator(bytes, at: afterExport)
      }
      if found == nil { found = keyAndSeparator(bytes, at: position) }
      guard let (key, valueStart) = found else {
        index = nextLine(bytes, from: position)
        continue
      }
      let name = String(decoding: bytes[key], as: UTF8.self)
      if VariableName.isValid(name) { names.insert(name) }
      position = skip(bytes, from: valueStart, where: isBlank)
      index = nextLine(bytes, from: endOfValue(bytes, at: position))
    }
    return names
  }

  /// The names in the `.env` files of `directories`. A file that is missing, or cannot be read, names nothing.
  public static func names(inDirectories directories: [String]) -> Set<String> {
    var names = Set<String>()
    for directory in directories {
      for fileName in fileNames {
        if let bytes = (try? FileContents.read(directory + "/" + fileName)) ?? nil {
          names.formUnion(Self.names(in: bytes))
        }
      }
    }
    return names
  }

  /// The names in the `.env` files of the root of `repository` and of `workingDirectory`, read once when they are the
  /// same directory.
  public static func names(for repository: Repository, workingDirectory: String) -> Set<String> {
    names(inDirectories: repository.root == workingDirectory ? [repository.root] : [repository.root, workingDirectory])
  }

  private static func isBlank(_ byte: UInt8) -> Bool { byte == space || byte == tab }

  private static func isKeyByte(_ byte: UInt8) -> Bool {
    switch byte {
    case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
      UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "_"), UInt8(ascii: "."), UInt8(ascii: "-"):
      true
    default:
      false
    }
  }

  /// The first position at or after `start` whose byte does not satisfy `skipped`.
  private static func skip(_ bytes: [UInt8], from start: Int, where skipped: (UInt8) -> Bool) -> Int {
    var index = start
    while index < bytes.count, skipped(bytes[index]) { index += 1 }
    return index
  }

  /// Whether `export` and a space or a tab stand at `position`.
  private static func hasExportPrefix(_ bytes: [UInt8], at position: Int) -> Bool {
    let end = position + exportKeyword.count
    return end < bytes.count && bytes[position..<end].elementsEqual(exportKeyword) && isBlank(bytes[end])
  }

  /// The key at `position` and where the value begins, when a key and a separator stand there.
  private static func keyAndSeparator(_ bytes: [UInt8], at position: Int) -> (key: Range<Int>, valueStart: Int)? {
    let keyEnd = skip(bytes, from: position, where: isKeyByte)
    guard keyEnd > position else { return nil }
    let afterBlanks = skip(bytes, from: keyEnd, where: isBlank)
    if afterBlanks < bytes.count, bytes[afterBlanks] == equals { return (position..<keyEnd, afterBlanks + 1) }
    if keyEnd + 1 < bytes.count, bytes[keyEnd] == colon, isBlank(bytes[keyEnd + 1]) {
      return (position..<keyEnd, keyEnd + 1)
    }
    return nil
  }

  /// Where the value that begins at `position` ends: just past its closing quote when it is quoted and the quote is
  /// closed, else where its line ends. A quote that nothing closes cannot be followed by another of its kind, which
  /// would have closed it, so no search is repeated.
  private static func endOfValue(_ bytes: [UInt8], at position: Int) -> Int {
    guard position < bytes.count, quotes.contains(bytes[position]) else { return position }
    let quote = bytes[position]
    var index = position + 1
    while index < bytes.count {
      if bytes[index] == quote, bytes[index - 1] != backslash { return index + 1 }
      index += 1
    }
    return position
  }

  /// The start of the line after the one that `position` lies on.
  private static func nextLine(_ bytes: [UInt8], from position: Int) -> Int {
    skip(bytes, from: position, where: { $0 != lineFeed }) + 1
  }
}
