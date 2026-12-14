import ArgumentParser
import KeystowCore

/// `keystow allow`, a write command: allows the declaration of the repository it runs in (decision 0004).
struct AllowCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "allow",
    abstract: "Allow the declaration of the repository you are in.")

  func run() throws {
    let context = Context.running
    if KeystowVariable.isSet(KeystowVariable.noReveal, in: context.environment) {
      throw KeystowError.refused(
        reason: "a declaration is not allowed while \(KeystowVariable.noReveal) is set")
    }
    guard let repository = Repository.find(from: context.workingDirectory) else {
      throw KeystowError.noDeclaration(reason: "this directory lies in no repository")
    }
    let file = repository.declarationFile
    let noDeclaration = KeystowError.noDeclaration(
      reason: "\(DisplayText.escaped(file)): the repository has no declaration")
    guard let bytes = try FileContents.read(file) else { throw noDeclaration }
    let declaration = try Declaration.parse(bytes, file: file)
    for line in Self.describe(declaration, file: file) { context.streams.error(line + "\n") }

    guard let paths = repository.approvalPaths() else { throw noDeclaration }
    let allowed = AllowedDeclarations(directory: context.directories.allowed)
    try allowed.allow(path: paths.recorded, content: bytes)
    allowed.prune()
    var line = "keystow: allowed \(DisplayText.escaped(paths.declaration))"
    if let worktrees = paths.repository { line += " in every worktree of \(DisplayText.escaped(worktrees))" }
    context.streams.error(line + "\n")
  }

  /// What `declaration`, read from `file`, maps, as the lines `allow` shows before it records the approval.
  static func describe(_ declaration: Declaration, file: String) -> [String] {
    var lines = lines(of: declaration.base, indent: "  ")
    for (name, mappings) in declaration.variants.sorted(by: { $0.key < $1.key }) {
      lines.append("  variant \(name):")
      lines += self.lines(of: mappings, indent: "    ")
    }
    let shown = DisplayText.escaped(file)
    guard !lines.isEmpty else { return ["keystow: \(shown) maps nothing"] }
    return ["keystow: \(shown) maps:"] + lines
  }

  /// The lines for one mapping, each starting with `indent`.
  private static func lines(of mappings: Mappings, indent: String) -> [String] {
    var lines = mappings.folders.map { "\(indent)folder \($0)" }
    lines += mappings.secrets.sorted(by: { $0.key < $1.key }).map { "\(indent)secret \($0.key): \($0.value)" }
    lines +=
      mappings.settings.sorted(by: { $0.key < $1.key }).map {
        "\(indent)setting \($0.key): \(DisplayText.quoted($0.value))"
      }
    lines += mappings.required.map { "\(indent)required \($0)" }
    return lines
  }
}
