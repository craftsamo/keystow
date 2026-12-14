import Testing

@testable import KeystowCore

/// The names that `KEYSTOW_PASSED` holds. Every name here is made up.
@Suite struct PassedNamesTests {
  @Test func readsNoNamesFromNothingOrAnEmptyValue() {
    #expect(PassedNames.parse(nil).isEmpty)
    #expect(PassedNames.parse("").isEmpty)
    #expect(PassedNames.parse(":::").isEmpty)
  }

  @Test func splitsTheValueOnColons() {
    #expect(PassedNames.parse("ALPHA") == ["ALPHA"])
    #expect(PassedNames.parse("ZED:ALPHA:MODE_2") == ["ZED", "ALPHA", "MODE_2"])
    #expect(PassedNames.parse("A::B:") == ["A", "B"])
  }

  @Test(arguments: ["1ST", "has space", "KEYSTOW_LAUNCH", "KEYSTOW_PASSED", "not-a-name", "caf\u{E9}"])
  func passesOverAnEntryThatNoDeclarationCouldName(entry: String) {
    #expect(PassedNames.parse("GOOD:\(entry):FINE") == ["GOOD", "FINE"])
  }

  @Test func passesOverAnEntryThatIsEmptyOrHoldsOnlyWhitespace() {
    #expect(PassedNames.parse("A: :B") == ["A", "B"])
  }

  @Test func splitsOnTheByteEvenWhereACombiningMarkFollowsIt() {
    #expect(PassedNames.parse("A:\u{301}:B") == ["A", "B"])
    #expect(PassedNames.parse("A\u{301}:B") == ["B"])
  }

  @Test func writesTheNamesSortedAndSeparatedByColons() {
    #expect(PassedNames.value(for: ["ZED", "ALPHA", "MODE"]) == "ALPHA:MODE:ZED")
    #expect(PassedNames.value(for: ["ONLY"]) == "ONLY")
    #expect(PassedNames.value(for: []) == "")
  }

  @Test func readsBackWhatItWrote() {
    let names: Set<String> = ["B_NAME", "A_NAME", "c1"]
    #expect(PassedNames.parse(PassedNames.value(for: names)) == names)
    #expect(PassedNames.value(for: PassedNames.parse("B:A")) == "A:B")
  }
}
