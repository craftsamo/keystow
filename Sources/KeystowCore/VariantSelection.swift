/// Which variant a launch, or `export`, applies (decision 0004).
public struct VariantSelection: Equatable, Sendable {
  /// The variant to lay over each declaration that has it; nil when none applies.
  public let variant: String?
  /// Whether the process runs inside another launch, which `KEYSTOW_LAUNCH` marks.
  public let isInsideLaunch: Bool

  /// Why no variant can be selected.
  public enum Refusal: Error, Equatable, Sendable {
    /// `KEYSTOW_VARIANT` holds what cannot be a variant's name. It is not repeated.
    case notAName
    /// Inside another launch, `KEYSTOW_VARIANT` asks for a variant other than that launch's.
    case another
    /// The declarations in play declare something, and none has the variant.
    case unknown(String)
  }

  /// What to say of the variant, as a phrase to follow `keystow: `: `variant <name>` when one is selected outside a
  /// launch; nil otherwise, since inside a launch nothing is said.
  public var notice: String? {
    guard let variant, !isInsideLaunch else { return nil }
    return "variant \(DisplayText.escaped(variant))"
  }

  /// Selects the variant that `environment` asks for, for the declarations in play.
  ///
  /// Inside a launch the variant is that launch's, and a declaration that lacks it applies its base. Outside one, a
  /// variant that no declaration has is refused unless nothing is declared, since falling back to the other mappings
  /// would run with the wrong secrets unseen.
  public static func select(
    environment: [String: String], declarations: [Declaration]
  ) throws(Refusal) -> VariantSelection {
    let asked = environment[KeystowVariable.variant].flatMap { $0.isEmpty ? nil : $0 }
    if let launch = environment[KeystowVariable.launch] {
      let variant = launch.isEmpty ? nil : launch
      if let asked, asked != variant { throw .another }
      return VariantSelection(variant: variant, isInsideLaunch: true)
    }
    guard let asked else { return VariantSelection(variant: nil, isInsideLaunch: false) }
    guard Declaration.isVariantName(asked) else { throw .notAName }
    if declarations.contains(where: { $0.variants[asked] != nil }) {
      return VariantSelection(variant: asked, isInsideLaunch: false)
    }
    guard declarations.allSatisfy(\.isEmpty) else { throw .unknown(asked) }
    return VariantSelection(variant: nil, isInsideLaunch: false)
  }
}
