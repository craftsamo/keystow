import KeystowCore
import Testing

@testable import KeystowCLI

@Suite struct ItemFormChangesTests {
  private func key(_ text: String) throws -> FieldKey { try FieldKey(text) }

  @Test func aTypicalNewItemSetsEachFieldThatHoldsSomething() throws {
    var form = ItemForm(.newItem(folder: "acme"))
    form.typeText("TOKEN")
    form.moveFocus(to: .type)
    _ = form.handle(.right)
    _ = form.handle(.right)
    form.fill(.field(.description), with: "CI token")
    form.fill(.field(.account), with: "me/work-email")
    _ = form.handle(.control("r"))
    form.moveFocus(to: .addField)
    _ = form.handle(.enter)
    form.typeText("region")
    _ = form.handle(.enter)
    form.typeText("eu")
    let changes = try form.fieldChanges()
    #expect(
      changes.fields == [
        FieldKey(.type): .set(.text("token")), FieldKey(.description): .set(.text("CI token")),
        FieldKey(.account): .set(.reference(try ItemName("me/work-email"))),
        try key("region"): .set(.text("eu")),
      ])
    #expect(changes.exposure == nil)
    #expect(form.itemName == (try ItemName("acme/TOKEN")))
  }

  @Test func aNewItemGivesItsExposureOnlyOnceChosen() throws {
    var form = ItemForm(.newItem(folder: ""))
    form.moveFocus(to: .type)
    for _ in 0..<5 { _ = form.handle(.right) }
    #expect(form.exposure == .explicit)
    #expect(try form.fieldChanges().exposure == nil)
    form.moveFocus(to: .exposure)
    _ = form.handle(.left)
    #expect(try form.fieldChanges().exposure == .inject)
  }

  @Test func aFormThatHoldsNothingAsksForNoChange() throws {
    #expect(try ItemForm(.newItem(folder: "")).fieldChanges().isEmpty)
    #expect(try ItemForm(.newValue(try ItemName("acme/TOKEN"))).fieldChanges().isEmpty)
  }

  @Test func aFreeFieldWithAnEmptyTextIsLeftOut() throws {
    var form = ItemForm(.newItem(folder: ""))
    form.moveFocus(to: .addField)
    _ = form.handle(.enter)
    form.typeText("region")
    #expect(try form.fieldChanges().isEmpty)
  }

  @Test func changesThatTheCommandsWouldRefuseAreThrown() throws {
    var form = ItemForm(.newItem(folder: ""))
    form.fill(.field(.url), with: "not a url")
    #expect(throws: KeystowError.self) { try form.fieldChanges() }
    var named = ItemForm(.newItem(folder: ""))
    named.fill(.field(.account), with: "not a name")
    _ = named.handle(.control("r"))
    #expect(throws: KeystowError.invalidName) { try named.fieldChanges() }
  }

  private func edited() throws -> (ItemName, ItemDocument) {
    let document = ItemDocument(
      exposure: .inject,
      fields: [
        FieldKey(.type): .text("token"), FieldKey(.url): .text("https://example.com"),
        FieldKey(.account): .reference(try ItemName("me/email")), try key("region"): .text("eu"),
      ])
    return (try ItemName("acme/TOKEN"), document)
  }

  @Test func anEditThatChangesNothingAsksForNoChange() throws {
    let (name, document) = try edited()
    #expect(try ItemForm(.edit(name, current: document)).fieldChanges().isEmpty)
  }

  @Test func anEditSetsWhatChangedAndRemovesWhatWasEmptied() throws {
    let (name, document) = try edited()
    var form = ItemForm(.edit(name, current: document))
    form.fill(.field(.description), with: "new")
    form.moveFocus(to: .field(.url))
    _ = form.handle(.control("u"))
    form.moveFocus(to: .freeText(0))
    form.typeText("2")
    form.moveFocus(to: .type)
    _ = form.handle(.right)
    form.moveFocus(to: .exposure)
    _ = form.handle(.right)
    let changes = try form.fieldChanges()
    #expect(
      changes.fields == [
        FieldKey(.description): .set(.text("new")), FieldKey(.url): .remove, try key("region"): .set(.text("eu2")),
        FieldKey(.type): .set(.text("password")),
      ])
    #expect(changes.exposure == .explicit)
    let applied = changes.applied(to: document)
    #expect(applied.fields[FieldKey(.url)] == nil)
    #expect(applied.fields[FieldKey(.account)] == document.fields[FieldKey(.account)])
  }

  @Test func anEditRemovesTheTypeWhenItIsChosenAway() throws {
    let (name, document) = try edited()
    var form = ItemForm(.edit(name, current: document))
    _ = form.handle(.left)
    _ = form.handle(.left)
    #expect(form.type == nil)
    #expect(try form.fieldChanges().fields == [FieldKey(.type): .remove])
  }
}
