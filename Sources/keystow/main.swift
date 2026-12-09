import Foundation
import KeystowCLI

/// The exit code when keystow fails before it could launch a command, as POSIX `env` and GNU `timeout` use it.
let launchFailureExitCode: Int32 = 125

// Only the name `keystow` runs the command-line interface; any other name, that of a link to keystow, will run that
// command's shim once wrapped commands exist.
let programName = URL(fileURLWithPath: CommandLine.arguments.first ?? "keystow").lastPathComponent
guard programName == "keystow" else {
  FileHandle.standardError.write(
    Data("keystow: started as \(programName), but wrapped commands are not supported yet\n".utf8))
  exit(launchFailureExitCode)
}
exit(CLI.run(Array(CommandLine.arguments.dropFirst()), streams: StandardStreams()))
