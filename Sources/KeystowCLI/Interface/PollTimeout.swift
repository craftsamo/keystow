/// How long a wait for a deadline is, in the milliseconds that `DescriptorWait` and `poll(2)` take.
enum PollTimeout {
  /// The timeout for no deadline: for ever.
  static let forever: Int32 = -1

  /// The time left until `deadline`, as a timeout: whole milliseconds, rounded up. Never negative, as a negative
  /// timeout waits for ever: a deadline that has passed is 0, and `nil` is `forever`.
  static func milliseconds(until deadline: ContinuousClock.Instant?) -> Int32 {
    guard let deadline else { return forever }
    let remaining = deadline - ContinuousClock.now
    guard remaining > .zero else { return 0 }
    let (seconds, attoseconds) = remaining.components
    let attosecondsPerMillisecond: Int64 = 1_000_000_000_000_000
    guard seconds < Int64(Int32.max) / 1000 else { return Int32.max }
    return Int32(seconds * 1000 + (attoseconds + attosecondsPerMillisecond - 1) / attosecondsPerMillisecond)
  }
}
