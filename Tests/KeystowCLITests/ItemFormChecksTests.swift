import KeystowCore
import Testing

@testable import KeystowCLI

@Suite struct ItemFormChecksTests {
  private let taken: Set<ItemName> = [try! ItemName("acme/TOKEN")]

  private func problems(_ form: ItemForm, canSeal: Bool = true) -> [RowID: String] {
    form.problems(existing: taken, canSeal: canSeal)
  }

  private func newItem(named name: String = "acme/NEW") -> ItemForm {
    var form = ItemForm(.newItem(folder: ""))
    form.typeText(name)
    return form
  }

  @Test func aFormThatIsFilledInHasNoProblem() {
    var form = newItem()
    form.fill(.field(.url), with: "https://example.com/a")
    form.fill(.field(.expires), with: "2027-03-31")
    form.fill(.value, with: "not-a-real-value")
    #expect(problems(form).isEmpty)
    #expect(form.canSave(existing: taken, canSeal: true))
  }

  @Test func aNameThatIsNotValidIsTheProblemOfItsRow() {
    let form = newItem(named: "acme//NEW")
    #expect(problems(form)[.name] == KeystowError.invalidName.message)
  }

  @Test func aNameThatEndsInASlashIsReportedOnlyOnceSaveIsAsked() {
    var form = ItemForm(.newItem(folder: "acme"))
    #expect(problems(form).isEmpty)
    form.typeText("web/")
    #expect(problems(form).isEmpty)
    #expect(!form.canSave(existing: taken, canSeal: true))
    _ = form.handle(.control("s"))
    #expect(problems(form)[.name] == KeystowError.invalidName.message)
    // Any other name that is not valid is reported at once.
    #expect(problems(newItem(named: "acme/a b"))[.name] == KeystowError.invalidName.message)
  }

  @Test func aNameThatIsTakenIsTheProblemOfItsRow() throws {
    let form = newItem(named: "acme/TOKEN")
    #expect(problems(form)[.name] == KeystowError.alreadyExists(try ItemName("acme/TOKEN")).message)
  }

  @Test func anEmptyNameAndValueAreReportedOnlyOnceSaveIsAsked() {
    var form = ItemForm(.newItem(folder: ""))
    #expect(problems(form).isEmpty)
    #expect(!form.canSave(existing: taken, canSeal: true))
    _ = form.handle(.control("s"))
    #expect(problems(form)[.name] == KeystowError.invalidName.message)
    #expect(problems(form)[.value] == "the value is empty")
  }

  @Test func aFieldNameThatIsRefusedOrGivenTwiceIsTheProblemOfItsNameRow() throws {
    var form = newItem()
    form.fill(.field(.url), with: "https://example.com")
    form.moveFocus(to: .addField)
    _ = form.handle(.enter)
    form.typeText("exposure")
    _ = form.handle(.enter)
    form.typeText("x")
    _ = form.handle(.down)
    _ = form.handle(.enter)
    form.typeText("url")
    _ = form.handle(.enter)
    form.typeText("https://example.com/b")
    let found = problems(form)
    #expect(found[.freeKey(0)] == (try FieldKeyRefusal.message(of: "exposure")))
    #expect(found[.freeKey(1)] == KeystowError.invalidField(key: "url", reason: "is given more than once").message)
    #expect(found[.field(.url)] == KeystowError.invalidField(key: "url", reason: "is given more than once").message)
  }

  @Test(arguments: [
    (WellKnownField.url, "ftp://example.com"), (.expires, "2026-02-30"), (.description, "=abc"),
    (.description, "one\u{202E}two"),
  ])
  func aTextThatTheCommandsRefuseIsTheProblemOfItsRow(_ field: WellKnownField, _ text: String) {
    var form = newItem()
    form.fill(.field(field), with: text)
    #expect(problems(form)[.field(field)] != nil)
    #expect(problems(form).count == 1)
  }

  @Test func aReferenceNeedsAValidNameButNotAnItemThatExists() {
    var form = newItem()
    form.fill(.field(.account), with: "me/missing")
    _ = form.handle(.control("r"))
    #expect(problems(form).isEmpty)
    form.typeText(" a")
    #expect(problems(form)[.field(.account)] == KeystowError.invalidName.message)
  }

  @Test func aReferenceInAFieldThatHoldsTextIsRefused() {
    var form = newItem()
    form.fill(.field(.url), with: "me/email")
    _ = form.handle(.control("r"))
    #expect(
      problems(form)[.field(.url)]
        == KeystowError.invalidField(key: "url", reason: "holds text, not a reference").message)
  }

  @Test func aProtectedExposureIsRefusedInAStoreThatCannotSeal() {
    var form = newItem()
    form.moveFocus(to: .exposure)
    _ = form.handle(.right)
    _ = form.handle(.right)
    #expect(form.exposure == .protected)
    #expect(problems(form, canSeal: false)[.exposure] == "this store cannot protect a value yet")
    #expect(problems(form, canSeal: true)[.exposure] == nil)
  }

  @Test func theReasonThatTheStoreCannotSealIsTheOneThatTheRefusalGives() {
    var form = newItem()
    form.moveFocus(to: .exposure)
    _ = form.handle(.right)
    _ = form.handle(.right)
    for refusal in [KeystowError.noRecoveryKey, .keysNotThisMacs] {
      let found = form.problems(existing: taken, canSeal: false, sealRefusal: refusal.message)
      #expect(found[.exposure] == refusal.message)
    }
    #expect(form.problems(existing: taken, canSeal: true, sealRefusal: "no reason")[.exposure] == nil)
  }

  @Test func anItemThatIsProtectedAlreadyNeedsNoSealer() throws {
    let current = ItemDocument(exposure: .protected, fields: [:])
    let form = ItemForm(.edit(try ItemName("acme/TOKEN"), current: current))
    #expect(problems(form, canSeal: false).isEmpty)
  }

  @Test func theValueIsTheProblemOfItsRowWhenItDroppedBytes() {
    var form = newItem()
    form.moveFocus(to: .value)
    form.typeText("not-a-real-value")
    _ = form.handle(.invalid)
    #expect(problems(form)[.value] == "the value holds a character that a value cannot hold")
    #expect(!form.canSave(existing: taken, canSeal: true))
  }

  @Test func aNewValueNeedsOnlyAValue() throws {
    var form = ItemForm(.newValue(try ItemName("acme/TOKEN")))
    #expect(!form.canSave(existing: taken, canSeal: true))
    form.typeText("not-a-real-value")
    #expect(form.canSave(existing: taken, canSeal: true))
  }

  @Test func anEditHasNoValueToCheck() throws {
    let form = ItemForm(.edit(try ItemName("acme/TOKEN"), current: ItemDocument(exposure: .inject)))
    #expect(form.canSave(existing: taken, canSeal: true))
  }
}

/// What `FieldKey` says of a name that it refuses.
private enum FieldKeyRefusal {
  static func message(of name: String) throws -> String {
    do {
      _ = try FieldKey(name)
      return ""
    } catch let error as KeystowError {
      return error.message
    }
  }
}
