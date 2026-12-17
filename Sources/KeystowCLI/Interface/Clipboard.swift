/// Where a copied value goes (decision 0008: "Copying a value"), and where it is taken away from again. Both calls are
/// serialized by the implementation, since the write runs on the thread that copies and the clear on the loop.
protocol Clipboard: Sendable {
  /// Puts `value` on the clipboard as text, marked so that a clipboard history leaves it out, and for this Mac only, in
  /// place of what was there. Returns the change count right after the write, which `clear(ifChangeCount:)` is given
  /// later. Throws `KeystowError.clipboardUnavailable` when it cannot.
  func write(_ value: SecretBytes) throws -> Int

  /// Clears the clipboard when its change count is still `count`, and leaves it as it is when anything was written to
  /// it since. Returns whether it cleared. It never reads what the clipboard holds.
  func clear(ifChangeCount count: Int) -> Bool
}
