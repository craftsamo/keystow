import KeystowCore
import Testing

@testable import KeystowCLI

@Suite struct ItemFormTests {
  @Test func aNewItemHasEveryRowAndStartsOnItsName() {
    let form = ItemForm(.newItem(folder: ""))
    #expect(
      form.rows == [
        .name, .type, .exposure, .field(.description), .field(.url), .field(.account), .field(.expires), .addField,
        .value,
      ])
    #expect(form.focus == .name)
  }

  @Test func theNameStartsWithTheFolderAndTheCursorAtItsEnd() {
    var form = ItemForm(.newItem(folder: "acme/web"))
    #expect(form.name.text == "acme/web/")
    form.typeText("TOKEN")
    #expect(form.name.text == "acme/web/TOKEN")
    #expect(form.itemName == (try? ItemName("acme/web/TOKEN")))
    #expect(ItemForm(.newItem(folder: "")).name.text.isEmpty)
  }

  @Test func aNewValueHasTheValueRowAlone() throws {
    let form = ItemForm(.newValue(try ItemName("acme/TOKEN")))
    #expect(form.rows == [.value])
    #expect(form.focus == .value)
    #expect(form.itemName == (try ItemName("acme/TOKEN")))
  }

  @Test func upAndDownAndTabsMoveBetweenRowsAndStopAtTheEnds() {
    var form = ItemForm(.newItem(folder: ""))
    _ = form.handle(.up)
    #expect(form.focus == .name)
    _ = form.handle(.down)
    _ = form.handle(.tab)
    #expect(form.focus == .exposure)
    _ = form.handle(.backTab)
    #expect(form.focus == .type)
    for _ in 0..<20 { _ = form.handle(.down) }
    #expect(form.focus == .value)
  }

  @Test func enterMovesToTheNextRowAndAsksToSaveOnTheLast() {
    var form = ItemForm(.newItem(folder: ""))
    #expect(form.handle(.enter) == nil)
    #expect(form.focus == .type)
    for _ in 0..<20 { _ = form.handle(.down) }
    #expect(form.handle(.enter) == .save)
    #expect(form.saveAsked)
  }

  @Test func controlSAsksToSaveFromAnyRowAndEscapeToCancel() {
    var form = ItemForm(.newItem(folder: ""))
    #expect(!form.saveAsked)
    #expect(form.handle(.control("s")) == .save)
    #expect(form.saveAsked)
    #expect(form.handle(.escape) == .cancel)
  }

  @Test func theKeysOfTheInterfaceAreNotTheForms() {
    var form = ItemForm(.newItem(folder: ""))
    #expect(form.handle(.control("c")) == nil)
    #expect(form.handle(.control("z")) == nil)
    #expect(form.name.text.isEmpty)
    #expect(form.message == nil)
  }

  @Test func typedKeysGoToTheFocusedRowOnly() {
    var form = ItemForm(.newItem(folder: ""))
    form.typeText("a")
    _ = form.handle(.down)
    _ = form.handle(.down)
    _ = form.handle(.down)
    #expect(form.focus == .field(.description))
    form.typeText("note")
    #expect(form.name.text == "a")
    #expect(form.input(of: .field(.description))?.text == "note")
    #expect(form.input(of: .field(.url))?.isEmpty == true)
  }

  @Test func theTypeIsChosenWithLeftAndRightAndGoesRound() {
    var form = ItemForm(.newItem(folder: ""))
    _ = form.handle(.down)
    #expect(form.type == nil)
    _ = form.handle(.right)
    #expect(form.type == .apiKey)
    _ = form.handle(.left)
    _ = form.handle(.left)
    #expect(form.type == .identifier)
    _ = form.handle(.right)
    #expect(form.type == nil)
  }

  @Test func aNewItemsExposureFollowsItsTypeUntilItIsChosen() {
    var form = ItemForm(.newItem(folder: ""))
    #expect(form.exposureIsDefault)
    _ = form.handle(.down)
    for _ in 0..<5 { _ = form.handle(.right) }
    #expect(form.type == .privateKey)
    #expect(form.exposure == .explicit)
    #expect(form.exposureIsDefault)
    _ = form.handle(.down)
    _ = form.handle(.right)
    #expect(form.exposure == .protected)
    #expect(!form.exposureIsDefault)
    _ = form.handle(.up)
    _ = form.handle(.right)
    #expect(form.exposure == .protected)
  }

  @Test func controlRTurnsAFieldIntoAReferenceAndBack() {
    var form = ItemForm(.newItem(folder: ""))
    for _ in 0..<5 { _ = form.handle(.down) }
    #expect(form.focus == .field(.account))
    form.typeText("me/email")
    #expect(form.fieldKind(of: .field(.account)) == .text)
    _ = form.handle(.control("r"))
    #expect(form.fieldKind(of: .field(.account)) == .reference)
    #expect(form.input(of: .field(.account))?.text == "me/email")
    _ = form.handle(.control("r"))
    #expect(form.fieldKind(of: .field(.account)) == .text)
  }

  @Test func enterOnAddFieldAddsAFreeFieldAndFocusesItsName() {
    var form = ItemForm(.newItem(folder: ""))
    for _ in 0..<7 { _ = form.handle(.down) }
    #expect(form.focus == .addField)
    #expect(form.handle(.enter) == nil)
    #expect(form.focus == .freeKey(0))
    form.typeText("region")
    _ = form.handle(.enter)
    #expect(form.focus == .freeText(0))
    form.typeText("eu")
    _ = form.handle(.control("r"))
    #expect(form.freeFields.map(\.key.text) == ["region"])
    #expect(form.freeFields.map(\.field.input.text) == ["eu"])
    #expect(form.fieldKind(of: .freeKey(0)) == .reference)
    _ = form.handle(.enter)
    #expect(form.focus == .addField)
    _ = form.handle(.enter)
    #expect(form.focus == .freeKey(1))
    #expect(form.rows.suffix(6) == [.freeKey(0), .freeText(0), .freeKey(1), .freeText(1), .addField, .value])
  }

  @Test func aRefusedPasteIsTheMessageUntilTheNextKey() {
    var form = ItemForm(.newItem(folder: ""))
    #expect(form.handle(.pasted(Array("a\nb".utf8))) == nil)
    #expect(form.message == "a field holds one line")
    _ = form.handle(.character("x"))
    #expect(form.message == nil)
    #expect(form.name.text == "x")
  }

}
