import KeystowCore
import Testing

@testable import KeystowCLI

@Suite struct ItemFormValueTests {
  private let severalLines = Array("a\nb".utf8)

  @Test func aPasteOfSeveralLinesNamesTheCommandWithTheItemsName() throws {
    var form = ItemForm(.newValue(try ItemName("acme/TOKEN")))
    _ = form.handle(.pasted(severalLines))
    #expect(form.message == "a value of several lines comes on standard input: keystow set --replace acme/TOKEN")
  }

  @Test func aNewItemNamesItsOwnNameInTheMessage() {
    var form = ItemForm(.newItem(folder: "acme"))
    form.fill(.name, with: "NEW")
    form.moveFocus(to: .value)
    _ = form.handle(.pasted(severalLines))
    #expect(form.message == "a value of several lines comes on standard input: keystow set acme/NEW")
  }

  @Test func theValueTakesNoKeyWhileTheNameIsNotFinishedOrARowHasAProblem() {
    var form = ItemForm(.newItem(folder: "acme"))
    #expect(form.valueIsLocked(existing: [], canSeal: true))
    form.moveFocus(to: .value)
    #expect(form.handle(.pasted(severalLines)) == nil)
    form.typeText("not-a-real-value")
    #expect(form.valueInput.isEmpty && form.message == nil)
    form.fill(.name, with: "NEW")
    #expect(!form.valueIsLocked(existing: [], canSeal: true))
    // A protected exposure that the store cannot seal is a problem too.
    form.moveFocus(to: .exposure)
    _ = form.handle(.right)
    _ = form.handle(.right)
    #expect(form.valueIsLocked(existing: [], canSeal: false) && !form.valueIsLocked(existing: [], canSeal: true))
    form.moveFocus(to: .value)
    _ = form.handle(.character("a"), existing: [], canSeal: false)
    #expect(form.valueInput.isEmpty)
    _ = form.handle(.character("a"), existing: [], canSeal: true)
    #expect(!form.valueInput.isEmpty)
  }

  @Test func theValueAppearsInNoStringTheFormExposes() {
    var form = ItemForm(.newItem(folder: "acme"))
    form.fill(.name, with: "NEW")
    form.fill(.value, with: "not-a-real-value-4417")
    _ = form.handle(.pasted(Array("-more-fake-bytes".utf8)))
    _ = form.handle(.pasted(severalLines))
    var dumped = ""
    dump(form, to: &dumped)
    var exposed = [String(describing: form), String(reflecting: form), dumped, form.message ?? ""]
    exposed += form.rows.compactMap { form.input(of: $0)?.text }
    #expect(form.valueInput.refusal == nil)
    #expect(exposed.allSatisfy { !$0.contains("not-a-real") && !$0.contains("more-fake") })
  }

  @Test func takeValueGivesTheValueOnceAndOverwritesIt() throws {
    var form = ItemForm(.newValue(try ItemName("acme/TOKEN")))
    form.typeText("not-a-real-value")
    #expect(sameBytes(try form.takeValue(), "not-a-real-value"))
    #expect(form.valueInput.isEmpty)
    #expect(throws: KeystowError.valueRefused(reason: "is empty")) { try form.takeValue() }
  }

  @Test func wipeEmptiesTheValue() throws {
    var form = ItemForm(.newValue(try ItemName("acme/TOKEN")))
    form.typeText("not-a-real-value")
    form.wipe()
    #expect(form.valueInput.isEmpty)
  }
}
