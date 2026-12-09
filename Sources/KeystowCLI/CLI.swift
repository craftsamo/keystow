import ArgumentParser
import KeystowCore

/// keystow's command-line interface, run with a command line and the streams it writes to.
public enum CLI {
  /// The exit code of a usage error: an unknown command or option, a missing or extra argument, or an option before
  /// the command name. ArgumentParser's own code for it, `EX_USAGE`, is mapped to this one.
  public static let usageExitCode: Int32 = 2

  /// Parses `arguments`, the command line without the program's name, runs the command they name, and returns the
  /// exit code. Help and the version go to standard output, and errors to standard error.
  public static func run(_ arguments: [String], streams: some Streams) -> Int32 {
    do {
      var command = try Root.parseAsRoot(arguments)
      try command.run()
      return 0
    } catch {
      let code = Root.exitCode(for: error)
      let message = Root.fullMessage(for: error)
      if code == .success {
        if !message.isEmpty { streams.output(message + "\n") }
        return 0
      }
      if !message.isEmpty { streams.error(message + "\n") }
      return code == .validationFailure ? usageExitCode : code.rawValue
    }
  }
}

/// keystow's root command. It takes no option but `--help` and `--version`, so nothing comes before a command name.
struct Root: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "keystow",
    abstract: "Keep developer secrets in a keychain of keystow's own.",
    version: Keystow.version,
    subcommands: []
  )
}
