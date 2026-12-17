import KeystowCore

/// The value of the item `name`, for the clipboard (decision 0008: "Copying a value"), after one touch of Touch ID that
/// shows the reason `Protection.reasonToCopy(_:)`. It throws `KeystowError.refused` under `KEYSTOW_NO_REVEAL`, before it
/// opens the store or asks for anything, and `KeystowError.unreadable` for an item this version cannot read.
///
/// A protected item takes the one dialog that opens it, as `get` does. Any other item takes a dialog of Touch ID alone,
/// and its value is read after the answer, so that it is in memory for the copy and not while the dialog waits. A change
/// of the item's exposure between the two reads is refused, with `KeystowError.tierChanged`, so that a sealed text is
/// never taken for a value.
///
/// The value is copied into a buffer that the caller wipes. Of the value in memory this is the one copy that keystow
/// can overwrite: the `SecretValue` that the store or the tier made is immutable, so its storage is only freed when the
/// function returns, and not overwritten, and what the keychain and the decryption held on the way is the system's.
func copiedValue(of name: ItemName, in context: Context) throws -> SecretBytes {
  try context.refuseWhileNotRevealing()
  let store = try context.makeStore()
  guard let document = try store.item(name).document else { throw KeystowError.unreadable(name) }
  let protection = context.protection(of: store)
  let reason = Protection.reasonToCopy(name)
  if document.exposure == .protected {
    let (current, data) = try store.reveal(name)
    guard current.exposure == .protected else { throw KeystowError.tierChanged }
    let sealed = try Protection.sealedValue(of: name, in: data)
    return SecretBytes(copying: try protection.open([(name, sealed)], reason: reason)[0].data)
  }
  try protection.approve(reason: reason)
  let (current, value) = try store.reveal(name)
  guard current.exposure != .protected else { throw KeystowError.tierChanged }
  return SecretBytes(copying: value.data)
}
