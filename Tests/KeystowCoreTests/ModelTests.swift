import Testing

@testable import KeystowCore

@Suite struct ItemNameTests {
  @Test(arguments: ["a", "acme/web/DATABASE_URL", "a.b_c-d/E9", "-", "x/y/z"])
  func acceptsValidNames(_ string: String) throws {
    #expect(try ItemName(string).rawValue == string)
  }

  @Test(arguments: ["", "/a", "a/", "a//b", "a b", "a/é", "a\u{0}b", "a=b", "a\nb"])
  func refusesInvalidNames(_ string: String) {
    #expect(throws: KeystowError.invalidName) { try ItemName(string) }
  }

  @Test func sortsByBytes() throws {
    let names = try ["b", "B", "a/b", "a", "a-b"].map(ItemName.init)
    #expect(names.sorted().map(\.rawValue) == ["B", "a", "a-b", "a/b", "b"])
  }

  @Test func neverRepeatsAnInvalidNameInItsMessage() {
    #expect(!KeystowError.invalidName.message.contains("a b"))
  }
}

@Suite struct FolderTests {
  @Test func needsItsFinalSlashUnlessToldOtherwise() throws {
    #expect(try Folder("acme/web/").path == "acme/web")
    #expect(throws: KeystowError.invalidFolder) { try Folder("acme/web") }
    #expect(try Folder("acme/web", requiresFinalSlash: false).path == "acme/web")
    #expect(throws: KeystowError.invalidFolder) { try Folder("/") }
  }

  @Test func holdsTheItemsUnderItAtAnyDepth() throws {
    let folder = try Folder("acme/")
    #expect(folder.contains(try ItemName("acme/web")))
    #expect(folder.contains(try ItemName("acme/web/TOKEN")))
    #expect(!folder.contains(try ItemName("acme")))
    #expect(!folder.contains(try ItemName("acmex/web")))
    #expect(Folder.all.contains(try ItemName("anything")))
  }

  @Test func holdsItselfAndTheFoldersInsideIt() throws {
    let folder = try Folder("acme/")
    #expect(folder.contains(try Folder("acme/")))
    #expect(folder.contains(try Folder("acme/web/")))
    #expect(!folder.contains(try Folder("acmex/")))
  }

  @Test func renamesTheItemsInside() throws {
    let renamed = try Folder("acme/").rename(try ItemName("acme/web/TOKEN"), to: try Folder("corp/apps/"))
    #expect(renamed.rawValue == "corp/apps/web/TOKEN")
  }
}

@Suite struct FieldKeyTests {
  @Test(arguments: ["description", "type", "url", "account", "expires", "region", "client-id", "A1_b"])
  func acceptsWellKnownAndFreeFormNames(_ string: String) throws {
    #expect(try FieldKey(string).rawValue == string)
  }

  @Test(arguments: ["value", "VALUE", "Exposure", "Type", "URL", "1abc", "a b", "", "a.b", "-a"])
  func refusesReservedAndMalformedNames(_ string: String) {
    #expect(throws: KeystowError.self) { try FieldKey(string) }
  }

  @Test func neverRepeatsAMalformedFieldNameInItsMessage() {
    // A value written where an assignment belongs is split at its first '=' and read as a field name.
    do {
      _ = try FieldKey("postgres://user:not-a-real-password@host/db?sslmode")
      Issue.record("a malformed field name was accepted")
    } catch let error as KeystowError {
      #expect(!error.message.contains("not-a-real-password"))
      #expect(error.exitCode == 2)
    } catch {
      Issue.record("unexpected error \(error)")
    }
  }

  @Test func knowsTheWellKnownFields() throws {
    #expect(try FieldKey("expires").wellKnown == .expires)
    #expect(try FieldKey("region").wellKnown == nil)
  }
}

@Suite struct FieldValidationTests {
  @Test(arguments: [
    ("type", "token"), ("url", "https://example.com/tokens"), ("url", "http://localhost:8080/x"),
    ("expires", "2027-03-31"), ("expires", "2028-02-29"), ("description", "a token for CI"), ("region", "eu"),
  ])
  func acceptsWellFormedText(_ key: String, _ text: String) throws {
    try validateField(try FieldKey(key), .text(text))
  }

