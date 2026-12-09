import KeystowCore
import Testing

@testable import KeystowCLI

@Suite struct EntryTests {
  @Test(arguments: [["--help"], ["-h"], []])
  func helpGoesToStandardOutputAndExitsWithZero(_ arguments: [String]) {
    let result = run(arguments)
    #expect(result.code == 0)
    #expect(result.output.contains("USAGE: keystow"))
    #expect(result.error.isEmpty)
  }

  @Test func versionPrintsTheVersion() {
    let result = run(["--version"])
    #expect(result.code == 0)
    #expect(result.output == Keystow.version + "\n")
    #expect(result.error.isEmpty)
  }

  @Test(arguments: [["--bogus"], ["bogus"], ["--verbose", "ls"], ["--json"]])
  func usageErrorsExitWithTwoOnStandardError(_ arguments: [String]) {
    let result = run(arguments)
    #expect(result.code == CLI.usageExitCode)
    #expect(result.error.hasPrefix("keystow: the command line is not valid\n"))
    #expect(result.output.isEmpty)
  }

  @Test(arguments: [
    "---BEGIN not-a-real-key---\nAAAA\n---END---", "-not-a-real-token", "not-a-real-token", "it's-not-a-real-token",
  ])
  func neverRepeatsAnArgumentInAUsageError(_ argument: String) {
    let result = run([argument])
    #expect(result.code == CLI.usageExitCode)
    #expect(!result.error.contains("not-a-real"))
  }
}
