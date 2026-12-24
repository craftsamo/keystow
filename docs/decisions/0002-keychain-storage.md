# Keychain storage and the item model

Settled on 2026-12-09 in [#10](https://github.com/craftsamo/keystow/issues/10). The default exposure of each type, and the stores keystow refuses to make, were added on 2026-12-09 in [#15](https://github.com/craftsamo/keystow/issues/15). What a `protected` item keeps in place of its value was added on 2026-12-10 in [#13](https://github.com/craftsamo/keystow/issues/13). Where the store keeps the record of its keys was added on 2026-12-11 in [#18](https://github.com/craftsamo/keystow/issues/18). What a store that has lost its password still does was added on 2026-12-24 in [#89](https://github.com/craftsamo/keystow/issues/89).

## Decision

- **Where items live.** keystow keeps its items in a keychain file of its own, outside `~/Library/Keychains`; by default `~/Library/Application Support/keystow/keystow.keychain-db`. The path can be set in keystow's configuration, which also says what `~` stands for ([decision 0004](0004-injection.md)), and keystow refuses one that contains `/Library/Keychains`, or that names the file like the login keychain, since Apple adds a new keychain of that name to the user's search list ([StorageManager.cpp](https://github.com/apple-oss-distributions/Security/blob/db15acbe6a7f257a859ad9a3bb86097bfe0679d9/OSX/libsecurity_keychain/lib/StorageManager.cpp#L119-L135)).
- **How the store unlocks.** The file's password is random. It is kept in the login keychain as a generic password with the service `keystow` and the file's path as its account, and keystow writes and reads it through Apple's `security` command. The file has no automatic lock: keystow unlocks it the first time it is needed after login, and it stays unlocked until logout. A store whose file is missing while its password is kept is not made again: the file may come back from a backup, and only the kept password unlocks it, so keystow asks for the file, or for the kept password to be forgotten first.
- **A store that has lost its password.** Only the login keychain keeps the password, and macOS puts a new login keychain in its place when the login password was reset and the old one is not known ([Keychain Access User Guide](https://support.apple.com/guide/keychain-access/if-you-need-to-update-your-keychain-password-kyca2429/mac)). A store that is open then stays open until logout, and nothing opens it afterwards. Until then everything in it can be read, `keystow check` reports the loss, and no new value is stored in it ([decision 0003](0003-commands.md)). The way back is a backup, restored into a new store with a password of its own ([decision 0005](0005-import-and-backups.md)). A login keychain that is locked, or that cannot be read, is no proof that the password is lost.
- **Who may read an item.** Every item lets any program decrypt it.
- **How an item is laid out.** One item is one generic password in keystow's file:

  | Part of the item                                | Where it is kept                          |
  | ----------------------------------------------- | ----------------------------------------- |
  | The mark that it is keystow's                   | the service, `keystow`                    |
  | Its name                                        | the account, and the label                |
  | The format version, the exposure and the fields | the generic attribute, as a JSON document |
  | Its value                                       | the item's data, as UTF-8 text            |

  The comment and kind attributes stay empty, and keystow does not read them. A JSON document looks like this:

  ```json
  {
    "v": 1,
    "exposure": "inject",
    "fields": {
      "type": "token",
      "url": "https://example.com/settings/tokens",
      "expires": "2027-03-31",
      "account": { "ref": "me/work-email" }
    }
  }
  ```

- **The record of the keys.** A store whose Touch ID tier is set up has one more generic password, which is no item: the record of its keys for the Touch ID tier ([decision 0006](0006-touch-id-tier.md)). Its service is `keystow.protection` and its account `keys`, so no listing of items asks for it, and any program may decrypt it, as an item. Its data is a JSON document that holds no secret: what restores the Mac's two keys of the Secure Enclave, in base64, and the public half of the recovery key.

  ```json
  { "v": 1, "curve": "…", "lattice": "…", "recovery": "age1pq1…" }
  ```

- **Names.** A name is a path of parts separated by `/`, such as `acme/web/DATABASE_URL`. A part holds letters, digits, `.`, `_` and `-`, and case matters.
- **Values.** A value is UTF-8 text and may span lines; a NUL character is refused. A value is never checked against its type.
- **Fields.** The well-known fields have a format keystow checks:

  | Field         | Holds                                                        |
  | ------------- | ------------------------------------------------------------ |
  | `description` | text                                                         |
  | `type`        | one of the types below, or nothing                           |
  | `url`         | the URL of the page that issues or manages the secret        |
  | `account`     | the account the secret belongs to, as text or as a reference |
  | `expires`     | a date, `YYYY-MM-DD`                                         |

  Any other field is free-form: it holds text or a reference, and may not take a well-known field's name. Fields are shown in listings, so they never hold a secret.

- **Types.**

  | Type              | Holds                                                                             |
  | ----------------- | --------------------------------------------------------------------------------- |
  | `api-key`         | a long-lived key that a service issues                                            |
  | `token`           | an access token, often with an expiry and a scope                                 |
  | `password`        | a password or a passphrase                                                        |
  | `connection`      | a connection string that carries credentials                                      |
  | `private-key`     | a private key, such as an SSH, TLS or signing key                                 |
  | `mnemonic-phrase` | a phrase of words that keys are derived from                                      |
  | `identifier`      | a value that is private but not secret, such as an email address or an account ID |

- **References.** A reference names another item and is stored as `{"ref": "<name>"}`. A listing shows the name a reference holds, never a value. keystow reports a reference to a missing item, and lists the items that refer to a given one.
- **Exposure.** `inject`: a launch may receive the item. `explicit`: only an explicit read reaches it, never a launch. `protected`: the item is behind Touch ID, and its data is not its value but its value sealed, in a file that is text too ([decision 0006](0006-touch-id-tier.md)). Which items a launch receives is decided in [decision 0004](0004-injection.md). A new item gets `explicit` when its type is `private-key` or `mnemonic-phrase`, and `inject` for any other type or none; no type defaults to `protected`.
- **`identifier` values** are shown only where a secret's value would be: an explicit read or a launch, never a listing.

## Context

Homebrew builds keystow from source, and the linker signs the result ad hoc, so every upgrade is an executable with a new code hash. Automations that run with no one present must read their secrets without a prompt ([#8](https://github.com/craftsamo/keystow/issues/8)). The data protection keychain needs a keychain access group, a restricted entitlement that such a build cannot carry ([TN3125](https://developer.apple.com/documentation/technotes/tn3125-inside-code-signing-provisioning-profiles)), so keystow uses a file-based keychain, which Apple calls "on the road to deprecation" ([TN3137](https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains)).

What a launch receives is not a property of the store: a repository or a command declares the items it receives ([#12](https://github.com/craftsamo/keystow/issues/12)). The store holds named items and what is known about them.

## Why a keychain file of its own

- securityd gives every program a partition from its signature: `apple:` for Apple's code, `apple-tool:` for `security`, `teamid:` for a Developer ID, and `cdhash:` with the code's hash for other signed code, ad-hoc signatures included ([clientid.cpp](https://github.com/apple-oss-distributions/Security/blob/db15acbe6a7f257a859ad9a3bb86097bfe0679d9/securityd/src/clientid.cpp#L187-L288)). A keychain that records partitions asks a reader outside an item's partition list to approve, and denies it when it cannot ask, even when any program may decrypt the item ([acls.cpp](https://github.com/apple-oss-distributions/Security/blob/db15acbe6a7f257a859ad9a3bb86097bfe0679d9/securityd/src/acls.cpp#L149-L203)).
- A new keychain records partitions when it is created under a user's `~/Library/Keychains`, the login keychain included, and takes the older format without them anywhere else ([ssblob.cpp](https://github.com/apple-oss-distributions/Security/blob/db15acbe6a7f257a859ad9a3bb86097bfe0679d9/OSX/libsecurityd/lib/ssblob.cpp#L34-L87)).
- In the login keychain, then, an upgraded keystow would be a new partition: its first read of each item would ask for the login password, item by item, and fail while no one is there. In a file of its own outside `~/Library/Keychains`, the probe shows a rebuilt program reading every item that any program may decrypt.
- The unlock password goes through `security`, whose partition stays `apple-tool:` whatever keystow's build. One `security` process runs once per login; later launches only check that the store is unlocked.
- A keychain created outside the login and System keychains stays out of the search list ([StorageManager.cpp](https://github.com/apple-oss-distributions/Security/blob/db15acbe6a7f257a859ad9a3bb86097bfe0679d9/OSX/libsecurity_keychain/lib/StorageManager.cpp#L119-L135)), so other programs' searches and Keychain Access do not see keystow's items.

## Why any program may decrypt

An item created without an access object trusts only the program that created it ([SecAccessCreate](<https://developer.apple.com/documentation/security/secaccesscreate(_:_:_:)>)), and the probe shows the same program, rebuilt, refused. Trusting keystow alone would add a dialog to every upgrade and protect nothing, since a process of the user can run keystow itself. The items that need more stay `explicit`, or `protected` behind Touch ID.

## Why names, fields and references

- **Names instead of layers.** A store of project, repository and stage layers decides what a launch receives from where an item is kept, and injects every item of a layer. Declarations ([#12](https://github.com/craftsamo/keystow/issues/12)) name what a repository or a command receives instead: a launch gets only what it needs, a fresh clone can list what it is missing, and one item can be passed under different variable names. The store then needs nothing but a name for each item.
- **Well-known fields are those keystow acts on.** `type` filters listings and sets a default exposure, `url` can be opened, `expires` is warned about, and `description` and `account` are shown and filtered. Everything else stays free-form.
- **Default exposures.** A private key acts as its owner, and a mnemonic phrase yields every key derived from it, so neither reaches a launch: each is read only explicitly. Any other secret is what launches are for. Nothing defaults to `protected`, which needs the Touch ID tier ([decision 0006](0006-touch-id-tier.md)).
- **Relations are references in fields.** A key and its passphrase, a key and the phrase it was derived from, a client secret and its client ID: relations differ from one kind of secret to another, so keystow fixes none of them. A reference gets the same handling in any field: its name in listings, a missing item reported, and a list of what refers to an item.
- **`identifier` for private values.** An email address or an account ID is not a secret, but it is better stored once than written into every repository that needs it, and listings do not show it.
- **Values may span lines**, so PEM keys and JSON credentials fit. A type does not check a value, since keys and connection strings come in more forms than a check would allow.

## Alternatives turned down

- **The login keychain**: every upgrade asks once per item, and automations stop until someone answers.
- **The login keychain, with every value read and written through `security`**: a second process, with a first Keychain call of its own, on every launch, and values passed as text through it.
- **The login keychain, with keystow signed with a Developer ID**: a paid Apple Developer account, and signed binaries instead of builds from source.
- **A keychain file per project**: the unlock and its password once per project, for no protection that one file lacks.
- **A password the user types to unlock the file**: automations stop until someone types it.
- **A new password for an open store that has lost its own**: macOS changes a keychain's password only for whoever gives the old one, even while the keychain is open. On macOS 27.2.1 `SecKeychainChangePassword` refused a wrong one, and none at all, with `errSecAuthFailed` (-25293).
- **An access list that trusts keystow alone**: a rebuilt keystow is refused, as above.
- **Project, repository and stage layers in the store**: what a launch receives belongs in declarations, where it can be reviewed and limited.
- **A well-known `passphrase` field**: one relation among many, and references already cover it.
- **A type for values that are not secret and may be shown**: a secret given that type by mistake would be shown. Public settings go into declarations as literal values ([#12](https://github.com/craftsamo/keystow/issues/12)), and private ones are `identifier` items.
- **Single-line values**: keys and credentials that span lines would not fit.

## Threat model

- **The store unlocked**, from keystow's first use after login until logout: any process running as the user can read every item, through keystow, through `security` or through the Keychain APIs, since every item lets any program decrypt it. What keystow adds: listings never print a value ([#11](https://github.com/craftsamo/keystow/issues/11)), a launch receives only the declared items whose exposure lets it ([#12](https://github.com/craftsamo/keystow/issues/12)), and what any process reads of a `protected` item is its value sealed, which opens only with Touch ID ([decision 0006](0006-touch-id-tier.md), which has a threat model of its own).
- **The store locked**: while the user is logged in, a locked store protects nothing from the user's own processes, which can read its password from the login keychain. It protects the file at rest, in a copy, in a backup, or on the disk while the user is logged out: the items are encrypted under the file's password, which is in the login keychain, which only the user's login password unlocks.
- **Other users of the Mac** cannot read the items without the file's password, nor the login keychain that holds it.
- **Not covered**: code that runs as the user while the store is unlocked, and an administrator, who can run code as the user.

## Consequences

- keystow relies on APIs that the SDK has marked deprecated since macOS 10.10 and that still work on macOS 27.2.1. Should keychains outside `~/Library/Keychains` record partitions, keystow moves to reading through `security` or to a Developer ID signature.
- The store lasts no longer than the login keychain that keeps its password. A login keychain that is lost while the store is locked takes every item along, a `protected` one as well, since its sealed value lies in the same file. Only a backup made before brings them back.
- Values are read one at a time: one `SecItemCopyMatching` call cannot return the values of several password items ([SecItemCopyMatching](<https://developer.apple.com/documentation/security/secitemcopymatching(_:_:)>)), while the attributes of every item come in one call. The latency budget of decision 0004 counts on it.
- Tests create throwaway keychains outside `~/Library/Keychains`, which stay out of the search list and leave the user's keychains alone.
- Listings, filters and the list of what refers to an item parse every item's JSON document.

## The probe

[`research/keychain-access`](../../research/keychain-access) holds the probe and `run.zsh`. It ran on 2026-12-09 on macOS 27.2.1, once with the keychain in the temporary directory and once in a directory of its own in `~/Library/Keychains`, with user interaction turned off so that a read needing approval failed instead of asking. A rebuilt probe stood for an upgraded keystow.

|                                                                 | Outside `~/Library/Keychains` | Inside it                                                              |
| --------------------------------------------------------------- | ----------------------------- | ---------------------------------------------------------------------- |
| Partitions the items recorded                                   | none                          | the creator's `cdhash:`, or `apple-tool:` for the item `security` made |
| Item with the default access, read by the rebuilt probe         | denied                        | denied                                                                 |
| Item any program may decrypt, read by the rebuilt probe         | read                          | denied                                                                 |
| Item `security -A` made, read by the probe that made the others | read                          | denied                                                                 |
| Item `security -A` made, read by `security`                     | read                          | read                                                                   |

A copy of the probe at another path read what the probe read. The rebuilt probe could write new values and comments and delete items in both keychains. Neither keychain joined the search list. Every item's attributes came back in one call, and the same call for values returned `errSecParam`.
