import Darwin

/// Waits until descriptors can be read or written, with `select(2)`. It is used instead of `poll(2)`, which on macOS
/// does not wait on `/dev/tty`, but answers at once with POLLNVAL.
public enum DescriptorWait {
  /// What ended a wait.
  public enum Outcome: Equatable, Sendable {
    /// These descriptors can be read, or written: a read or a write on them does not wait. A descriptor at its end
    /// counts as ready.
    case ready(Set<Int32>)
    /// Nothing came in the time that was given.
    case timedOut
    /// A signal came first, or the system was short of what the wait takes for a moment. Nothing is known of the
    /// descriptors, and another wait may do.
    case interrupted
    /// The wait is not possible, as for a descriptor that is not open.
    case failed
  }

  /// Waits until one of `reading` can be read or one of `writing` can be written, for at most `milliseconds`; a
  /// negative number waits for ever.
  public static func wait(reading: [Int32] = [], writing: [Int32] = [], milliseconds: Int32) -> Outcome {
    let descriptors: [Int32] = reading + writing
    // An `fd_set` has a bit for each number below `FD_SETSIZE`, and for no other. That each is open is asked here,
    // since `select` passes over a closed one whose number is past the end of the process's table of descriptors.
    guard descriptors.allSatisfy({ $0 >= 0 && $0 < FD_SETSIZE && fcntl($0, F_GETFD) != -1 }) else { return .failed }
    var readable = fd_set()
    var writable = fd_set()
    for descriptor in reading { __darwin_fd_set(descriptor, &readable) }
    for descriptor in writing { __darwin_fd_set(descriptor, &writable) }
    let count: Int32 = (descriptors.max() ?? -1) + 1
    let result: Int32
    if milliseconds < 0 {
      result = select(count, &readable, &writable, nil, nil)
    } else {
      var timeout = timeval(tv_sec: Int(milliseconds / 1000), tv_usec: (milliseconds % 1000) * 1000)
      result = select(count, &readable, &writable, nil, &timeout)
    }
    if result < 0 { return errno == EINTR || errno == EAGAIN ? .interrupted : .failed }
    if result == 0 { return .timedOut }
    var ready: Set<Int32> = []
    for descriptor in reading where __darwin_fd_isset(descriptor, &readable) != 0 { ready.insert(descriptor) }
    for descriptor in writing where __darwin_fd_isset(descriptor, &writable) != 0 { ready.insert(descriptor) }
    return .ready(ready)
  }
}
