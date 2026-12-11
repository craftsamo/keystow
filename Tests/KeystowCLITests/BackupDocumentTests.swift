import Foundation
import KeystowCore
import KeystowTestSupport
import Testing

@testable import KeystowCLI

/// `BackupDocument.decode`, which reads what `encode` wrote and refuses everything else with a fixed phrase. Every
/// value is made up, and no refusal may repeat one.
@Suite struct BackupDocumentTests {
  private static let notABackup = "it is no backup of keystow's"
  private static let otherFormat = "it is a backup in a format that this version cannot read"
  private static let noName = "item 1 has no name that an item may have"
  private static let badField = "a field of a is not one that an item may have"
  private static let badSealed = "a is protected, and what it holds is not a sealed value as this version writes one"
  private static let badProtection = "its record of a store's keys is not one that this version can read"

  /// A record of keys and a value sealed to it, made for a test: the keys are keys of software, and the recovery key
  /// guards nothing.
  private func sealedValue() throws -> (record: ProtectionRecord, sealed: SealedValue) {
    let keys = SoftwareMacKeys()
    let record = ProtectionRecord(keys: try keys.make(), recovery: try RecoveryKey().recipient)
    let value = try SecretValue(Array("not a real phrase".utf8))
    let sealed = try SealedValue.seal(value, to: try keys.publicKeys(of: record.keys), recovery: record.recovery)
    return (record, sealed)
  }

