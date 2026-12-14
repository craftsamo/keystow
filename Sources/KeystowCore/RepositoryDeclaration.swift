/// What a launch, or `export`, finds of a repository's declaration (decision 0004).
public enum RepositoryDeclaration: Equatable, Sendable {
  /// The repository has no `keystow.toml`.
  case absent
  /// The file is there and cannot be opened: it is no regular file, is too large or may not be read. It cannot have
  /// been allowed as it stands, so it is left out.
  case unreadable(file: String)
  /// The file has not been allowed as it stands, so it is left out, unparsed.
  case notAllowed(file: String)
  /// The declaration, allowed and read.
  case declared(Declaration)

  /// Finds the declaration of `repository`. The file's bytes are read once, checked against `allowed`, and parsed
  /// only when they are allowed. Throws ``KeystowError/unreadableFile`` for an allowed declaration that breaks a rule.
  public static func find(in repository: Repository, allowed: AllowedDeclarations) throws -> RepositoryDeclaration {
    let file = repository.declarationFile
    let bytes: [UInt8]
    do {
      guard let read = try FileContents.read(file) else { return .absent }
      bytes = read
    } catch {
      return .unreadable(file: file)
    }
    guard let paths = repository.approvalPaths(),
      paths.taken.contains(where: { allowed.isAllowed(path: $0, content: bytes) })
    else {
      return .notAllowed(file: file)
    }
    return .declared(try Declaration.parse(bytes, file: file))
  }

  /// The declaration, when it is in play.
  public var declaration: Declaration? {
    if case .declared(let declaration) = self { declaration } else { nil }
  }

  /// What to say when the declaration is left out, as a phrase to follow `keystow: `; nil when there is nothing to
  /// say.
  public var notice: String? {
    switch self {
    case .absent, .declared: nil
    case .unreadable(let file): "\(DisplayText.escaped(file)) cannot be read, so it is left out"
    case .notAllowed(let file):
      "\(DisplayText.escaped(file)) is not allowed, so it is left out; run keystow allow to allow it"
    }
  }
}
