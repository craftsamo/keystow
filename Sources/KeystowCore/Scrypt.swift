import CryptoKit
import Foundation

/// scrypt (RFC 7914), with which the age format turns a passphrase into a key, and which no framework of Apple's
/// computes. Its one round of PBKDF2 is on CryptoKit's HMAC.
///
/// The words of a block are read from memory as they lie there, which is little-endian on every machine that keystow
/// runs on.
enum Scrypt {
  /// The memory that a cost asks for could not be had.
  struct OutOfMemory: Error, Equatable {}

  /// The bytes of one block in scrypt's terms, per unit of the block size r.
  private static let bytesPerBlockSize = 128
  /// The 32-bit words of one block, per unit of the block size r.
  private static let wordsPerBlockSize = 32
  /// The largest cost that a 32-bit word can index: ROMix picks a row of the table by the low word of a block.
  private static let maximumCost = 1 << 32
  /// The 32-bit words of one Salsa20/8 block, of which a block holds 2r.
  private static let wordsPerSalsaBlock = 16

  /// Rotates `x` left by `n` bits.
  @inline(__always)
  private static func rotateLeft(_ x: UInt32, _ n: UInt32) -> UInt32 { (x << n) | (x >> (32 &- n)) }

  /// The Salsa20/8 core, in place on 16 words.
  @inline(__always)
  private static func salsa8(_ b: UnsafeMutablePointer<UInt32>) {
    var x0 = b[0]
    var x1 = b[1]
    var x2 = b[2]
    var x3 = b[3]
    var x4 = b[4]
    var x5 = b[5]
    var x6 = b[6]
    var x7 = b[7]
    var x8 = b[8]
    var x9 = b[9]
    var x10 = b[10]
    var x11 = b[11]
    var x12 = b[12]
    var x13 = b[13]
    var x14 = b[14]
    var x15 = b[15]
    for _ in 0..<4 {
      x4 ^= rotateLeft(x0 &+ x12, 7)
      x8 ^= rotateLeft(x4 &+ x0, 9)
      x12 ^= rotateLeft(x8 &+ x4, 13)
      x0 ^= rotateLeft(x12 &+ x8, 18)
      x9 ^= rotateLeft(x5 &+ x1, 7)
      x13 ^= rotateLeft(x9 &+ x5, 9)
      x1 ^= rotateLeft(x13 &+ x9, 13)
      x5 ^= rotateLeft(x1 &+ x13, 18)
      x14 ^= rotateLeft(x10 &+ x6, 7)
      x2 ^= rotateLeft(x14 &+ x10, 9)
      x6 ^= rotateLeft(x2 &+ x14, 13)
      x10 ^= rotateLeft(x6 &+ x2, 18)
      x3 ^= rotateLeft(x15 &+ x11, 7)
      x7 ^= rotateLeft(x3 &+ x15, 9)
      x11 ^= rotateLeft(x7 &+ x3, 13)
      x15 ^= rotateLeft(x11 &+ x7, 18)
      x1 ^= rotateLeft(x0 &+ x3, 7)
      x2 ^= rotateLeft(x1 &+ x0, 9)
      x3 ^= rotateLeft(x2 &+ x1, 13)
      x0 ^= rotateLeft(x3 &+ x2, 18)
      x6 ^= rotateLeft(x5 &+ x4, 7)
      x7 ^= rotateLeft(x6 &+ x5, 9)
      x4 ^= rotateLeft(x7 &+ x6, 13)
      x5 ^= rotateLeft(x4 &+ x7, 18)
      x11 ^= rotateLeft(x10 &+ x9, 7)
      x8 ^= rotateLeft(x11 &+ x10, 9)
      x9 ^= rotateLeft(x8 &+ x11, 13)
      x10 ^= rotateLeft(x9 &+ x8, 18)
      x12 ^= rotateLeft(x15 &+ x14, 7)
      x13 ^= rotateLeft(x12 &+ x15, 9)
      x14 ^= rotateLeft(x13 &+ x12, 13)
      x15 ^= rotateLeft(x14 &+ x13, 18)
    }
    b[0] &+= x0
    b[1] &+= x1
    b[2] &+= x2
    b[3] &+= x3
    b[4] &+= x4
    b[5] &+= x5
    b[6] &+= x6
    b[7] &+= x7
    b[8] &+= x8
    b[9] &+= x9
    b[10] &+= x10
    b[11] &+= x11
    b[12] &+= x12
    b[13] &+= x13
    b[14] &+= x14
    b[15] &+= x15
  }

  /// A Salsa20/8 block as a tuple, which lives on the stack, so that BlockMix needs no allocation for its running block.
  private typealias SalsaBlock = (
    UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32,
    UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32
  )

