import Darwin

/// Where a process stands in the tree of processes, as `KEYSTOW_STARTED` names it: the number of its ancestors. A child
/// stands one deeper than its parent, and `execve` changes nothing.
///
/// What it cannot tell: a process whose ancestor has ended stands higher than before, so a launch in it takes its own
/// list for another place's and the shim runs once more, or takes a list that it inherited from higher up for its own.
enum ProcessPlace {
  /// The process that has no parent.
  private static let firstProcess: pid_t = 1
  /// How many ancestors the walk passes at most, far more than there can be processes. A walk that gets so far goes in
  /// a circle, as it may when a process's number is taken again while it walks.
  private static let longestWalk = 100_000

  /// The place of this process.
  static func current() -> String {
    place(of: getpid(), parent: parent(of:), itself: itself)
  }

  /// The place of `process`, where `parent` reads the number of a process's parent, or gives nil when it cannot: the
  /// number of ancestors that can be read, up to the first process, which has no parent to read. When not even the
  /// parent of `process` can be read, though it is not the first process, or when the walk does not end, it is what
  /// `itself` gives.
  static func place(of process: pid_t, parent: (pid_t) -> pid_t?, itself: () -> String) -> String {
    guard process != firstProcess else { return String(0) }
    guard var ancestor = parent(process) else { return itself() }
    var count = 0
    while count < longestWalk {
      if ancestor == firstProcess { return String(count + 1) }
      guard let next = parent(ancestor) else { return count == 0 ? itself() : String(count) }
      count += 1
      ancestor = next
    }
    return itself()
  }

  /// The number of the parent of the process numbered `process`, or nil when it cannot be read. The short description
  /// of a process is given of a process of root too, as `login` is, where the full one is refused.
  static func parent(of process: pid_t) -> pid_t? {
    var info = proc_bsdshortinfo()
    let size = Int32(MemoryLayout<proc_bsdshortinfo>.stride)
    guard proc_pidinfo(process, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size else { return nil }
    return pid_t(bitPattern: info.pbsi_ppid)
  }

  /// This process as opposed to every other, dead or alive: its number and the moment it began, in seconds and
  /// microseconds, which cannot be taken for a number of ancestors. Both stay the same through `execve`.
  private static func itself() -> String {
    let number = getpid()
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
    guard proc_pidinfo(number, PROC_PIDTBSDINFO, 0, &info, size) == size else { return "\(number).0.0" }
    return "\(number).\(info.pbi_start_tvsec).\(info.pbi_start_tvusec)"
  }
}
