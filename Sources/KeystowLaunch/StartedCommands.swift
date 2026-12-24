/// What `KEYSTOW_STARTED` holds, `TIMES` or `TIMES:PLACE:LAUNCH[:LAUNCH…]`: the note that a launch leaves for the
/// launches inside it, by which one knows how many came before it in a row, and that it was led back.
///
/// The list names the place of its processes and not their numbers, so that a command has the same environment each
/// time it is started.
struct StartedCommands: Equatable {
  /// What separates one field from the next.
  private static let separator = UInt8(ascii: ":")
  /// What a file begins with, and so what ends the checksum before it, and what ends the directory before a name.
  private static let directorySeparator = UInt8(ascii: "/")
  /// How a name or a file is written where it has `%`, the byte that begins a byte written in another way.
  private static let writtenPercent = Array("%25".utf8)
  /// How a name or a file is written where it has the byte that separates the fields.
  private static let writtenSeparator = Array("%3A".utf8)
  /// The fields that stand before the first launch: the times and the place.
  private static let fieldsBeforeLaunches = 2
  /// How many launches are listed at most, so that the variable cannot grow without end in a process that lives long.
  private static let mostListed = 50
  /// The offset basis of 32-bit FNV-1a.
  private static let checksumBasis: UInt32 = 0x811C_9DC5
  /// The prime of 32-bit FNV-1a.
  private static let checksumPrime: UInt32 = 0x0100_0193

  /// How many launches have come in a row, each inside the one before, whatever their names and however far apart.
  let times: Int
  /// Where the processes of ``launches`` stand, as ``LaunchContext/place`` gives it; nil when none is listed.
  let place: String?
  /// The launches at ``place`` that became a file which may be a shim, each as ``launch(of:checksum:)`` gives it, each
  /// distinct one once and the last one last.
  let launches: [String]

  private init(times: Int, place: String?, launches: [String]) {
    self.times = times
    self.place = place
    self.launches = launches
  }

  /// The note that `value`, the variable's value, holds; nil when it is malformed. The value is split on the byte `:`,
  /// so that a `:` followed by a combining mark still separates.
  init?(_ value: String) {
    let fields = value.utf8.split(separator: Self.separator, omittingEmptySubsequences: false)
      .map { String(decoding: $0, as: UTF8.self) }
    // A place without a launch is as malformed as an empty field.
    guard !fields.contains(""), fields.count != Self.fieldsBeforeLaunches, let times = Int(fields[0]), times > 0
    else { return nil }
    let launches = Array(fields.dropFirst(Self.fieldsBeforeLaunches))
    guard launches.allSatisfy(Self.hasChecksumAndFile) else { return nil }
    self.init(times: times, place: launches.isEmpty ? nil : fields[1], launches: launches)
  }

  /// Whether `launch` has a checksum, and after it a file.
  private static func hasChecksumAndFile(_ launch: String) -> Bool {
    guard let file = launch.utf8.firstIndex(of: directorySeparator) else { return false }
    return file > launch.utf8.startIndex
  }

  /// The variable's value.
  var value: String {
    var fields = [String(times)]
    if let place {
      fields.append(place)
      fields += launches
    }
    return fields.joined(separator: String(UnicodeScalar(Self.separator)))
  }

  /// A checksum of `arguments`, 16 bits in hexadecimal: 32-bit FNV-1a over the bytes of every argument, each followed
  /// by a NUL, folded by the exclusive or of its halves. It is that short on purpose: enough to tell two calls apart,
  /// and too little to find out the arguments from it, which may hold a secret and must not go into the environment.
  /// It can still rule out guesses at a short argument when the others are known.
  static func checksum(of arguments: [[UInt8]]) -> String {
    var sum = checksumBasis
    for argument in arguments {
      for byte in argument + [0] { sum = (sum ^ UInt32(byte)) &* checksumPrime }
    }
    return String((sum >> 16) ^ (sum & 0xFFFF), radix: 16)
  }

  /// A launch that becomes `file`, called with arguments of `checksum`, as the note lists it: the checksum, followed
  /// directly by the file.
  static func launch(of file: String, checksum: String) -> String {
    checksum + written(file)
  }

  /// `text`, a name or a file, as the note writes it: with `%` as `%25` and `:` as `%3A`.
  private static func written(_ text: String) -> String {
    var bytes: [UInt8] = []
    for byte in text.utf8 {
      switch byte {
      case UInt8(ascii: "%"): bytes += writtenPercent
      case separator: bytes += writtenSeparator
      default: bytes.append(byte)
      }
    }
    return String(decoding: bytes, as: UTF8.self)
  }

  /// The name of the command that the file of `launch` is, as the note writes it.
  private static func commandName(of launch: String) -> String {
    let parts = launch.utf8.split(separator: directorySeparator, omittingEmptySubsequences: false)
    return parts.last.map { String(decoding: $0, as: UTF8.self) } ?? ""
  }

  /// Whether the note lists `launch` among those at `place`.
  func lists(_ launch: String, at place: String?) -> Bool {
    self.place == place && launches.contains(launch)
  }

  /// The note of a launch of `name` at `place` after `note`, the one it was started with. `shim` is that launch as the
  /// note lists it when the file that it becomes may be a shim, and nil when it may not. `isPastShim` says that the
  /// launch passed over a listed file to get there. `place` is nil only when `note` has no list and `shim` is nil.
  ///
  /// The times go on from `note`, and stay at the largest number there is. The list of `note` goes on when it is about
  /// `place`: with `shim` added, or as it is for a program, which may stand between a shim and its return. A program
  /// that the launch reached past a shim ends the entries of `name`, since that shim has had its turn. Those of other
  /// names stay, as theirs may still be to come.
  static func adding(_ name: String, shim: String?, isPastShim: Bool, at place: String?, to note: StartedCommands?)
    -> StartedCommands
  {
    var times = 1
    if let note { times = note.times < Int.max ? note.times + 1 : note.times }
    var launches: [String] = []
    if let note, note.place == place { launches = note.launches }
    if let shim {
      launches.removeAll { $0 == shim }
      launches.append(shim)
      launches = Array(launches.suffix(mostListed))
    } else if isPastShim {
      let command = written(name)
      launches.removeAll { commandName(of: $0) == command }
    }
    return StartedCommands(times: times, place: launches.isEmpty ? nil : place, launches: launches)
  }
}
