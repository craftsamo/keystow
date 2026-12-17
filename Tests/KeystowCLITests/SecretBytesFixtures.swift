import KeystowCore

@testable import KeystowCLI

/// What the tests of the interface use to give and compare the bytes of a value, so that a failed comparison says only
/// that they differ and never prints them.

/// Whether `bytes` are exactly `expected`.
func sameBytes(_ bytes: [UInt8], _ expected: [UInt8]) -> Bool { bytes == expected }

/// Whether `bytes` are the UTF-8 of `expected`.
func sameBytes(_ bytes: [UInt8], _ expected: String) -> Bool { bytes == Array(expected.utf8) }

/// Whether `buffer` holds exactly `expected`.
func sameBytes(_ buffer: SecretBytes, _ expected: String) -> Bool {
  buffer.withBytes { $0.elementsEqual(expected.utf8) }
}

/// Whether the value of `input` is the UTF-8 of `expected`: false when it has none.
func sameBytes(_ input: HiddenInput, _ expected: String) -> Bool {
  (try? input.value().data).map { sameBytes($0, expected) } ?? false
}

/// Whether `value` is the UTF-8 of `expected`.
func sameBytes(_ value: SecretValue, _ expected: String) -> Bool { sameBytes(value.data, expected) }
