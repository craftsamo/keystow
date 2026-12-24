import KeystowCore

/// What a launch knows of the process it runs in.
public struct LaunchContext {
  /// The name the executable was started under: the link's name, and the command to run.
  public var name: String
  /// The process's environment.
  public var environment: Environment
  /// The working directory, as an absolute path.
  public var workingDirectory: String
  /// keystow's own executable with every link resolved, which the search for the real command always passes over.
  public var ownExecutable: String?
  /// Gives where the process stands in the tree of processes, as ``ProcessPlace`` does. It is asked only when needed,
  /// since finding it walks up that tree.
  public var place: () -> String
  /// What the command was called with after its name, each argument as its bytes.
  public var arguments: [[UInt8]]
  /// The account's home directory, asked for only when `HOME` gives none.
  public var accountHome: () -> String
  /// Makes the keeper of the store's password. It is called only when the store asks for a password.
  public var makeKeeper: () throws -> any StorePasswordKeeper

  public init(
    name: String, environment: Environment, workingDirectory: String, ownExecutable: String?,
    place: @escaping () -> String, arguments: [[UInt8]], accountHome: @escaping () -> String,
    makeKeeper: @escaping () throws -> any StorePasswordKeeper
  ) {
    self.name = name
    self.environment = environment
    self.workingDirectory = workingDirectory
    self.ownExecutable = ownExecutable
    self.place = place
    self.arguments = arguments
    self.accountHome = accountHome
    self.makeKeeper = makeKeeper
  }
}

/// What a launch comes to.
public enum LaunchDecision: Equatable {
  /// Write `messages`, then replace the process with `command`, with `additions` set in its environment: each stands
  /// in place of the entries of its name, which only a variable that `KEYSTOW_PASSED` names, that variable itself, or
  /// `KEYSTOW_STARTED` has there.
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
  /// How many launches may come in a row, each inside the one before, whatever their names and however far apart: one
  /// more and they are taken to lead back without end. A loop between several commands is counted as one of a single
  /// command is.
  private static let mostInARow = 100

  // The lines a launch writes. Each is one whole line that begins with `keystow: `, and names a command, a path, a
  // folder or a variable only through ``DisplayText``. None holds a value.
  private static let prefix = "keystow: "
  private static let listSeparator = ", "
  private static func notStarted(_ name: String, _ reason: String) -> String {
    "\(prefix)\(DisplayText.escaped(name)) is not started: \(reason)"
  }
  private static let noOwnExecutable = "keystow cannot find its own executable"
  private static let unexpectedFailure = "an unexpected error stopped it"
  /// The line that says that no command named `name` was found.
  public static func commandNotFound(_ name: String) -> String {
    "\(prefix)\(DisplayText.escaped(name)): command not found"
  }
  private static func onlyLeadsBack(_ name: String, _ file: String) -> String {
    "\(prefix)\(DisplayText.escaped(name)): only \(DisplayText.escaped(file)) was found, and it leads back to keystow"
  }
  private static func tooManyInARow(_ name: String, _ file: String) -> String {
    notStarted(
      name,
      "\(mostInARow) launches in a row each started the next, and this one would start \(DisplayText.escaped(file))")
  }
  private static func failure(_ error: KeystowError) -> String { "\(prefix)\(error.message)" }
  private static func notConfigured(_ name: String) -> String {
    "\(prefix)\(DisplayText.escaped(name)) is not in keystow's configuration, so nothing is passed; "
      + "run keystow link to remove its link"
  }
  private static func reason(of refusal: VariantSelection.Refusal) -> String {
    switch refusal {
    case .notAName: "\(KeystowVariable.variant) does not hold a variant's name"
    case .another:
      "it runs inside another launch, and \(KeystowVariable.variant) asks for another variant"
    case .unknown(let variant): "no declaration here has the variant \(DisplayText.escaped(variant))"
    }
  }
  /// The line that says that the file `command` was found and cannot be run.
  public static func cannotBeRun(_ command: String) -> String {
    "\(prefix)\(DisplayText.escaped(command)): cannot be run"
  }
  private static func missingRequired(_ name: String, _ variables: [String]) -> String {
    notStarted(
      name, "required and not supplied: \(variables.map(DisplayText.escaped).joined(separator: listSeparator))")
  }

