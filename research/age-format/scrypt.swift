// A probe for decision 0005, not part of keystow: scrypt (RFC 7914) on CryptoKit's HMAC, which no framework of
// Apple's computes. time.swift checks and times it, and agefile.swift wraps an age file's key with it.
import CryptoKit
import Foundation

@inline(__always) func rotl(_ x: UInt32, _ n: UInt32) -> UInt32 { (x << n) | (x >> (32 &- n)) }

/// The Salsa20/8 core, in place on 16 words.
@inline(__always) func salsa8(_ b: UnsafeMutablePointer<UInt32>) {
  var x0 = b[0], x1 = b[1], x2 = b[2], x3 = b[3], x4 = b[4], x5 = b[5], x6 = b[6], x7 = b[7]
  var x8 = b[8], x9 = b[9], x10 = b[10], x11 = b[11], x12 = b[12], x13 = b[13], x14 = b[14], x15 = b[15]
  for _ in 0..<4 {
    x4 ^= rotl(x0 &+ x12, 7); x8 ^= rotl(x4 &+ x0, 9); x12 ^= rotl(x8 &+ x4, 13); x0 ^= rotl(x12 &+ x8, 18)
    x9 ^= rotl(x5 &+ x1, 7); x13 ^= rotl(x9 &+ x5, 9); x1 ^= rotl(x13 &+ x9, 13); x5 ^= rotl(x1 &+ x13, 18)
    x14 ^= rotl(x10 &+ x6, 7); x2 ^= rotl(x14 &+ x10, 9); x6 ^= rotl(x2 &+ x14, 13); x10 ^= rotl(x6 &+ x2, 18)
    x3 ^= rotl(x15 &+ x11, 7); x7 ^= rotl(x3 &+ x15, 9); x11 ^= rotl(x7 &+ x3, 13); x15 ^= rotl(x11 &+ x7, 18)
    x1 ^= rotl(x0 &+ x3, 7); x2 ^= rotl(x1 &+ x0, 9); x3 ^= rotl(x2 &+ x1, 13); x0 ^= rotl(x3 &+ x2, 18)
    x6 ^= rotl(x5 &+ x4, 7); x7 ^= rotl(x6 &+ x5, 9); x4 ^= rotl(x7 &+ x6, 13); x5 ^= rotl(x4 &+ x7, 18)
    x11 ^= rotl(x10 &+ x9, 7); x8 ^= rotl(x11 &+ x10, 9); x9 ^= rotl(x8 &+ x11, 13); x10 ^= rotl(x9 &+ x8, 18)
    x12 ^= rotl(x15 &+ x14, 7); x13 ^= rotl(x12 &+ x15, 9); x14 ^= rotl(x13 &+ x12, 13); x15 ^= rotl(x14 &+ x13, 18)
  }
  b[0] &+= x0; b[1] &+= x1; b[2] &+= x2; b[3] &+= x3; b[4] &+= x4; b[5] &+= x5; b[6] &+= x6; b[7] &+= x7
  b[8] &+= x8; b[9] &+= x9; b[10] &+= x10; b[11] &+= x11; b[12] &+= x12; b[13] &+= x13; b[14] &+= x14; b[15] &+= x15
}

/// scryptBlockMix on 2r blocks of 16 words: `b` is replaced, `y` is scratch of the same size.
@inline(__always) func blockMix(_ b: UnsafeMutablePointer<UInt32>, _ y: UnsafeMutablePointer<UInt32>, _ r: Int) {
  var x = (b + (2 * r - 1) * 16).withMemoryRebound(to: (UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32,
    UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32).self, capacity: 1) { $0.pointee }
  withUnsafeMutablePointer(to: &x) { tuple in
    tuple.withMemoryRebound(to: UInt32.self, capacity: 16) { x in
      for i in 0..<(2 * r) {
        let block = b + i * 16
        for k in 0..<16 { x[k] ^= block[k] }
        salsa8(x)
        let out = y + ((i / 2) + (i % 2) * r) * 16
        for k in 0..<16 { out[k] = x[k] }
      }
    }
  }
  b.update(from: y, count: 32 * r)
}

/// scryptROMix on one block of 128r bytes, held as 32r little-endian words.
func roMix(_ b: UnsafeMutablePointer<UInt32>, n: Int, r: Int) {
  let words = 32 * r
  let v = UnsafeMutablePointer<UInt32>.allocate(capacity: n * words)
  let y = UnsafeMutablePointer<UInt32>.allocate(capacity: words)
  defer { v.deallocate(); y.deallocate() }
  for i in 0..<n {
    (v + i * words).update(from: b, count: words)
    blockMix(b, y, r)
  }
  for _ in 0..<n {
    let j = Int(b[(2 * r - 1) * 16]) & (n - 1)
    let row = v + j * words
    for k in 0..<words { b[k] ^= row[k] }
    blockMix(b, y, r)
  }
}

/// PBKDF2-HMAC-SHA256 with one iteration, the only form scrypt uses.
func pbkdf2Once(_ password: [UInt8], _ salt: [UInt8], _ length: Int) -> [UInt8] {
  let key = SymmetricKey(data: password)
  var out: [UInt8] = []
  var block: UInt32 = 1
  while out.count < length {
    var mac = HMAC<SHA256>(key: key)
    mac.update(data: salt)
    mac.update(data: withUnsafeBytes(of: block.bigEndian) { Array($0) })
    out.append(contentsOf: mac.finalize())
    block += 1
  }
  return Array(out.prefix(length))
}

func scrypt(_ password: [UInt8], _ salt: [UInt8], n: Int, r: Int, p: Int, length: Int) -> [UInt8] {
  var b = pbkdf2Once(password, salt, p * 128 * r)
  b.withUnsafeMutableBytes { raw in
    let words = raw.bindMemory(to: UInt32.self).baseAddress!
    for i in 0..<p { roMix(words + i * 32 * r, n: n, r: r) }
  }
  return pbkdf2Once(password, b, length)
}

