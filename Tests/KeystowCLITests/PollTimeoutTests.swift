import Testing

@testable import KeystowCLI

@Suite struct PollTimeoutTests {
  @Test func noDeadlineWaitsForever() {
    #expect(PollTimeout.milliseconds(until: nil) == PollTimeout.forever)
  }

  @Test func aDeadlineThatHasPassedIsZeroNeverNegative() {
    for ago in [Duration.zero, .milliseconds(-1), .milliseconds(-500), .seconds(-2), .seconds(-100_000)] {
      #expect(PollTimeout.milliseconds(until: ContinuousClock.now + ago) == 0)
    }
  }

  @Test func aDeadlineAheadIsInWholeMillisecondsRoundedUp() {
    let seconds = PollTimeout.milliseconds(until: ContinuousClock.now + .seconds(2))
    #expect(seconds > 1_000 && seconds <= 2_000)
    let moment = PollTimeout.milliseconds(until: ContinuousClock.now + .microseconds(100))
    #expect(moment == 1 || moment == 0)
    #expect(PollTimeout.milliseconds(until: ContinuousClock.now + .seconds(10_000_000_000)) == Int32.max)
  }
}