  @Test(arguments: [
    ("type", "secret"), ("url", "ftp://example.com"), ("url", "example.com/tokens"), ("expires", "2027-02-30"),
    ("expires", "2027-3-31"), ("description", "two\nlines"), ("region", ""), ("region", "tab\there"),
    ("region", "line\u{2028}separator"), ("description", "right\u{202E}to-left"), ("region", "isolate\u{2066}d"),
  ])
  func refusesMalformedText(_ key: String, _ text: String) throws {
    let fieldKey = try FieldKey(key)
    #expect(throws: KeystowError.self) { try validateField(fieldKey, .text(text)) }
  }

  @Test func letsOnlyAccountAndFreeFormFieldsHoldAReference() throws {
    let reference = FieldValue.reference(try ItemName("me/work-email"))
    try validateField(try FieldKey("account"), reference)
    try validateField(try FieldKey("passphrase"), reference)
    for key in ["type", "url", "expires", "description"] {
      let fieldKey = try FieldKey(key)
      #expect(throws: KeystowError.self) { try validateField(fieldKey, reference) }
    }
  }
}

@Suite struct ExposureTests {
  @Test func defaultsToExplicitForKeysAndPhrasesOnly() {
    #expect(Exposure.default(for: .privateKey) == .explicit)
    #expect(Exposure.default(for: .mnemonicPhrase) == .explicit)
    for type in ItemType.allCases where type != .privateKey && type != .mnemonicPhrase {
      #expect(Exposure.default(for: type) == .inject)
    }
    #expect(Exposure.default(for: nil) == .inject)
  }
}

@Suite struct SecretValueTests {
  @Test(arguments: [[], [0x61, 0x00, 0x62], [0xFF, 0xFE]] as [[UInt8]])
  func refusesEmptyNulAndNonUTF8Values(_ bytes: [UInt8]) {
    #expect(throws: KeystowError.self) { try SecretValue(bytes) }
  }

  @Test(
    arguments: [
      [0x61, 0xC3],  // a sequence that ends too soon
      [0xC0, 0xAF],  // an overlong "/"
      [0xE0, 0x80, 0xAF],  // an overlong "/" in three bytes
      [0xF0, 0x80, 0x80, 0xAF],  // an overlong "/" in four bytes
      [0xED, 0xA0, 0x80],  // a surrogate
      [0xF4, 0x90, 0x80, 0x80],  // over U+10FFFF
      [0x80],  // a continuation byte alone
    ] as [[UInt8]])
  func refusesAMalformedOrOverlongSequenceAsNotUTF8(_ bytes: [UInt8]) {
    #expect(throws: KeystowError.valueRefused(reason: "is not UTF-8")) { try SecretValue(bytes) }
    #expect(!SecretValue.isValidUTF8(bytes))
  }

  @Test func refusesInTheOrderOfEmptyNulAndEncoding() {
    #expect(throws: KeystowError.valueRefused(reason: "is empty")) { try SecretValue([]) }
    #expect(throws: KeystowError.valueRefused(reason: "holds a NUL character")) { try SecretValue([0xFF, 0x00]) }
    #expect(SecretValue.isValidUTF8(Array("é日🔑".utf8)) && SecretValue.isValidUTF8([UInt8]()))
  }

  @Test func acceptsValuesOverSeveralLines() throws {
    let pem = Array("-----BEGIN KEY-----\nAAAA\n-----END KEY-----\n".utf8)
    #expect(try SecretValue(pem).data == pem)
  }

  @Test func neverShowsItselfWhenPrintedDumpedOrReflected() throws {
    let value = try SecretValue(Array("not-a-real-secret".utf8))
    #expect("\(value)" == "<value>")
    #expect(String(reflecting: value) == "<value>")
    #expect(Mirror(reflecting: value).children.isEmpty)
    var dumped = ""
    dump(value, to: &dumped)
    #expect(!dumped.contains("not-a-real-secret"))
  }
}
