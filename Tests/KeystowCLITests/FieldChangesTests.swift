import KeystowCore
import Testing

@testable import KeystowCLI

@Suite struct FieldChangesTests {
  @Test func readsAssignmentsReferencesAndAnExposure() throws {
    let changes = try FieldChanges(
      assignments: ["type=token", "url=https://example.com/a=b", "note="], references: ["account=me/work-email"],
      exposure: "explicit")
    #expect(changes.fields[FieldKey(.type)] == .set(.text("token")))
    #expect(changes.fields[FieldKey(.url)] == .set(.text("https://example.com/a=b")))
    #expect(changes.fields[try FieldKey("note")] == .remove)
    #expect(changes.fields[FieldKey(.account)] == .set(.reference(try ItemName("me/work-email"))))
    #expect(changes.exposure == .explicit)
    #expect(changes.type == .token)
  }

  @Test func appliesItsChangesToADocument() throws {
    let document = ItemDocument(
      exposure: .inject, fields: [try FieldKey("note"): .text("old"), try FieldKey("region"): .text("eu")])
    let changes = try FieldChanges(assignments: ["note=", "region=us"], references: [], exposure: "explicit")
    let changed = changes.applied(to: document)
    #expect(changed.fields == [try FieldKey("region"): .text("us")])
    #expect(changed.exposure == .explicit)
  }

  @Test(arguments: ["not-a-real-password", "bm90LWEtcmVhbA=="])
  func refusesAValueWrittenAsAnAssignmentWithoutRepeatingIt(_ argument: String) {
    do {
      _ = try FieldChanges(assignments: [argument], references: [], exposure: nil)
      Issue.record("an argument that may be a value was accepted")
    } catch let error as KeystowError {
      #expect(error == .invalidAssignment)
      #expect(!error.message.contains(argument.prefix(8)))
    } catch {
      Issue.record("unexpected error \(error)")
    }
  }

  @Test func listsOnlyTheReferencesItWrites() throws {
    let changes = try FieldChanges(
      assignments: ["region=eu"], references: ["passphrase=keys/pass", "account=me/email"], exposure: nil)
    #expect(changes.writtenReferences.map(\.field.rawValue) == ["account", "passphrase"])
    #expect(changes.writtenReferences.map(\.target.rawValue) == ["me/email", "keys/pass"])
  }

  @Test(arguments: [
    (["note=a", "note=b"], [String]()), (["account=x"], ["account=me/a"]), (["type=secret"], []), (["Type=token"], []),
    ([], ["account"]), ([], ["account="]), ([], ["account=a b"]),
  ])
  func refusesBrokenAssignments(_ assignments: [String], _ references: [String]) {
    #expect(throws: KeystowError.self) {
      try FieldChanges(assignments: assignments, references: references, exposure: nil)
    }
  }

  @Test(arguments: ["everyone", "Protected", ""])
  func refusesAnExposureThatIsNone(_ exposure: String) {
    #expect(throws: KeystowError.self) { try FieldChanges(assignments: [], references: [], exposure: exposure) }
  }

  @Test(arguments: Exposure.allCases)
  func takesEachExposure(_ exposure: Exposure) throws {
    let changes = try FieldChanges(assignments: [], references: [], exposure: exposure.rawValue)
    #expect(changes.exposure == exposure)
    #expect(changes.applied(to: ItemDocument(exposure: .inject)).exposure == exposure)
  }
}
