// For decision 0005: keystow's own age code, compiled from Sources/KeystowCore by check.zsh, behind the command line
// of the probe beside it, so that the `age` program can be set against it. It reads standard input and writes
// standard output. The passphrase comes from PROBE_PASSPHRASE and is a made-up string, never a secret.
// Usage: implementation encrypt < plaintext > file
//        implementation decrypt < file > plaintext
//        implementation time    (seals and opens 1 MiB at the work factor that keystow writes)
import Foundation

@main
enum Implementation {
  /// How long `body` takes, in milliseconds.
  static func milliseconds(_ body: () throws -> Void) rethrows -> Double {
    let start = DispatchTime.now().uptimeNanoseconds
    try body()
    return Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
  }

  static func main() {
    let passphrase = Array((ProcessInfo.processInfo.environment["PROBE_PASSPHRASE"] ?? "").utf8)
    do {
      switch CommandLine.arguments.dropFirst().first {
      case "encrypt":
        let input = [UInt8](FileHandle.standardInput.readDataToEndOfFile())
        FileHandle.standardOutput.write(Data(try AgeFile.seal(input, passphrase: passphrase)))
      case "decrypt":
        let input = [UInt8](FileHandle.standardInput.readDataToEndOfFile())
        FileHandle.standardOutput.write(Data(try AgeFile.open(input, passphrase: passphrase)))
      case "time":
        let payload = [UInt8](repeating: UInt8(ascii: "a"), count: 1 << 20)
        var file: [UInt8] = []
        var opened: [UInt8] = []
        let sealing = try milliseconds { file = try AgeFile.seal(payload, passphrase: passphrase) }
        let opening = try milliseconds { opened = try AgeFile.open(file, passphrase: passphrase) }
        precondition(opened == payload, "the payload did not come back")
        print(
          String(
            format: "1 MiB at the work factor %d: sealed in %.1f ms, opened in %.1f ms",
            AgeFile.workFactor, sealing, opening))
      default:
        FileHandle.standardError.write(Data("usage: implementation encrypt | decrypt | time\n".utf8))
        exit(2)
      }
    } catch {
      FileHandle.standardError.write(Data("implementation: \(error)\n".utf8))
      exit(1)
    }
  }
}
