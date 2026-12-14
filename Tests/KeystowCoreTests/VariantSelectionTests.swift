import KeystowTestSupport
import Testing

@testable import KeystowCore

@Suite struct VariantSelectionTests {
  private let variant = KeystowVariable.variant
  private let launch = KeystowVariable.launch

  private func withVariants(_ names: String...) -> Declaration {
    Declaration(
      base: Mappings(settings: ["A": "a"]),
      variants: Dictionary(uniqueKeysWithValues: names.map { ($0, Mappings(settings: ["A": $0])) }))
  }

  private func select(_ environment: [String: String], _ declarations: [Declaration]) throws(VariantSelection.Refusal)
    -> VariantSelection
  {
    try VariantSelection.select(environment: Environment(environment), declarations: declarations)
  }

  @Test func appliesNoVariantWhenNoneIsAsked() throws {
    #expect(try select([:], [withVariants("production")]) == VariantSelection(variant: nil, isInsideLaunch: false))
    #expect(try select([variant: ""], [withVariants("production")]).variant == nil)
  }

  @Test func selectsAVariantThatSomeDeclarationHas() throws {
    let selection = try select([variant: "production"], [withVariants("test"), withVariants("production")])
    #expect(selection == VariantSelection(variant: "production", isInsideLaunch: false))
  }

  @Test func refusesAVariantThatNoDeclarationHasWhenSomethingIsDeclared() {
    #expect(throws: VariantSelection.Refusal.unknown("production")) {
      try select([variant: "production"], [withVariants("test")])
    }
    #expect(throws: VariantSelection.Refusal.unknown("production")) {
      try select([variant: "production"], [Declaration(), withVariants()])
    }
    #expect(throws: VariantSelection.Refusal.unknown("production")) {
      try select([variant: "production"], [Declaration(base: Mappings(required: ["A"]))])
    }
  }

  @Test func appliesNoVariantWhenNothingIsDeclaredAtAll() throws {
    #expect(try select([variant: "production"], []).variant == nil)
    #expect(try select([variant: "production"], [Declaration(), Declaration()]).variant == nil)
  }

  @Test(arguments: ["a b", "é", "a/b", "a\u{1B}b", "a:b"])
  func refusesWhatCannotBeAVariantsName(_ name: String) {
    #expect(throws: VariantSelection.Refusal.notAName) {
      try select([variant: name], [withVariants("production")])
    }
    #expect(throws: VariantSelection.Refusal.notAName) { try select([variant: name], []) }
  }

  @Test func takesTheVariantOfTheLaunchItRunsInside() throws {
    let selection = try select([launch: "production"], [withVariants("test")])
    #expect(selection == VariantSelection(variant: "production", isInsideLaunch: true))
    #expect(try select([launch: "production", variant: "production"], []).variant == "production")
    #expect(try select([launch: "production", variant: ""], []).variant == "production")
  }

  @Test func takesNoVariantInsideALaunchThatHasNone() throws {
    #expect(
      try select([launch: ""], [withVariants("production")]) == VariantSelection(variant: nil, isInsideLaunch: true))
    #expect(try select([launch: "", variant: ""], []).isInsideLaunch)
  }

  @Test func refusesAnotherVariantInsideALaunch() {
    #expect(throws: VariantSelection.Refusal.another) {
      try select([launch: "production", variant: "test"], [withVariants("test", "production")])
    }
    #expect(throws: VariantSelection.Refusal.another) {
      try select([launch: "", variant: "test"], [withVariants("test")])
    }
    #expect(throws: VariantSelection.Refusal.another) { try select([launch: "production", variant: "a b"], []) }
  }

  @Test func noticesAVariantOnlyOutsideALaunch() throws {
    #expect(try select([variant: "production"], [withVariants("production")]).notice == "variant production")
    #expect(try select([launch: "production"], []).notice == nil)
    #expect(try select([launch: "production", variant: "production"], []).notice == nil)
    #expect(try select([:], [withVariants("production")]).notice == nil)
    #expect(try select([launch: ""], []).notice == nil)
  }

  @Test func takesNoVariantFromANameThatOnlyLooksLikeKeystowVariant() throws {
    let selection = try select([lookalike(of: variant): "production"], [withVariants("production")])
    #expect(selection == VariantSelection(variant: nil, isInsideLaunch: false))
  }

  @Test func isOutsideALaunchUnderANameThatOnlyLooksLikeKeystowLaunch() throws {
    let selection = try select([lookalike(of: launch): "production"], [withVariants("production")])
    #expect(selection == VariantSelection(variant: nil, isInsideLaunch: false))
  }

  @Test func isEmptyWhenNothingIsMapped() {
    #expect(Mappings().isEmpty)
    #expect(!Mappings(folders: [try! Folder("a/")]).isEmpty)
    #expect(!Mappings(secrets: ["A": try! ItemName("a")]).isEmpty)
    #expect(!Mappings(settings: ["A": ""]).isEmpty)
    #expect(!Mappings(required: ["A"]).isEmpty)
  }

  @Test func aDeclarationIsEmptyWhenItsBaseIsAndItHasNoVariant() {
    #expect(Declaration().isEmpty)
    #expect(!Declaration(base: Mappings(settings: ["A": "a"])).isEmpty)
    #expect(!Declaration(variants: ["production": Mappings()]).isEmpty)
  }
}