  /// Decides what the launch of `context.name` does: everything a launch does before it replaces itself with the
  /// real command. That is the first file of the name in `PATH` that is neither keystow's own executable nor has led
  /// back here, as one has that `KEYSTOW_STARTED` lists for a launch at this place with these arguments. A launch lists
  /// what it becomes when that may be a shim, from the first launch on.
  public static func decide(_ context: LaunchContext) -> LaunchDecision {
    let name = context.name
    guard let ownExecutable = context.ownExecutable else {
      return .refuse(code: refusedCode, messages: [notStarted(name, noOwnExecutable)])
    }
    let path = ExecutableSearch.absolute(context.environment["PATH"] ?? defaultPath, from: context.workingDirectory)
    let note = context.environment[KeystowVariable.started].flatMap(StartedCommands.init)
    let checksum = StartedCommands.checksum(of: context.arguments)
    // Finding the place walks up the process tree, so it is found only when the note has a list or the file that the
    // launch becomes may be a shim.
    let listedAt = note?.place == nil ? nil : context.place()
    var passedOver: String?
    let found = ExecutableSearch.first(named: name, inPath: path) { (candidate: String) -> Bool in
      guard Paths.resolved(candidate) != ownExecutable else { return false }
      let listed = StartedCommands.launch(of: candidate, checksum: checksum)
      let ledBack = note?.lists(listed, at: listedAt) == true
      if ledBack, passedOver == nil { passedOver = candidate }
      return !ledBack
    }
    guard let command = found else {
      let message = passedOver.map { onlyLeadsBack(name, $0) } ?? commandNotFound(name)
      return .refuse(code: notFoundCode, messages: [message])
    }
    // A program is never listed: it may start itself again with the same arguments and another environment, and is then
    // found again.
    let shim =
      ExecutableSearch.mayBeShim(command, named: name)
      ? StartedCommands.launch(of: command, checksum: checksum) : nil
    let place = listedAt ?? (shim == nil ? nil : context.place())
    let started = StartedCommands.adding(name, shim: shim, isPastShim: passedOver != nil, at: place, to: note)
    // Whatever else leads back without end, in this process or through child processes, is stopped here.
    guard started.times <= mostInARow else {
      return .refuse(code: refusedCode, messages: [tooManyInARow(name, command)])
    }
    let startedVariable = Injection.Variable(name: KeystowVariable.started, value: Array(started.value.utf8))

    let directories = Directories(environment: context.environment, accountHome: context.accountHome)
    let configuration: Configuration
    do {
      configuration = try Configuration.read(directories)
    } catch {
      return refusal(error, name)
    }
    guard let entry = configuration.commands[name] else {
      // The line is for a link that outlived its entry. `keystow link` removes links only from the directory of
      // links of its own environment, so the launch says the line where that directory holds a link of this name,
      // and otherwise takes the link that started it for another configuration's and says nothing.
      let outlived = Paths.isLink(directories.shims + "/" + name)
      return .run(command: command, additions: [startedVariable], messages: outlived ? [notConfigured(name)] : [])
    }

    var repositoryDeclaration: Declaration?
    var messages: [String] = []
    var namesAlreadySet = Set<String>()
    if entry.takesRepository, let repository = Repository.find(from: context.workingDirectory) {
      namesAlreadySet = DotenvNames.names(for: repository, workingDirectory: context.workingDirectory)
      do {
        let found = try RepositoryDeclaration.find(
          in: repository, allowed: AllowedDeclarations(directory: directories.allowed))
        if let notice = found.notice { messages.append(prefix + notice) }
        repositoryDeclaration = found.declaration
      } catch {
        return refusal(error, name)
      }
    }

    let environment = context.environment
    let selection: VariantSelection
    do {
      selection = try VariantSelection.select(
        environment: environment, declarations: [entry.declaration] + (repositoryDeclaration.map { [$0] } ?? []))
    } catch {
      return .refuse(code: refusedCode, messages: [notStarted(name, reason(of: error))])
    }
    if let notice = selection.notice { messages.append(prefix + notice) }

    // Inside a launch the repository's declaration has been applied already, so nothing that was passed gives way.
    let alreadyPassed = PassedNames.parse(environment[KeystowVariable.passed])
    let givingWay = selection.isInsideLaunch ? [] : alreadyPassed
    let withholds = KeystowVariable.isSet(KeystowVariable.noReveal, in: environment)
    let storePath = configuration.store ?? directories.defaultStorePath
    let injection = Injection.resolve(
      InjectionRequest(
        declarations: [entry.declaration], repository: repositoryDeclaration, variant: selection.variant,
        isSet: { environment[$0] != nil || namesAlreadySet.contains($0) },
        givesWay: { givingWay.contains($0) && !namesAlreadySet.contains($0) },
        withholdsSecrets: withholds,
        openStore: { try Store(path: storePath, keeper: DeferredPasswordKeeper(context.makeKeeper)) }))

    messages += injection.notices(withheld: withholds).map { prefix + $0 }
    guard injection.missingRequired.isEmpty else {
      return .refuse(code: refusedCode, messages: messages + [missingRequired(name, injection.missingRequired)])
    }
    var additions = injection.variables
    if !selection.isInsideLaunch,
      let mark = outermostMark(
        takesRepository: entry.takesRepository, variant: selection.variant, passing: additions,
        passedBefore: alreadyPassed)
    {
      additions.append(mark)
    }
    additions.append(startedVariable)
    additions.sort { $0.name < $1.name }
    return .run(command: command, additions: additions, messages: messages)
  }

  /// The variable that marks what an outermost launch starts, or nil when it marks nothing. A command that takes the
  /// repository's declaration is marked as a launch when it passes anything or applies a variant. One that stands
  /// outside repositories is marked, when it passes anything, with the names of what it passed and of what
  /// `passedBefore` names.
  private static func outermostMark(
    takesRepository: Bool, variant: String?, passing additions: [Injection.Variable], passedBefore: Set<String>
  ) -> Injection.Variable? {
    if takesRepository {
      guard !additions.isEmpty || variant != nil else { return nil }
      return Injection.Variable(name: KeystowVariable.launch, value: Array((variant ?? "").utf8))
    }
    guard !additions.isEmpty else { return nil }
    let names = passedBefore.union(additions.map(\.name))
    return Injection.Variable(name: KeystowVariable.passed, value: Array(PassedNames.value(for: names).utf8))
  }

  /// The refusal for an error that stopped the launch.
  private static func refusal(_ error: Error, _ name: String) -> LaunchDecision {
    let message =
      (error as? KeystowError).map(failure) ?? notStarted(name, unexpectedFailure)
    return .refuse(code: refusedCode, messages: [message])
  }
}
