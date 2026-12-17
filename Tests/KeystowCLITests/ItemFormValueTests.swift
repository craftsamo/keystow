import KeystowCore
import Testing

@testable import KeystowCLI

@Suite struct ItemFormValueTests {
  private let severalLines = Array("a\nb".utf8)

  @Test func aPasteOfSeveralLinesNamesTheCommandWithTheItemsName() throws {
    var form = ItemForm(.newValue(try ItemName("acme/TOKEN")))
    _ = form.handle(.pasted(severalLines))
    #expect(form.message == "a value of several lines comes on standard input: keystow set acme/TOKEN")
  }

  @Test func aNewItemWithNoValidNameLeavesNAMEInTheMessage() {
    var form = ItemForm(.newItem(folder: ""))
    form.moveFocus(to: .value)
    _ = form.handle(.pasted(severalLines))
    #expect(form.message == "a value of several lines comes on standard input: keystow set NAME")
  }

  @Test func theValueAppearsInNoStringTheFormExposes() {
    var form = ItemForm(.newItem(folder: "acme"))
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
    #expect(try form.takeValue().data == Array("not-a-real-value".utf8))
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
