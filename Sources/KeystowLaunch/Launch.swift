import KeystowCore

/// What a launch knows of the process it runs in.
public struct LaunchContext {
  /// The name the executable was started under: the link's name, and the command to run.
  public var name: String
  /// The process's environment.
  public var environment: [String: String]
  /// The working directory, as an absolute path.
  public var workingDirectory: String
  /// keystow's own executable with every link resolved, which the search for the real command passes over.
  public var ownExecutable: String?
  /// The account's home directory, asked for only when `HOME` gives none.
  public var accountHome: () -> String
  /// Makes the keeper of the store's password. It is called only when the store asks for a password.
  public var makeKeeper: () throws -> any StorePasswordKeeper

  public init(
    name: String, environment: [String: String], workingDirectory: String, ownExecutable: String?,
    accountHome: @escaping () -> String, makeKeeper: @escaping () throws -> any StorePasswordKeeper
  ) {
    self.name = name
    self.environment = environment
    self.workingDirectory = workingDirectory
    self.ownExecutable = ownExecutable
    self.accountHome = accountHome
    self.makeKeeper = makeKeeper
  }
}

/// What a launch comes to.
public enum LaunchDecision: Equatable {
  /// Write `messages`, then replace the process with `command`, with `additions` added to its environment.
  case run(command: String, additions: [Injection.Variable], messages: [String])
  /// Write `messages`, then exit with `code`. Nothing is run.
  case refuse(code: Int32, messages: [String])
}

/// The launch of a wrapped command (decision 0004).
public enum Launch {
  /// The exit code when keystow refuses a launch or fails, as GNU `env` uses it.
  public static let refusedCode: Int32 = 125
  /// The exit code when the real command is found but cannot be run.
  public static let cannotRunCode: Int32 = 126
  /// The exit code when there is no real command.
  public static let notFoundCode: Int32 = 127
  /// The `PATH` that is searched when the environment has none, as `execvp` does.
  public static let defaultPath = "/usr/bin:/bin"

  // The lines a launch writes. Each is one whole line that begins with `keystow: `, and names a command, a path, a
  // folder or a variable only through ``DisplayText``. None holds a value.
  private static let prefix = "keystow: "
  private static let listSeparator = ", "
  private static func notStarted(_ name: String, _ reason: String) -> String {
    "\(prefix)\(DisplayText.escaped(name)) is not started: \(reason)"
  }
  private static let noOwnExecutable = "keystow cannot find its own executable"
  private static let unexpectedFailure = "an unexpected error stopped it"
  private static func commandNotFound(_ name: String) -> String {
    "\(prefix)\(DisplayText.escaped(name)): command not found"
  }
  private static func failure(_ error: KeystowError) -> String { "\(prefix)\(error.message)" }
  private static func notConfigured(_ name: String) -> String {
    "\(prefix)\(DisplayText.escaped(name)) is not in keystow's configuration, so nothing is passed; "
      + "run keystow link to remove its link"
  }
  private static func unreadableDeclaration(_ file: String) -> String {
    "\(prefix)\(DisplayText.escaped(file)) cannot be read, so it is left out"
  }
  private static func notAllowed(_ file: String) -> String {
    "\(prefix)\(DisplayText.escaped(file)) is not allowed, so it is left out; run keystow allow to allow it"
  }
  private static func reason(of refusal: VariantSelection.Refusal) -> String {
    switch refusal {
    case .notAName: "\(KeystowVariable.variant) does not hold a variant's name"
    case .another:
      "it runs inside another launch, and \(KeystowVariable.variant) asks for another variant"
    case .unknown(let variant): "no declaration here has the variant \(DisplayText.escaped(variant))"
    }
  }
  private static func variantApplied(_ variant: String) -> String {
    "\(prefix)variant \(DisplayText.escaped(variant))"
  }
  private static func unusable(_ items: [ItemName]) -> String {
    "\(prefix)left out, since the last part of each name cannot be a variable: "
      + items.map { DisplayText.escaped($0.rawValue) }.joined(separator: listSeparator)
  }
  private static func unlisted(_ folders: [Folder], withheld: Bool) -> String {
    let list = folders.map { DisplayText.escaped($0.description) }.joined(separator: listSeparator)
    return withheld
      ? "\(prefix)folders not listed while \(KeystowVariable.noReveal) is set: \(list)"
      : "\(prefix)folders that could not be listed: \(list)"
  }
  private static func unsupplied(_ variables: [String], withheld: Bool) -> String {
    let list = variables.map(DisplayText.escaped).joined(separator: listSeparator)
    return withheld
      ? "\(prefix)withheld while \(KeystowVariable.noReveal) is set: \(list)"
      : "\(prefix)not supplied: \(list)"
  }
  static func cannotBeRun(_ command: String) -> String { "\(prefix)\(DisplayText.escaped(command)): cannot be run" }
  private static func missingRequired(_ name: String, _ variables: [String]) -> String {
    notStarted(
      name, "required and not supplied: \(variables.map(DisplayText.escaped).joined(separator: listSeparator))")
  }

