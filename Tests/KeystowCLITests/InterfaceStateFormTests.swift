import KeystowCore
import Testing

@testable import KeystowCLI

/// The forms of the state, in the suite of `InterfaceStateTests.swift`, whose helpers they use.
extension InterfaceStateTests {
  /// A made-up value, which no test stores anywhere that matters.
  var madeUpValue: String { "Zq7#vK9!xW2" }

  /// The state after `n` pressed on the first row, the folder `acme/`, with `typed` added to the name.
  func newItemForm(name typed: String = "NEW", canSeal: Bool = false) -> InterfaceState {
    var state = state()
    state.apply(Fixtures.snapshot(), canSeal: canSeal)
    press(&state, [.character("n")] + typing(typed))
    return state
  }

  /// Types the made-up value into the form's value row.
  func typeValue(_ state: inout InterfaceState, into row: RowID = .value) {
    while let form = state.form, form.focus != row { press(&state, [.down]) }
    press(&state, typing(madeUpValue))
  }

  /// What the effect asks to store, or `nil` when it asks for something else.
  func stored(_ effects: [InterfaceEffect]) -> (
    name: ItemName, changes: FieldChanges, replace: Bool, value: SecretBytes
  )? {
    guard case .store(let name, let changes, let replace, let value)? = effects.first else { return nil }
    return (name, changes, replace, value)
  }

  @Test func nOpensTheFormOfANewItemInTheFolderOfTheSelectedRow() {
    var state = state()
    press(&state, [.character("n")])
    #expect(state.form?.kind == .newItem(folder: "acme") && state.form?.name.text == "acme/")
    press(&state, [.escape])
    state.select(token)
    press(&state, [.character("n")])
    #expect(state.form?.kind == .newItem(folder: "acme/web"))
    press(&state, [.escape])
    state.select(Fixtures.name("aws/prod"))
    press(&state, [.character("n")])
    #expect(state.form?.kind == .newItem(folder: "aws"))
    var empty = InterfaceState(snapshot: Fixtures.snapshot(items: []))
    press(&empty, [.character("n")])
    #expect(empty.form?.kind == .newItem(folder: "") && empty.form?.name.text == "")
  }

  @Test func vOpensTheFormOfANewValueOrSaysWhyItCannot() {
    var state = state()
    press(&state, [.character("v")])
    #expect(state.form == nil)
    #expect(state.message == InterfaceMessage(text: "select an item to give it a new value", isError: true))
    var empty = InterfaceState(snapshot: Fixtures.snapshot(items: []))
    press(&empty, [.character("v")])
    #expect(empty.form == nil && empty.message?.isError == true)
    let old = Fixtures.name("me/OLD_TOKEN")
    var unreadable = InterfaceState(
      snapshot: Fixtures.snapshot(items: [Fixtures.item(old.rawValue, isReadable: false)]))
    unreadable.select(old)
    press(&unreadable, [.character("v")])
    #expect(unreadable.form == nil)
    #expect(unreadable.message == InterfaceMessage(text: KeystowError.unreadable(old).message, isError: true))
    state.select(token)
    press(&state, [.character("v")])
    #expect(state.form?.kind == .newValue(token) && state.form?.focus == .value)
  }

  @Test(arguments: ["n", "v"] as [Character])
  func nAndVOpenNoFormInAStoreThatLostItsPasswordAndSayWhy(_ key: Character) {
    let path = "/tmp/keystow.keychain-db"
    var state = InterfaceState(snapshot: Fixtures.snapshot(problems: [.passwordLost(path: path)]))
    state.select(token)
    press(&state, [.character(key)])
    #expect(state.form == nil)
    #expect(state.message == InterfaceMessage(text: KeystowError.passwordLost(path: path).message, isError: true))
    // A read that no longer finds the problem lets the form open.
    state.apply(Fixtures.snapshot())
    press(&state, [.character(key)])
    #expect(state.form != nil && state.message == nil)
  }

