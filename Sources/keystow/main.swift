import Foundation
import KeystowCLI
import KeystowLaunch

// Only the name `keystow` runs the command-line interface. Under any other name, that of a link to keystow, it is the
// launch of that command (decisions 0001 and 0004).
let programName = URL(fileURLWithPath: CommandLine.arguments.first ?? "keystow").lastPathComponent
guard programName == "keystow" else { Launch.run(name: programName) }
exit(CLI.run(Array(CommandLine.arguments.dropFirst()), context: .standard()))