  /// `text` as a JSON string, with its quotes.
  private func json(_ text: String) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: text, options: [.fragmentsAllowed]), as: UTF8.self)
  }

  /// An item that is as it should be, with `parts` in place of the JSON of the same key that it gives. A part that is
  /// empty leaves its key out.
  private func item(_ parts: [String: String] = [:]) -> String {
    var all = [
      "name": #""a""#, "value": #""not-a-real-token""#, "exposure": #""inject""#, "fields": "{}",
    ]
    for (key, part) in parts { all[key] = part }
    let members = all.sorted { $0.key < $1.key }.filter { !$0.value.isEmpty }.map { #""\#($0.key)":\#($0.value)"# }
    return "{" + members.joined(separator: ",") + "}"
  }

  /// A document of format 1 that holds `items`, each one written out.
  private func document(_ items: String...) -> String {
    #"{"format":1,"items":[\#(items.joined(separator: ","))]}"#
  }

  private func decode(_ text: String) throws -> [BackupDocument.Item] {
    try BackupDocument.decode(Array(text.utf8)).items
  }

  private func expectRefused(_ text: String, _ reason: String) {
    #expect(throws: BackupDocument.Refusal(reason: reason)) { try BackupDocument.decode(Array(text.utf8)) }
  }

  private func stored(_ name: String, _ document: ItemDocument) throws -> StoredItem {
    StoredItem(name: try ItemName(name), document: document, created: Date(), modified: Date())
  }

  @Test func givesBackWhatEncodeWrote() throws {
    let documents: [(name: String, value: String, document: ItemDocument)] = try [
      ("acme/web", "line one\nline two\n", ItemDocument(exposure: .inject, fields: [FieldKey("region"): .text("eu")])),
      ("acme/web/TOKEN", "pässword-日本語-not-a-real-token", ItemDocument(exposure: .explicit)),
      (
        "acme/key", "not-a-real-token",
        ItemDocument(
          exposure: .explicit,
          fields: [
            FieldKey(.type): .text("token"), FieldKey(.url): .text("https://example.com/a"),
            FieldKey("account"): .reference(ItemName("acme/web")),
          ])
      ),
    ]
    let entries = try documents.map {
      (item: try stored($0.name, $0.document), value: try SecretValue(Array($0.value.utf8)))
    }
    let expected = try documents.map {
      BackupDocument.Item(
        name: try ItemName($0.name), value: try SecretValue(Array($0.value.utf8)), document: $0.document)
    }
    #expect(try BackupDocument.decode(BackupDocument.encode(entries)) == .init(items: expected, protection: nil))
  }

  @Test func givesBackAProtectedItemSealedAndTheRecordOfTheKeys() throws {
    let (record, sealed) = try sealedValue()
    let entries = [
      (item: try stored("keys/PHRASE", ItemDocument(exposure: .protected)), value: sealed.itemData),
      (item: try stored("acme/TOKEN", ItemDocument(exposure: .inject)), value: try SecretValue([0x78])),
    ]
    let written = BackupDocument.encode(entries, protection: record)
    // The protected item has its sealed value where the other has its value, and the document has the record.
    let document = try #require(try JSONSerialization.jsonObject(with: Data(written)) as? [String: Any])
    let items = try #require(document["items"] as? [[String: Any]])
    #expect(items[0]["sealed"] as? String == sealed.text && items[0]["value"] == nil)
    #expect(items[1]["value"] as? String == "x" && items[1]["sealed"] == nil)
    #expect((document["protection"] as? [String: Any])?["recovery"] as? String == record.recovery.text)

    let read = try BackupDocument.decode(written)
    #expect(read.protection == record)
    #expect(read.items.map(\.value) == [sealed.itemData, try SecretValue([0x78])])
    #expect(read.items.map(\.document.exposure) == [.protected, .inject])
  }

  @Test func takesTheRecordOfTheKeysBesideItemsOfWhichNoneIsProtected() throws {
    let record = try sealedValue().record
    let entries = [(item: try stored("a", ItemDocument(exposure: .inject)), value: try SecretValue([0x78]))]
    #expect(try BackupDocument.decode(BackupDocument.encode(entries, protection: record)).protection == record)
    #expect(try BackupDocument.decode(BackupDocument.encode(entries)).protection == nil)
  }

  @Test func givesNoItemForADocumentWithNone() throws {
    #expect(try decode(#"{"format":1,"items":[]}"#).isEmpty)
  }

  @Test func keepsTheOrderOfTheDocument() throws {
    let items = try decode(document(item(["name": #""b""#]), item(["name": #""a""#]), item(["name": #""c/d""#])))
    #expect(items.map(\.name.rawValue) == ["b", "a", "c/d"])
  }

  @Test func passesOverTheKeysItDoesNotKnowAndTheDates() throws {
    let text = """
      {"format":1,"generator":"not-a-real-tool","items":[{"name":"a","value":"not-a-real-token","exposure":"inject",\
      "fields":{},"created":"2026-12-09T06:38:10Z","modified":"not a date","readable":true,"other":[1,2]}]}
      """
    let items = try decode(text)
    #expect(items.map(\.name.rawValue) == ["a"] && items.first?.document == ItemDocument(exposure: .inject))
  }

  @Test func takesAnItemWithNoFieldsKeyAsOneWithNoField() throws {
    let text = #"{"format":1,"items":[{"name":"a","value":"not-a-real-token","exposure":"explicit"}]}"#
    #expect(try decode(text).first?.document == ItemDocument(exposure: .explicit))
  }

  @Test func readsTextsAndReferencesAsFields() throws {
    let fields = #"{"note":"two words","account":{"ref":"me/email"},"type":"token"}"#
    let found = try #require(try decode(document(item(["fields": fields]))).first)
    #expect(
      found.document.fields == [
        try FieldKey("note"): .text("two words"), try FieldKey("account"): .reference(try ItemName("me/email")),
        FieldKey(.type): .text("token"),
      ])
  }

  @Test(arguments: [
    "", "not json", "[]", "null", "1", #""text""#, "{}", #"{"items":[]}"#, #"{"format":1}"#,
    #"{"format":1,"items":{}}"#,
    #"{"format":1,"items":null}"#, #"{"format":1,"items":[1]}"#, #"{"format":1,"items":[[]]}"#,
    #"{"format":1,"items":["a"]}"#, #"{"format":null,"items":[]}"#,
  ])
  func refusesWhatIsNoBackup(text: String) {
    expectRefused(text, Self.notABackup)
  }

  @Test(arguments: ["true", "false", "1.5", #""1""#, "[1]", "{}", "1.0"])
  func refusesAFormatThatIsNotAnInteger(format: String) {
    expectRefused(#"{"format":\#(format),"items":[]}"#, Self.notABackup)
  }

  @Test(arguments: ["2", "0", "-1", "100"])
  func refusesAnotherFormat(format: String) {
    expectRefused(#"{"format":\#(format),"items":[]}"#, Self.otherFormat)
    expectRefused(#"{"format":\#(format)}"#, Self.otherFormat)
  }

  @Test(arguments: [
    #"{"value":"not-a-real-token","exposure":"inject"}"#, #"{"name":3,"value":"x","exposure":"inject"}"#,
    #"{"name":null,"value":"x","exposure":"inject"}"#, #"{"name":"","value":"x","exposure":"inject"}"#,
    #"{"name":"a b","value":"x","exposure":"inject"}"#, #"{"name":"a//b","value":"x","exposure":"inject"}"#,
    #"{"name":"/a","value":"x","exposure":"inject"}"#, #"{"name":"a/","value":"x","exposure":"inject"}"#,
    #"{"name":["a"],"value":"x","exposure":"inject"}"#,
  ])
  func refusesAnItemWithNoNameThatAnItemMayHave(entry: String) {
    expectRefused(document(entry), Self.noName)
  }

  @Test func countsTheItemsFromOne() {
    expectRefused(
      document(item(), item(["name": #""b""#]), item(["name": #""b c""#])), "item 3 has no name that an item may have")
  }

  @Test func refusesANameGivenTwice() {
    expectRefused(document(item(), item(["name": #""b""#]), item()), "a is in it twice")
    expectRefused(document(item(["name": #""x/y""#]), item(["name": #""x/y""#])), "x/y is in it twice")
  }

  @Test func takesNamesThatDifferInCaseOrInTheFolderAsDifferent() throws {
    let items = try decode(document(item(["name": #""a""#]), item(["name": #""A""#]), item(["name": #""a/b""#])))
    #expect(items.count == 3)
  }

  @Test(arguments: [
    "", "3", "null", "true", #""""#, #"["not-a-real-token"]"#, #"{"a":1}"#, #""not-a-real\u0000token""#, #""\u0000""#,
  ])
  func refusesAValueThatAnItemMayNotHold(value: String) {
    expectRefused(document(item(["value": value])), "the value of a is not one that an item may hold")
  }

  @Test func refusesANameWithNoValueAtAll() {
    expectRefused(
      #"{"format":1,"items":[{"name":"a/b","exposure":"inject"}]}"#, "the value of a/b is not one that an item may hold"
    )
  }

  /// A document with the one protected item `a`, whose `sealed` is `sealed` written out, and with `protection`.
  private func protectedDocument(sealed: String, protection: String) -> String {
    let entry = item(["value": "", "exposure": #""protected""#, "sealed": sealed])
    return #"{"format":1,"items":[\#(entry)],"protection":\#(protection)}"#
  }

  @Test(arguments: ["", "3", "null", #""""#, #""not a sealed value""#, #"["x"]"#])
  func refusesAProtectedItemThatHoldsNoSealedValueAsThisVersionWritesOne(sealed: String) throws {
    let record = String(decoding: try sealedValue().record.encoded(), as: UTF8.self)
    expectRefused(protectedDocument(sealed: sealed, protection: record), Self.badSealed)
  }

  @Test func refusesASealedValueThatWasCutShort() throws {
    let (record, sealed) = try sealedValue()
    let cut = try json(String(sealed.text.prefix(sealed.text.count / 2)))
    expectRefused(
      protectedDocument(sealed: cut, protection: String(decoding: record.encoded(), as: UTF8.self)), Self.badSealed)
  }

  @Test func refusesAProtectedItemWithAValueAndAnItemWithASealedValueThatIsNotProtected() throws {
    let (record, sealed) = try sealedValue()
    let protection = String(decoding: record.encoded(), as: UTF8.self)
    let both = item(["exposure": #""protected""#, "sealed": try json(sealed.text)])
    expectRefused(
      #"{"format":1,"items":[\#(both)],"protection":\#(protection)}"#,
      "a is protected, and has a value that is not sealed")
    expectRefused(document(item(["exposure": #""protected""#])), "a is protected, and has a value that is not sealed")
    expectRefused(
      document(item(["sealed": try json(sealed.text)])), "a has a sealed value, and is not protected")
  }

  @Test func refusesProtectedItemsWithoutTheRecordOfTheKeysThatTheyAreSealedTo() throws {
    let sealed = try json(try sealedValue().sealed.text)
    expectRefused(
      document(item(["value": "", "exposure": #""protected""#, "sealed": sealed])),
      "it holds protected items, and no record of the keys that they are sealed to")
  }

  @Test(arguments: [
    "null", "3", #""text""#, "[]", "{}", #"{"v":2}"#, #"{"v":1,"curve":"","lattice":"","recovery":""}"#,
  ])
  func refusesARecordOfTheKeysThatThisVersionCannotRead(protection: String) {
    expectRefused(#"{"format":1,"items":[\#(item())],"protection":\#(protection)}"#, Self.badProtection)
  }

  @Test(arguments: ["", "3", "null", "true", #""""#, #""reveal""#, #""Inject""#, #""inject ""#, #"["inject"]"#])
  func refusesAnExposureThatThisVersionDoesNotKnow(exposure: String) {
    expectRefused(document(item(["exposure": exposure])), "the exposure of a is not one that this version knows")
  }

  @Test(arguments: [
    #""text""#, "[]", "null", "3", "true", #"{"1a":"x"}"#, #"{"":"x"}"#, #"{"a b":"x"}"#, #"{"value":"x"}"#,
    #"{"Exposure":"x"}"#, #"{"Type":"token"}"#, #"{"a":3}"#, #"{"a":null}"#, #"{"a":true}"#, #"{"a":[]}"#,
    #"{"a":""}"#, #"{"a":"two\nlines"}"#, #"{"a":{}}"#, #"{"a":{"other":"b"}}"#, #"{"a":{"ref":"b","x":"c"}}"#,
    #"{"a":{"ref":3}}"#, #"{"a":{"ref":"b c"}}"#, #"{"a":{"ref":""}}"#, #"{"type":"not-a-type"}"#,
    #"{"type":{"ref":"b"}}"#, #"{"url":"ftp://example.com"}"#, #"{"url":{"ref":"b"}}"#, #"{"expires":"2026-02-30"}"#,
    #"{"description":{"ref":"b"}}"#,
  ])
  func refusesAFieldThatAnItemMayNotHave(fields: String) {
    expectRefused(document(item(["fields": fields])), Self.badField)
  }

  @Test func namesTheItemThatTheFieldBelongsTo() {
    expectRefused(
      document(item(), item(["name": #""b/c""#, "fields": #"{"a":3}"#])),
      "a field of b/c is not one that an item may have")
  }

  @Test func neverRepeatsAValueOrAFieldInARefusal() {
    let secret = "not-a-real-token-for-the-refusals"
    let cases = [
      document(item(["value": #""\#(secret)""#, "exposure": #""protected""#])),
      document(item(["value": #""\#(secret)""#, "fields": #"{"a":3}"#, "exposure": #""other""#])),
      document(item(["name": #""\#(secret) twice""#, "value": #""\#(secret)""#])),
      document(item(["name": #""b""#, "value": #""\#(secret)""#]), item(["name": #""b""#])),
      document(item(["fields": #"{"\#(secret)":3}"#])),
    ]
    for text in cases {
      do {
        _ = try decode(text)
        Issue.record("a document that breaks the rules was taken")
      } catch let refusal as BackupDocument.Refusal {
        #expect(!refusal.reason.contains(secret))
      } catch {
        Issue.record("the refusal is not a Refusal")
      }
    }
  }
}