  /// Decides what the launch of `context.name` does: everything a launch does before it replaces itself with the
  /// real command.
  public static func decide(_ context: LaunchContext) -> LaunchDecision {
    let name = context.name
    guard let ownExecutable = context.ownExecutable else {
      return .refuse(code: refusedCode, messages: [notStarted(name, noOwnExecutable)])
    }
    let path = ExecutableSearch.absolute(context.environment["PATH"] ?? defaultPath, from: context.workingDirectory)
    guard
      let command = ExecutableSearch.first(
        named: name, inPath: path, where: { Paths.resolved($0) != ownExecutable })
    else { return .refuse(code: notFoundCode, messages: [commandNotFound(name)]) }

    let directories = Directories(environment: context.environment, accountHome: context.accountHome)
    let configuration: Configuration
    do {
      configuration = try Configuration.read(directories)
    } catch {
      return refusal(error, name)
    }
    guard let entry = configuration.commands[name] else {
      return .run(command: command, additions: [], messages: [notConfigured(name)])
    }

    var declarations = [entry.declaration]
    var messages: [String] = []
    var namesAlreadySet = Set<String>()
    if entry.takesRepository, let repository = Repository.find(from: context.workingDirectory) {
      let directoriesOfEnvFiles =
        repository.root == context.workingDirectory ? [repository.root] : [repository.root, context.workingDirectory]
      namesAlreadySet = DotenvNames.names(inDirectories: directoriesOfEnvFiles)
      do {
        if let declaration = try repositoryDeclaration(repository, directories, messages: &messages) {
          declarations.append(declaration)
        }
      } catch {
        return refusal(error, name)
      }
    }

    let environment = context.environment
    let selection: VariantSelection
    do {
      selection = try VariantSelection.select(environment: environment, declarations: declarations)
    } catch {
      return .refuse(code: refusedCode, messages: [notStarted(name, reason(of: error))])
    }
    if let variant = selection.variant, !selection.isInsideLaunch { messages.append(variantApplied(variant)) }

    let withholds = KeystowVariable.isSet(KeystowVariable.noReveal, in: environment)
    let storePath = configuration.store ?? directories.defaultStorePath
    let injection = Injection.resolve(
      InjectionRequest(
        declarations: declarations, variant: selection.variant,
        isSet: { environment[$0] != nil || namesAlreadySet.contains($0) },
        withholdsSecrets: withholds,
        openStore: { try Store(path: storePath, keeper: DeferredPasswordKeeper(context.makeKeeper)) }))

    if !injection.unusableItems.isEmpty { messages.append(unusable(injection.unusableItems)) }
    if !injection.unlistedFolders.isEmpty {
      messages.append(unlisted(injection.unlistedFolders, withheld: withholds))
    }
    if !injection.unsupplied.isEmpty { messages.append(unsupplied(injection.unsupplied, withheld: withholds)) }
    guard injection.missingRequired.isEmpty else {
      return .refuse(code: refusedCode, messages: messages + [missingRequired(name, injection.missingRequired)])
    }
    var additions = injection.variables
    if !selection.isInsideLaunch, !additions.isEmpty || selection.variant != nil {
      let mark = Injection.Variable(name: KeystowVariable.launch, value: Array((selection.variant ?? "").utf8))
      additions = (additions + [mark]).sorted { $0.name < $1.name }
    }
    return .run(command: command, additions: additions, messages: messages)
  }

  /// The repository's declaration when it is there, readable, allowed and well formed; nil, with a message in
  /// `messages`, when it is left out. Throws what makes the launch refuse: a declaration that breaks a rule.
  private static func repositoryDeclaration(
    _ repository: Repository, _ directories: Directories, messages: inout [String]
  ) throws -> Declaration? {
    let file = repository.declarationFile
    let bytes: [UInt8]
    do {
      guard let read = try FileContents.read(file) else { return nil }
      bytes = read
    } catch {
      messages.append(unreadableDeclaration(file))
      return nil
    }
    guard let resolved = Paths.resolved(file),
      AllowedDeclarations(directory: directories.allowed).isAllowed(path: resolved, content: bytes)
    else {
      messages.append(notAllowed(file))
      return nil
    }
    return try Declaration.parse(bytes, file: file)
  }

  /// The refusal for an error that stopped the launch.
  private static func refusal(_ error: Error, _ name: String) -> LaunchDecision {
    let message =
      (error as? KeystowError).map(failure) ?? notStarted(name, unexpectedFailure)
    return .refuse(code: refusedCode, messages: [message])
  }
}
