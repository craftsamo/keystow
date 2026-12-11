import Foundation

/// What keystow knows about itself.
public enum Keystow {
  /// The version that `keystow --version` prints: the `version` of `version.json`, a file among these sources whose
  /// bytes the package manager makes a constant of this module. A release sets it there, in the commit that its tag
  /// names (decision 0007).
  public static let version = version(in: PackageResources.version_json) ?? "unknown"

  /// The top-level `version` of a JSON document, or `nil` when `document` is none or has no such text.
  static func version(in document: [UInt8]) -> String? {
    let object = try? JSONSerialization.jsonObject(with: Data(document)) as? [String: Any]
    return object?["version"] as? String
  }
}
