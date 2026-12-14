import ArgumentParser
import KeystowCore
import KeystowLaunch

/// `keystow run VAR=NAME... -- COMMAND [ARGUMENT...]`, a reveal command: starts a command with each variable set to
/// the value of the item that the command line names for it, whatever the item's exposure, after one Touch ID dialog
/// for the protected items among them (decision 0006). keystow replaces itself with the command, and where it starts
/// none it exits as a launch does (decision 0004).
struct RunCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "run",
    abstract: "Start a command with variables set to the values of the items that are named.",
    usage: "keystow run <VAR=NAME> ... -- <command> [<argument> ...]")

  // Everything from the first variable on is taken as it is written, the `--` and the command's own options among
  // it, so that no argument of the command is read as an option of keystow's.
  @Argument(
    parsing: .captureForPassthrough,
    help: "The variables to set, each as VAR=NAME with the name of an item, then --, the command and its arguments.")
  var arguments: [String] = []

  /// What separates the variables from the command.
  private static let terminator = "--"
  /// What asks for the usage, which is taken with the rest when it comes first.
  private static let helpFlags = ["--help", "-h"]

  /// One variable to set, and the item whose value it gets.
  private struct Request {
    let variable: String
    let item: ItemName
  }

  // The reasons a command line is refused. Each is a fixed phrase: none repeats an argument, which may be a value
  // passed by mistake.
  private static let noAssignment = "run needs a variable to set, written VAR=NAME"
  private static let noCommand = "run needs a command to start, after --"
  private static let notAnAssignment = "a variable is set as VAR=NAME, with the name of an item"
  private static let notAVariable =
    "a variable's name is letters, digits and _, with no digit first, and does not start with "
    + VariableName.reservedPrefix
  private static let setTwice = "a variable is set once"

  func run() throws {
    let context = Context.running
    if let first = arguments.first, Self.helpFlags.contains(first) { throw CleanExit.helpRequest(self) }
    // The command line is read first, so a usage error is one whatever the store holds.
    let separator = arguments.firstIndex(of: Self.terminator) ?? arguments.endIndex
    let requests = try requests(arguments[..<separator])
    let command = Array(arguments[separator...].dropFirst())
    guard let name = command.first else { throw KeystowError.invalidUsage(reason: Self.noCommand) }
    do {
      try start(name, command, with: requests, context)
    } catch let error as KeystowError {
      // Whatever keeps keystow from starting the command is a refusal, as it is for a launch.
      context.streams.error("keystow: \(error.message)\n")
      throw ExitCode(Launch.refusedCode)
    }
  }

  /// What `assignments`, the arguments before the `--`, ask for, in their order. Throws a usage error for an
  /// argument that is no `VAR=NAME`, a variable that a declaration could not name either, a name that no item may
  /// have, and a variable set twice.
  private func requests(_ assignments: ArraySlice<String>) throws -> [Request] {
    guard !assignments.isEmpty else { throw KeystowError.invalidUsage(reason: Self.noAssignment) }
    var requests: [Request] = []
    for assignment in assignments {
      guard let equals = assignment.firstIndex(of: "=") else {
        throw KeystowError.invalidUsage(reason: Self.notAnAssignment)
      }
      let variable = String(assignment[..<equals])
      guard VariableName.mayBeDeclared(variable) else { throw KeystowError.invalidUsage(reason: Self.notAVariable) }
      guard !requests.contains(where: { $0.variable == variable }) else {
        throw KeystowError.invalidUsage(reason: Self.setTwice)
      }
      requests.append(
        Request(variable: variable, item: try ItemName(String(assignment[assignment.index(after: equals)...]))))
    }
    return requests
  }

  /// Starts the command named `name`, with `command` for its arguments, of which `name` is the first: finds its file,
  /// reads the items, and replaces the process. It returns only in a test.
  private func start(_ name: String, _ command: [String], with requests: [Request], _ context: Context) throws {
    try context.refuseWhileNotRevealing()
    // The command is found before anything is read, so that nobody is asked for a touch for a command that is not
    // there.
    let path = context.environment["PATH"] ?? Launch.defaultPath
    guard let file = ExecutableSearch.file(for: name, inPath: path, from: context.workingDirectory) else {
      context.streams.error(Launch.commandNotFound(name) + "\n")
      throw ExitCode(Launch.notFoundCode)
    }
    let variables =
      try values(for: requests, onBehalfOf: name, context) + passed(without: requests, context)
    do {
      try context.replaceProcess(file, command, variables)
    } catch {
      context.streams.error(Launch.cannotBeRun(file) + "\n")
      throw ExitCode(Launch.cannotRunCode)
    }
  }

  /// `KEYSTOW_PASSED` without the variables that `requests` set, so that a launch inside the command leaves them as
  /// `run` set them; none when the environment has none or it names none of them. A variable cannot be removed, so
  /// it is empty when no name is left.
  private func passed(without requests: [Request], _ context: Context) -> [Injection.Variable] {
    let names = PassedNames.parse(context.environment[KeystowVariable.passed])
    let kept = names.subtracting(requests.map(\.variable))
    guard kept.count < names.count else { return [] }
    return [Injection.Variable(name: KeystowVariable.passed, value: Array(PassedNames.value(for: kept).utf8))]
  }

  /// The variables to set, each with the value of its item. The protected items among them are opened together,
  /// each once, under one dialog whose reason names the command, and nothing is asked of the Mac's keys when there
  /// is none.
  private func values(for requests: [Request], onBehalfOf command: String, _ context: Context) throws
    -> [Injection.Variable]
  {
    let store = try context.makeStore()
    var values: [ItemName: SecretValue] = [:]
    var sealed: [(name: ItemName, sealed: SealedValue)] = []
    for request in requests where values[request.item] == nil {
      // The exposure is read with the data, in one read, so that it is about that very data.
      let (document, data) = try store.reveal(request.item)
      values[request.item] = data
      if document.exposure == .protected {
        sealed.append((request.item, try Protection.sealedValue(of: request.item, in: data)))
      }
    }
    if !sealed.isEmpty {
      let reason = Protection.reasonToRead(sealed.map(\.name), for: command)
      let opened = try context.protection(of: store).open(sealed, reason: reason)
      for (item, value) in zip(sealed, opened) { values[item.name] = value }
    }
    return requests.compactMap { request in
      values[request.item].map { Injection.Variable(name: request.variable, value: $0.data) }
    }
  }
}
