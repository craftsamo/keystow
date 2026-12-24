import ArgumentParser
import KeystowCore

/// keystow's command-line interface, run with a command line and a ``Context``.
public enum CLI {
  /// The exit code of a usage error: an unknown command or option, a missing or extra argument, or an option before
  /// the command name. ArgumentParser's own code for it, `EX_USAGE`, is mapped to this one.
  public static let usageExitCode: Int32 = 2

  /// Parses `arguments`, the command line without the program's name, runs the command they name in `context`, and
  /// returns the exit code of decision 0003. Help and the version go to standard output, and errors to standard error.
  public static func run(_ arguments: [String], context: Context) -> Int32 {
    do {
      var command = try Root.parseAsRoot(arguments)
      try Context.$current.withValue(context) { try command.run() }
      return 0
    } catch let error as KeystowError {
      return fail(error, context: context)
    } catch {
      let code = Root.exitCode(for: error)
      let message = Root.fullMessage(for: error)
      if code == .success {
        do {
          if !message.isEmpty { try context.streams.output(message + "\n") }
          return 0
        } catch {
          return fail(.outputUnwritable, context: context)
        }
      }
      if code == .validationFailure {
        context.streams.error(usageError(message))
        return usageExitCode
      }
      if !message.isEmpty { context.streams.error(message + "\n") }
      return code.rawValue
    }
  }

  /// Says `error` on standard error, and returns its exit code.
  private static func fail(_ error: KeystowError, context: Context) -> Int32 {
    context.streams.error("keystow: \(error.message)\n")
    return error.exitCode
  }

  /// The message for a usage error. ArgumentParser's own message quotes the arguments, and an argument may be a value
  /// passed by mistake, so only its usage lines, which come from the commands' definitions, are kept.
  static func usageError(_ message: String) -> String {
    let lines = message.split(separator: "\n", omittingEmptySubsequences: false)
    let usage = lines.drop { !$0.hasPrefix("Usage:") }.joined(separator: "\n")
    return "keystow: the command line is not valid\n" + (usage.isEmpty ? "" : usage + "\n")
  }
}

/// keystow's root command. It takes no option but `--help` and `--version`, so nothing comes before a command name.
/// With no command it opens the interface at a terminal, and prints its usage anywhere else (decision 0008).
struct Root: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "keystow",
    abstract: "Keep developer secrets in a keychain of keystow's own.",
    version: Keystow.version,
    subcommands: [
      LsCommand.self, ShowCommand.self, CheckCommand.self, OpenCommand.self, SetCommand.self, EditCommand.self,
      MvCommand.self, RmCommand.self, ImportCommand.self, RestoreCommand.self, RecoverCommand.self, LinkCommand.self,
      AllowCommand.self, GetCommand.self, ExportCommand.self, BackupCommand.self, RekeyCommand.self, RunCommand.self,
    ]
  )

  mutating func run() throws {
    let context = Context.running
    guard Interface.opens(in: context) else { throw CleanExit.helpRequest(Root.self) }
    try Interface.run(in: context, input: context.interfaceTerminal.input, output: context.interfaceTerminal.output)
  }
}
