import Foundation
import KeystowTestSupport
import Testing

@testable import KeystowCore

/// Every store here lives in a throwaway directory, with its password in a throwaway keychain.
@Suite struct StoreChangeTests {
  private let name = try! ItemName("acme/web/TOKEN")
  private let value = try! SecretValue(Array("not-a-real-token".utf8))
  private let document = ItemDocument(exposure: .inject, fields: [FieldKey(.type): .text("token")])

  @Test func changesTheValueAndKeepsTheDocument() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      try store.add(name, value: value, document: document)
      let rotated = try SecretValue(Array("rotated-token".utf8))
      try store.update(name, value: rotated)
      let reopened = try testStore.open()
      #expect(try reopened.value(of: name) == rotated)
      #expect(try reopened.item(name).document == document)
    }
  }

  @Test func changesTheDocumentAndKeepsTheValue() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      try store.add(name, value: value, document: document)
      var changed = document
      changed.exposure = .explicit
      changed.fields[try FieldKey("region")] = .text("eu")
      try store.update(name, document: changed)
      let reopened = try testStore.open()
      #expect(try reopened.item(name).document == changed)
      #expect(try reopened.value(of: name) == value)
    }
  }

  @Test func refusesToChangeAMissingItem() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      #expect(throws: KeystowError.notFound(name)) { try store.update(name, value: value) }
      try store.add(try ItemName("other"), value: value, document: document)
      #expect(throws: KeystowError.notFound(name)) { try store.update(name, value: value) }
      #expect(throws: KeystowError.notFound(name)) { try store.update(name) }
    }
  }

  @Test func renamesAnItemWithItsValueAndDocument() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      try store.add(name, value: value, document: document)
      let newName = try ItemName("corp/web/TOKEN")
      try store.rename(name, to: newName)
      let reopened = try testStore.open()
      #expect(try reopened.value(of: newName) == value)
      #expect(try reopened.item(newName).document == document)
      #expect(throws: KeystowError.notFound(name)) { try reopened.item(name) }
    }
  }

  @Test func refusesToRenameOntoATakenNameOrFromAMissingOne() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      let taken = try ItemName("taken")
      try store.add(name, value: value, document: document)
      try store.add(taken, value: value, document: document)
      #expect(throws: KeystowError.alreadyExists(taken)) { try store.rename(name, to: taken) }
      let missing = try ItemName("missing")
      #expect(throws: KeystowError.notFound(missing)) { try store.rename(missing, to: try ItemName("elsewhere")) }
      #expect(try store.items().map(\.name) == [name, taken])
    }
  }

  @Test func refusesToChangeOrRenameAnItemItCannotReadButRemovesIt() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      try store.add(name, value: value, document: document)
      let later = try ItemName("acme/later")
      try testStore.addItemOfALaterFormat(later.rawValue)
      expectExitCode(7) { try store.update(later, value: value) }
      expectExitCode(7) { try store.update(later, document: document) }
      expectExitCode(7) { try store.rename(later, to: try ItemName("acme/renamed")) }
      try store.remove(later)
      #expect(try store.items().map(\.name) == [name])
    }
  }

  @Test func removesAnItem() throws {
    try withTestStore { testStore in
      let store = try testStore.open()
      try store.add(name, value: value, document: document)
      try store.remove(name)
      #expect(try testStore.open().items().isEmpty)
      #expect(throws: KeystowError.notFound(name)) { try store.remove(name) }
    }
  }
}