  @Test func vOnAProtectedItemOpensNoFormWhereTheStoreCannotSealAndSaysWhy() {
    let sealed = StoredItem(
      name: Fixtures.name("acme/SEALED"), document: ItemDocument(exposure: .protected), created: nil, modified: nil)
    let snapshot = Fixtures.snapshot(items: Fixtures.items + [sealed])
    var state = InterfaceState(snapshot: snapshot)
    state.select(sealed.name)
    press(&state, [.character("v")])
    #expect(state.form == nil)
    #expect(state.message == InterfaceMessage(text: KeystowError.noRecoveryKey.message, isError: true))
    // The reason is the one that the read found.
    state.apply(snapshot, canSeal: false, sealRefusal: .keysNotThisMacs)
    press(&state, [.character("v")])
    #expect(
      state.form == nil && state.message == InterfaceMessage(text: KeystowError.keysNotThisMacs.message, isError: true))
    // A store that can seal, and an item that is not protected, open the form.
    state.select(token)
    press(&state, [.character("v")])
    #expect(state.form?.kind == .newValue(token))
    press(&state, [.escape])
    state.apply(snapshot, canSeal: true)
    state.select(sealed.name)
    press(&state, [.character("v")])
    #expect(state.form?.kind == .newValue(sealed.name))
  }

  @Test func theKeysGoToTheFormWhileItIsOpen() {
    var state = state()
    press(&state, [.character("n")])
    #expect(press(&state, typing("qjrvn/?c")).isEmpty)
    #expect(state.form?.name.text == "acme/qjrvn/?c" && state.overlay == nil && !state.isFiltering)
    #expect(state.selected == folderID("acme/"))
  }

  @Test func aFormThatIsSavedGivesTheStoreEffectAndTakesNoKeyUntilTheResult() throws {
    var state = newItemForm()
    typeValue(&state)
    let effects = press(&state, [.control("s")])
    let request = try #require(stored(effects))
    #expect(request.name == Fixtures.name("acme/NEW") && !request.replace && request.changes.isEmpty)
    #expect(sameBytes(request.value, madeUpValue))
    #expect(state.isSaving)
    let before = state.form?.name.text
    #expect(press(&state, typing("x") + [.escape, .control("s"), .down, .character("q")]).isEmpty)
    #expect(state.form?.name.text == before && state.form != nil && state.isSaving)
  }

  @Test func theChosenExposureAndTheFieldsAreStoredToo() throws {
    var state = newItemForm()
    press(&state, [.down, .right, .down, .right, .down] + typing("a note"))
    typeValue(&state)
    let request = try #require(stored(press(&state, [.control("s")])))
    #expect(request.changes.exposure == .explicit)
    #expect(request.changes.fields[FieldKey(.description)] == .set(.text("a note")))
  }

  @Test func aFormWithAProblemIsNotSavedAndShowsItsProblems() throws {
    var state = state()
    state.select(token)
    press(&state, [.character("n")] + typing("TOKEN"))
    #expect(state.form?.name.text == "acme/web/TOKEN")
    typeValue(&state)
    #expect(press(&state, [.control("s")]).isEmpty)
    #expect(!state.isSaving && state.form?.saveAsked == true)
    let existing = Set(state.snapshot.items.map(\.name))
    #expect(state.form?.problems(existing: existing, canSeal: false)[.name] != nil)
    // The focus goes to the first row with a problem, so that its reason shows.
    #expect(state.form?.focus == .name)
    // An empty value is reported once a save is asked for, and not saved either.
    var empty = newItemForm()
    #expect(press(&empty, [.control("s")]).isEmpty && !empty.isSaving)
    #expect(empty.form?.problems(existing: existing, canSeal: false)[.value] != nil)
    #expect(empty.form?.focus == .value)
    // A form that is saved keeps its focus.
    typeValue(&empty)
    press(&empty, [.up])
    #expect(stored(press(&empty, [.control("s")])) != nil && empty.form?.focus == .addField)
  }

  @Test func aProtectedExposureIsSavedOnlyWhereTheStoreCanSeal() throws {
    for canSeal in [false, true] {
      var state = newItemForm(canSeal: canSeal)
      press(&state, [.down, .down, .right, .right])
      #expect(state.form?.exposure == .protected)
      typeValue(&state)
      let effects = press(&state, [.control("s")])
      #expect(state.canSeal == canSeal)
      #expect(effects.isEmpty == !canSeal && state.isSaving == canSeal)
      #expect(state.form?.focus == (canSeal ? .value : .exposure))
      #expect(stored(effects)?.changes.exposure == (canSeal ? Exposure.protected : nil))
    }
  }

  @Test func aNewValueIsAReplacementWithNoFieldChange() throws {
    var state = state()
    state.select(token)
    press(&state, [.character("v")])
    press(&state, typing(madeUpValue))
    let request = try #require(stored(press(&state, [.enter])))
    #expect(request.name == token && request.replace && request.changes.isEmpty)
    #expect(sameBytes(request.value, madeUpValue))
  }

  @Test func escapeClosesTheFormAndControlCWipesTheValueAndControlZKeepsIt() {
    var state = newItemForm()
    typeValue(&state)
    #expect(press(&state, [.escape]).isEmpty && state.form == nil && state.message == nil)
    state = newItemForm()
    typeValue(&state)
    #expect(press(&state, [.control("z")]) == [.suspend])
    #expect(state.form?.valueInput.isEmpty == false)
    #expect(press(&state, [.control("c")]) == [.quit])
    #expect(state.form?.valueInput.isEmpty == true)
    var saving = newItemForm()
    typeValue(&saving)
    press(&saving, [.control("s")])
    #expect(press(&saving, [.control("z")]) == [.suspend])
    #expect(press(&saving, [.control("c")]) == [.quit])
  }

  @Test func aPasteOfSeveralLinesIsRefusedNamingTheItem() {
    var state = state()
    state.select(token)
    press(&state, [.character("v")])
    press(&state, [.pasted(Array("one\ntwo".utf8))])
    let several = "a value of several lines comes on standard input: keystow set"
    #expect(state.form?.message == several + " --replace acme/web/TOKEN")
    #expect(state.form?.valueInput.isEmpty == true)
    var fresh = newItemForm()
    press(&fresh, Array(repeating: .down, count: 8) + [.pasted(Array("a\nb".utf8))])
    #expect(fresh.form?.message == several + " acme/NEW")
  }

  @Test func theValueTakesNoKeyWhileAnotherRowHasAProblemOrTheNameIsNotFinished() {
    // The folder's prefill is no name yet.
    var state = state()
    press(&state, [.character("n")])
    typeValue(&state)
    #expect(state.form?.focus == .value && state.form?.valueInput.isEmpty == true)
    #expect(press(&state, [.pasted(madeUpValue)]).isEmpty && state.form?.valueInput.isEmpty == true)
    press(&state, [.control("s")])
    #expect(state.form?.focus == .name && !state.isSaving)
    // A name that is taken is a problem as well, and the value stays as it was typed, until the name is changed.
    press(&state, typing("web/DATABASE_URL"))
    #expect(state.form?.problems(existing: Set(Fixtures.items.map(\.name)), canSeal: false)[.name] != nil)
    typeValue(&state)
    #expect(state.form?.valueInput.isEmpty == true)
    press(&state, Array(repeating: .up, count: 8) + [.control("u")] + typing("NEW"))
    typeValue(&state)
    #expect(state.form?.valueInput.isEmpty == false)
  }

  @Test func aPasteWithNoFormIsIgnoredAndOneInTheFormIsTheValue() throws {
    var state = state()
    #expect(press(&state, [.pasted(Array("text".utf8)), .pasteTooLarge, .invalid]).isEmpty)
    #expect(state.form == nil && state.message == nil)
    state.select(token)
    press(&state, [.character("v"), .pasted(Array(madeUpValue.utf8))])
    let request = try #require(stored(press(&state, [.control("s")])))
    #expect(sameBytes(request.value, madeUpValue))
  }

  @Test func theFormTakesOnlyTheKeysThatLeaveOrStopWhileTheTerminalIsTooSmall() {
    let tooSmall = InterfaceLayout(size: .init(columns: 39, lines: 24))
    var state = state()
    press(&state, [.character("n")])
    #expect(press(&state, typing("q") + [.pasted(Array(madeUpValue.utf8)), .escape], layout: tooSmall).isEmpty)
    #expect(state.form?.name.text == "acme/")
    #expect(press(&state, [.control("c")], layout: tooSmall) == [.quit])
  }

  @Test func aStoredItemClosesTheFormAndSaysWhatWasDone() {
    var state = newItemForm()
    typeValue(&state)
    press(&state, [.control("s")])
    state.finishChange(.stored(Fixtures.name("acme/NEW"), replace: false, notices: []))
    #expect(state.form == nil && !state.isSaving)
    #expect(state.message == InterfaceMessage(text: "stored acme/NEW", isError: false))
    var replaced = state
    replaced.select(token)
    press(&replaced, [.character("v")])
    replaced.finishChange(.stored(token, replace: true, notices: []))
    #expect(replaced.message == InterfaceMessage(text: "gave acme/web/TOKEN a new value", isError: false))
    let notices = [
      Notice.missingReference(item: token, field: FieldKey(.account), target: Fixtures.name("me/work")),
      .unreadableItemsMayReferToOldNames(count: 2),
    ]
    replaced.finishChange(.stored(token, replace: true, notices: notices))
    // One notice on each line.
    #expect(replaced.message == InterfaceMessage(lines: notices.map(\.message), isError: false))
  }

  @Test func aChangeThatFailsKeepsTheFormWithItsValueAndSaysWhy() throws {
    var state = newItemForm()
    typeValue(&state)
    press(&state, [.control("s")])
    state.failStoring("the item could not be stored")
    #expect(!state.isSaving && state.form?.message == "the item could not be stored")
    #expect(state.form?.valueInput.isEmpty == false)
    let request = try #require(stored(press(&state, [.control("s")])))
    #expect(sameBytes(request.value, madeUpValue) && state.isSaving)
  }
}
