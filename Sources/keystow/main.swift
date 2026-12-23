import Foundation
import KeystowCLI
import KeystowCore
import KeystowLaunch

// This comes first, before anything that could open a file: a file would take the number of a standard stream that
// keystow was started without, and would receive what is written to that stream.
StandardDescriptors.reserveClosed()

// Only the name `keystow` runs the command-line interface. Under any other name, that of a link to keystow, it is the
// launch of that command (decisions 0001 and 0004).
let programName = URL(fileURLWithPath: CommandLine.arguments.first ?? "keystow").lastPathComponent
guard programName == "keystow" else { Launch.run(name: programName) }
exit(CLI.run(Array(CommandLine.arguments.dropFirst()), context: .standard()))
