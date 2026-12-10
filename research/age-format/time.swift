// A probe for decision 0005, not part of keystow: checks the scrypt beside it against the test vectors of RFC 7914,
// section 12, then times it at the parameters of the age format: r = 8, p = 1, a key of 32 bytes and N = 2^work
// factor. Its inputs are fixed strings that are no secret.
// Usage: time RUNS FACTOR...
import Foundation

@main
enum Time {
  /// RFC 7914, section 12, without its fourth vector, which needs 1 GiB.
  static let vectors: [(password: String, salt: String, n: Int, r: Int, p: Int, expected: String)] = [
    (
      "", "", 16, 1, 1,
      "77d6576238657b203b19ca42c18a0497f16b4844e3074ae8dfdffa3fede21442"
        + "fcd0069ded0948f8326a753a0fc81f17e8d3e0fb2e0d3628cf35e20c38d18906"
    ),
    (
      "password", "NaCl", 1024, 8, 16,
      "fdbabe1c9d3472007856e7190d01e9fe7c6ad7cbc8237830e77376634b373162"
        + "2eaf30d92e22a3886ff109279d9830dac727afb94a83ee6d8360cbdfa2cc0640"
    ),
    (
      "pleaseletmein", "SodiumChloride", 16384, 8, 1,
      "7023bdcb3afd7348461c06cd81fd38ebfda8fbba904f8e3ea9b543f6545da1f2"
        + "d5432955613f0fcf62d49705242a9af9e61e85dc0d651e40dfcf017b45575887"
    ),
  ]

  static func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02x", $0) }.joined() }

  static func main() {
    for vector in vectors {
      let derived = scrypt(
        Array(vector.password.utf8), Array(vector.salt.utf8), n: vector.n, r: vector.r, p: vector.p, length: 64)
      let matches = hex(derived) == vector.expected
      print("RFC 7914, N = \(vector.n), r = \(vector.r), p = \(vector.p): \(matches ? "matches" : "DIFFERS")")
      if !matches { exit(1) }
    }

    let numbers = CommandLine.arguments.dropFirst().compactMap { Int($0) }
    guard let runs = numbers.first, runs > 0 else { return }
    let salt = Array("age-encryption.org/v1/scrypt0123456789abcdef".utf8)
    for factor in numbers.dropFirst() {
      var times: [Double] = []
      for _ in 0..<runs {
        let start = DispatchTime.now().uptimeNanoseconds
        _ = scrypt(Array("measurement".utf8), salt, n: 1 << factor, r: 8, p: 1, length: 32)
        times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
      }
      times.sort()
      print(
        String(
          format: "work factor %2d, %4d MiB: median %8.1f ms, slowest %8.1f ms of %d",
          factor, (1 << factor) / 1024, times[times.count / 2], times[times.count - 1], runs))
    }
  }
}
