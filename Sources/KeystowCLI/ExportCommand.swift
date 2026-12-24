import ArgumentParser
import KeystowCore

/// `keystow export`, a reveal command: prints what a launch in the current directory would receive from the
/// repository's declaration, for a script to load (decision 0004).
struct ExportCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "export",
    abstract: "Print the variables that the repository's declaration gives, for a script to load.")

  @Flag(name: .long, help: "Print a JSON document.")
  var json = false

  // The reasons this file gives. Each is a fixed phrase: none holds what a variable held.
  private static let anotherVariant =
    "inside a launch, \(KeystowVariable.variant) asks for another variant than the launch's"
  private static let notAVariantName = "\(KeystowVariable.variant) does not hold a variant's name"
  private static func lacksVariant(_ variant: String) -> String {
    "the repository's declaration has no variant \(DisplayText.escaped(variant))"
  }

  func run() throws {
    let context = Context.running
    try context.refuseWhileNotRevealing()
    _ = try context.configuration()
    guard let repository = Repository.find(from: context.workingDirectory) else { return }

    let found = try RepositoryDeclaration.find(
      in: repository, allowed: AllowedDeclarations(directory: context.directories.allowed))
    if let notice = found.notice { say(notice, context) }
    guard let declaration = found.declaration else { return }

    let selection = try Self.select(context.environment, [declaration])
    if let notice = selection.notice { say(notice, context) }

    let environment = context.environment
    let namesInEnvFiles = DotenvNames.names(for: repository, workingDirectory: context.workingDirectory)
    // Inside a command that stands outside repositories export follows a launch, which that command's passing does
    // not hold off. Inside a launch it has been applied already.
    let givingWay = selection.isInsideLaunch ? [] : PassedNames.parse(environment[KeystowVariable.passed])
    let injection = Injection.resolve(
      InjectionRequest(
        declarations: [], repository: declaration, variant: selection.variant,
        isSet: { environment[$0] != nil || namesInEnvFiles.contains($0) },
        givesWay: { givingWay.contains($0) && !namesInEnvFiles.contains($0) }, openStore: context.makeStore))
    for notice in injection.notices(withheld: false) { say(notice, context) }
    guard injection.missingRequired.isEmpty else {
      throw KeystowError.requiredMissing(injection.missingRequired)
    }
    try context.streams.output(json ? Self.document(injection.variables) : Self.script(injection.variables))
  }

  /// Selects the variant, and turns what cannot be selected into the errors of `export`.
  private static func select(_ environment: Environment, _ declarations: [Declaration]) throws
    -> VariantSelection
  {
    do {
      return try VariantSelection.select(environment: environment, declarations: declarations)
    } catch {
      switch error {
      case .another: throw KeystowError.refused(reason: anotherVariant)
      case .unknown(let variant): throw KeystowError.noVariant(reason: lacksVariant(variant))
      case .notAName: throw KeystowError.noVariant(reason: notAVariantName)
      }
    }
  }

  /// Says `notice` on standard error.
  private func say(_ notice: String, _ context: Context) {
    context.streams.error("keystow: \(notice)\n")
  }

  /// One `export NAME='value'` line for each variable. A `'` in a value is written `'\''`.
  static func script(_ variables: [Injection.Variable]) -> String {
    variables.map { "export \($0.name)=\(singleQuoted($0.value))\n" }.joined()
  }

  /// `value` between single quotes, with each `'` in it written `'\''`. A `'` is found by its byte, as a shell finds
  /// it: with a combining character after it, it is part of a longer Character to Swift's text, and would be missed.
  private static func singleQuoted(_ value: [UInt8]) -> String {
    let quote = UInt8(ascii: "'")
    var quoted = [quote]
    for byte in value {
      if byte == quote { quoted += Array("'\\''".utf8) } else { quoted.append(byte) }
    }
    quoted.append(quote)
    return String(decoding: quoted, as: UTF8.self)
  }

  /// The JSON document of format 1: the variables, by name.
  static func document(_ variables: [Injection.Variable]) -> String {
    let values = Dictionary(
      uniqueKeysWithValues: variables.map { ($0.name, String(decoding: $0.value, as: UTF8.self)) })
    return JSONOutput.encode(["format": JSONOutput.format, "variables": values])
  }
}
