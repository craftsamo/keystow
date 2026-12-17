import KeystowCore
import Testing

@testable import KeystowCLI

@Suite struct ItemFormEditTests {
  private func document() throws -> ItemDocument {
    ItemDocument(
      exposure: .explicit,
      fields: [
        FieldKey(.type): .text("private-key"), FieldKey(.url): .text("https://example.com"),
        FieldKey(.account): .reference(try ItemName("me/email")), try FieldKey("region"): .text("eu"),
      ])
  }

  private func form() throws -> ItemForm {
    ItemForm(.edit(try ItemName("acme/KEY"), current: try document()))
  }

  @Test func anEditHasNeitherTheNameNorTheValueAndIsPrefilled() throws {
    let form = try form()
    #expect(!form.rows.contains(.name) && !form.rows.contains(.value))
    #expect(form.focus == .type)
    #expect(form.type == .privateKey)
    #expect(form.exposure == .explicit)
    #expect(form.input(of: .field(.url))?.text == "https://example.com")
    #expect(form.input(of: .field(.account))?.text == "me/email")
    #expect(form.fieldKind(of: .field(.account)) == .reference)
    #expect(form.input(of: .field(.description))?.isEmpty == true)
    #expect(form.freeFields.map(\.key.text) == ["region"])
    #expect(form.freeFields.map(\.field.input.text) == ["eu"])
  }

  @Test func anEditsExposureDoesNotFollowItsType() throws {
    var form = try form()
    _ = form.handle(.left)
    #expect(form.type == .connection)
    #expect(form.exposure == .explicit)
    #expect(!form.exposureIsDefault)
  }

  @Test func enterOnAddFieldAddsAFieldAndControlSSaves() throws {
    var form = try form()
    form.moveFocus(to: .addField)
    #expect(form.handle(.enter) == nil)
    #expect(form.focus == .freeKey(1))
    #expect(form.handle(.control("s")) == .save)
  }

  @Test func theNameOfAFieldThatTheItemHasStaysAsItIs() throws {
    var form = try form()
    form.moveFocus(to: .freeKey(0))
    #expect(form.isLocked(.freeKey(0)))
    form.typeText("x")
    #expect(form.freeFields[0].key.text == "region")
    _ = form.handle(.enter)
    form.typeText("s")
    #expect(form.freeFields[0].field.input.text == "eus")
  }
}
