import Darwin

/// This process's standard input, output and error, as descriptors: none of their numbers goes to a file that keystow
/// opens, and a write to one that fails does not end the process.
public enum StandardDescriptors {
  /// Takes the number of each standard stream that the process was started without, so that no file opened later gets
  /// it and receives what is written to that stream. Each such number holds `/dev/null`, opened the other way round, so
  /// a read from standard input and a write to standard output or error fail as on a closed descriptor. It is closed on
  /// `execve`, so the program that the process becomes finds the stream closed. A number that cannot be taken is left
  /// as it is.
  public static func reserveClosed() {
    for number in STDIN_FILENO...STDERR_FILENO {
      guard fcntl(number, F_GETFD) == -1, errno == EBADF else { continue }
      let otherWay = number == STDIN_FILENO ? O_WRONLY : O_RDONLY
      // The lowest free number is this one, since the lower ones are taken by now.
      let opened = open("/dev/null", otherWay | O_CLOEXEC)
      if opened >= 0, opened != number { close(opened) }
    }
  }

  /// Writes all of `bytes` to `descriptor`, waiting while it takes no more, and returns whether everything was written.
  /// It leaves every signal as it is.
  public static func write(_ bytes: [UInt8], to descriptor: Int32) -> Bool {
    bytes.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) -> Bool in
      var written = 0
      while written < buffer.count {
        let count = Darwin.write(descriptor, buffer.baseAddress! + written, buffer.count - written)
        if count > 0 {
          written += count
        } else if count < 0, errno == EAGAIN {
          // Another program that shares the open file may have made it non-blocking.
          var waiting = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
          _ = poll(&waiting, 1, -1)
        } else if count == 0 || errno != EINTR {
          return false
        }
      }
      return true
    }
  }

  /// Writes `text` to `descriptor` in one go, and drops it when it cannot be written. SIGPIPE is ignored meanwhile, so
  /// that a pipe that nobody reads does not end the process, and then has its former action again: an ignored signal is
  /// inherited through `execve`, and a program started afterwards must find what keystow was started with.
  public static func writeMessage(_ text: String, to descriptor: Int32 = STDERR_FILENO) {
    var ignoring = sigaction()
    ignoring.__sigaction_u.__sa_handler = SIG_IGN
    sigemptyset(&ignoring.sa_mask)
    var former = sigaction()
    let ignored = sigaction(SIGPIPE, &ignoring, &former) == 0
    _ = write(Array(text.utf8), to: descriptor)
    if ignored { sigaction(SIGPIPE, &former, nil) }
  }
}
