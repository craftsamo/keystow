import KeystowCore

/// The value of the item `name`, for the clipboard (decision 0008: "Copying a value"), after one touch of Touch ID that
/// shows the reason `Protection.reasonToCopy(_:)`. It throws `KeystowError.refused` under `KEYSTOW_NO_REVEAL`, before it
/// opens the store or asks for anything, and `KeystowError.unreadable` for an item this version cannot read.
///
/// A protected item takes the one dialog that opens it, as `get` does. Any other item takes a dialog of Touch ID alone,
/// and its value is read after the answer, so that it is in memory for the copy and not while the dialog waits. A change
/// of the item's exposure between the two reads is refused, with `KeystowError.tierChanged`, so that a sealed text is
/// never taken for a value, and a value that was read without a touch is never copied.
///
/// `beforeAsking` is called right before a dialog would be raised, and may throw to stop it: the interface revokes a
/// copy that it no longer wants, and its worker must not then ask.
///
/// The value is copied into a buffer that the caller wipes. Of the value in memory this is the one copy that keystow
/// can overwrite: the `SecretValue` that the store or the tier made is immutable, so its storage is only freed when the
/// function returns, and not overwritten, and what the keychain and the decryption held on the way is the system's.
func copiedValue(
  of name: ItemName, in context: Context, beforeAsking: () throws -> Void = {}
) throws -> SecretBytes {
  try context.refuseWhileNotRevealing()
  let store = try context.makeStore()
  guard let document = try store.item(name).document else { throw KeystowError.unreadable(name) }
  let protection = context.protection(of: store)
  let reason = Protection.reasonToCopy(name)
  if document.exposure == .protected {
    let sealed = try sealedValueOfProtectedItem(name, in: store)
    try beforeAsking()
    return SecretBytes(copying: try protection.open([(name, sealed)], reason: reason)[0].data)
  }
  try beforeAsking()
  try protection.approve(reason: reason)
  let (current, value) = try store.reveal(name)
  guard current.exposure != .protected else { throw KeystowError.tierChanged }
  return SecretBytes(copying: value.data)
}

/// The sealed value that the protected item `name` holds, read with its document in one read, so that what the document
/// says is about that very data. Throws `KeystowError.tierChanged` when the item is no longer protected.
///
/// Then the data that the read returned is the item's plaintext, which this process read before anyone was asked. It
/// goes no further: it is not copied, not drawn and not written to the clipboard, and it is only held by `data`, which
/// ends with this function. A `SecretValue` holds its bytes in a constant array, so they cannot be overwritten, and are
/// only freed, and the keychain's own copies are the system's. The window is accepted because taking an item out of
/// protection takes a touch itself (decision 0006): whoever changed the item meanwhile had passed one, and the value
/// that was read is the one that they chose to store unsealed.
private func sealedValueOfProtectedItem(_ name: ItemName, in store: Store) throws -> SealedValue {
  let (current, data) = try store.reveal(name)
  guard current.exposure == .protected else { throw KeystowError.tierChanged }
  return try Protection.sealedValue(of: name, in: data)
}
