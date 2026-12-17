import KeystowCore

/// The page that `open` opens for `name`: the text of its `url` field. It throws `KeystowError.unreadable` for an
/// item this version cannot read, and `KeystowError.noURL` for one without a `url` text (decision 0003).
func urlToOpen(_ name: ItemName, in store: Store) throws -> String {
  guard let document = try store.item(name).document else { throw KeystowError.unreadable(name) }
  // The url field holds only an https: or http: URL, so only the browser starts.
  guard case .text(let url)? = document.fields[FieldKey(.url)] else { throw KeystowError.noURL(name) }
  return url
}
