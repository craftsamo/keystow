import Testing

@testable import KeystowCore

@Suite struct ItemDocumentTests {
  private func sample() throws -> ItemDocument {
    ItemDocument(
      exposure: .inject,
      fields: [
        FieldKey(.type): .text("token"),
        FieldKey(.expires): .text("2027-03-31"),
        FieldKey(.account): .reference(try ItemName("me/work-email")),
        try FieldKey("region"): .text("eu"),
      ])
  }

  @Test func writesSortedJSONThatIsAlwaysTheSameBytes() throws {
    let json = String(decoding: try sample().encoded(), as: UTF8.self)
    #expect(
      json
        == #"{"exposure":"inject","fields":{"account":{"ref":"me/work-email"},"expires":"2027-03-31","region":"eu","type":"token"},"v":1}"#
    )
    #expect(try sample().encoded() == sample().encoded())
  }

  @Test func readsBackWhatItWrote() throws {
    let document = try sample()
    #expect(ItemDocument(decoding: document.encoded()) == document)
    #expect(document.type == .token)
  }

  @Test func listsItsReferencesByField() throws {
    let document = ItemDocument(
      exposure: .inject,
      fields: [
        try FieldKey("passphrase"): .reference(try ItemName("keys/pass")),
        FieldKey(.account): .reference(try ItemName("me/work-email")),
        try FieldKey("region"): .text("eu"),
      ])
    #expect(document.references.map(\.field.rawValue) == ["account", "passphrase"])
    #expect(document.references.map(\.target.rawValue) == ["me/work-email", "keys/pass"])
  }

  @Test func renamesTheReferencesItIsToldAbout() throws {
    let old = try ItemName("me/work-email")
    let new = try ItemName("people/me/email")
    let document = try sample()
    let renamed = try #require(document.renamingReferences { $0 == old ? new : nil })
    #expect(renamed.fields[FieldKey(.account)] == .reference(new))
    #expect(renamed.fields[try FieldKey("region")] == .text("eu"))
    #expect(document.renamingReferences { _ in nil } == nil)
  }

  @Test(arguments: [
    #"{"v":2,"exposure":"inject","fields":{}}"#,
    #"{"v":"1","exposure":"inject","fields":{}}"#,
    #"{"v":true,"exposure":"inject","fields":{}}"#,
    #"{"v":1.5,"exposure":"inject","fields":{}}"#,
    #"{"v":1,"exposure":"inject","fields":{},"protection":"touch-id"}"#,
    #"{"exposure":"inject","fields":{}}"#,
    #"{"v":1,"exposure":"everyone","fields":{}}"#,
    #"{"v":1,"exposure":"inject"}"#,
    #"{"v":1,"exposure":"inject","fields":{"VALUE":"x"}}"#,
    #"{"v":1,"exposure":"inject","fields":{"type":"secret"}}"#,
    #"{"v":1,"exposure":"inject","fields":{"url":{"ref":"a/b"}}}"#,
    #"{"v":1,"exposure":"inject","fields":{"account":{"ref":"a b"}}}"#,
    #"{"v":1,"exposure":"inject","fields":{"region":["eu"]}}"#,
    "not json",
  ])
  func cannotReadALaterFormatOrABrokenDocument(_ json: String) {
    #expect(ItemDocument(decoding: Array(json.utf8)) == nil)
  }
}