  /// scryptBlockMix on 2r blocks of 16 words: `b` is replaced, `y` is scratch of the same size.
  @inline(__always)
  private static func blockMix(_ b: UnsafeMutablePointer<UInt32>, _ y: UnsafeMutablePointer<UInt32>, _ r: Int) {
    let last = b + (2 * r - 1) * wordsPerSalsaBlock
    var running = last.withMemoryRebound(to: SalsaBlock.self, capacity: 1) { $0.pointee }
    withUnsafeMutablePointer(to: &running) { tuple in
      tuple.withMemoryRebound(to: UInt32.self, capacity: wordsPerSalsaBlock) { x in
        for i in 0..<(2 * r) {
          let block = b + i * wordsPerSalsaBlock
          for k in 0..<wordsPerSalsaBlock { x[k] ^= block[k] }
          salsa8(x)
          let out = y + ((i / 2) + (i % 2) * r) * wordsPerSalsaBlock
          for k in 0..<wordsPerSalsaBlock { out[k] = x[k] }
        }
        for k in 0..<wordsPerSalsaBlock { x[k] = 0 }
      }
    }
    b.update(from: y, count: wordsPerBlockSize * r)
  }

  /// scryptROMix on one block of 128r bytes, held as 32r little-endian words, with `v` as its table of `n` blocks. The
  /// index into the table comes from one 32-bit word, so `n` is at most 2^32.
  private static func roMix(
    _ b: UnsafeMutablePointer<UInt32>, table v: UnsafeMutablePointer<UInt32>, scratch y: UnsafeMutablePointer<UInt32>,
    n: Int, r: Int
  ) {
    let words = wordsPerBlockSize * r
    for i in 0..<n {
      (v + i * words).update(from: b, count: words)
      blockMix(b, y, r)
    }
    for _ in 0..<n {
      let j = Int(b[(2 * r - 1) * wordsPerSalsaBlock]) & (n - 1)
      let row = v + j * words
      for k in 0..<words { b[k] ^= row[k] }
      blockMix(b, y, r)
    }
  }

  /// PBKDF2-HMAC-SHA256 with one iteration, the only form scrypt uses.
  private static func pbkdf2Once(_ password: [UInt8], _ salt: [UInt8], _ length: Int) -> [UInt8] {
    let key = SymmetricKey(data: password)
    var out: [UInt8] = []
    out.reserveCapacity(length)
    var block: UInt32 = 1
    while out.count < length {
      var mac = HMAC<SHA256>(key: key)
      mac.update(data: salt)
      mac.update(data: withUnsafeBytes(of: block.bigEndian) { Array($0) })
      out.append(contentsOf: mac.finalize().prefix(length - out.count))
      block += 1
    }
    return out
  }

  /// Overwrites `size` bytes at `pointer` with zeros in a way that the compiler may not drop, then frees them.
  private static func wipeAndFree(_ pointer: UnsafeMutableRawPointer?, size: Int) {
    guard let pointer else { return }
    _ = memset_s(pointer, size, 0, size)
    free(pointer)
  }

  /// The key of `length` bytes that scrypt derives from `password` and `salt`. `cost` is N, a power of two above 1
  /// and at most 2^32, `blockSize` is r and `parallelization` is p. It takes 128 × r × N bytes of memory, which are
  /// wiped before they are freed, since they follow from the password.
  static func deriveKey(
    password: [UInt8], salt: [UInt8], cost: Int, blockSize: Int, parallelization: Int, length: Int
  ) throws -> [UInt8] {
    precondition(
      cost > 1 && cost & (cost - 1) == 0 && cost <= maximumCost, "scrypt's cost is a power of two from 2 to 2^32")
    precondition(blockSize > 0 && parallelization > 0 && length > 0, "scrypt's sizes are above 0")

    let (blockBytes, blockOverflow) = blockSize.multipliedReportingOverflow(by: bytesPerBlockSize)
    let (tableBytes, tableOverflow) = blockBytes.multipliedReportingOverflow(by: cost)
    let (derivedBytes, derivedOverflow) = blockBytes.multipliedReportingOverflow(by: parallelization)
    guard !blockOverflow, !tableOverflow, !derivedOverflow else { throw OutOfMemory() }

    let table = malloc(tableBytes)
    let scratch = malloc(blockBytes)
    defer {
      wipeAndFree(table, size: tableBytes)
      wipeAndFree(scratch, size: blockBytes)
    }
    guard let table, let scratch else { throw OutOfMemory() }
    let tableWords = table.bindMemory(to: UInt32.self, capacity: tableBytes / MemoryLayout<UInt32>.size)
    let scratchWords = scratch.bindMemory(to: UInt32.self, capacity: blockBytes / MemoryLayout<UInt32>.size)

    var derived = pbkdf2Once(password, salt, derivedBytes)
    defer { derived.withUnsafeMutableBytes { _ = memset_s($0.baseAddress!, $0.count, 0, $0.count) } }
    derived.withUnsafeMutableBytes { raw in
      let words = raw.bindMemory(to: UInt32.self).baseAddress!
      for i in 0..<parallelization {
        roMix(
          words + i * wordsPerBlockSize * blockSize, table: tableWords, scratch: scratchWords, n: cost, r: blockSize)
      }
    }
    return pbkdf2Once(password, derived, length)
  }
}
