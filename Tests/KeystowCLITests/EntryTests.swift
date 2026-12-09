import KeystowCore
import Testing

@testable import KeystowCLI

@Suite struct EntryTests {
  @Test(arguments: [["--help"], ["-h"], []])
  func helpGoesToStandardOutputAndExitsWithZero(_ arguments: [String]) {
    let streams = CapturedStreams()
    #expect(CLI.run(arguments, streams: streams) == 0)
    #expect(streams.output.contains("USAGE: keystow"))
    #expect(streams.error.isEmpty)
  }

  @Test func versionPrintsTheVersion() {
    let streams = CapturedStreams()
    #expect(CLI.run(["--version"], streams: streams) == 0)
    #expect(streams.output == Keystow.version + "\n")
    #expect(streams.error.isEmpty)
  }

  @Test(arguments: [["--bogus"], ["bogus"], ["--verbose", "ls"], ["--json"]])
  func usageErrorsExitWithTwoOnStandardError(_ arguments: [String]) {
    let streams = CapturedStreams()
    #expect(CLI.run(arguments, streams: streams) == CLI.usageExitCode)
    #expect(streams.error.contains("Error:"))
    #expect(streams.output.isEmpty)
  }
}
