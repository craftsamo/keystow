import Foundation
import KeystowTestSupport
import Security
import Testing

@testable import KeystowCore

/// `Protection`: what it seals to, what one approval opens, and what it refuses before a dialog. Every store lives
/// in a throwaway directory, the Mac's keys are keys of software, and no dialog is raised: `SoftwareMacKeys` counts
/// the ones that would be.
@Suite struct ProtectionTests {
  static let reason = "read 2 protected items"

  /// A store with a record of keys, as it is once the tier is set up: the keys of `mac`, and a recovery key.
  struct Tier {
    let testStore: TestStore
    let store: Store
    let keys = SoftwareMacKeys(mac: 1)
    let recovery = try! RecoveryKey()
    let record: ProtectionRecord

    init(_ testStore: TestStore) throws {
      self.testStore = testStore
      store = try testStore.open()
      record = ProtectionRecord(keys: try keys.make(), recovery: recovery.recipient)
      try store.setProtectionRecord(record)
    }

    var protection: Protection { Protection(store: store, keys: keys) }
    /// The tier as another Mac meets it: the same store, and keys of its own.
    func onAnotherMac() -> (protection: Protection, keys: SoftwareMacKeys) {
      let other = SoftwareMacKeys(mac: 2)
      return (Protection(store: store, keys: other), other)
    }
  }

  private func value(_ text: String) -> SecretValue { try! SecretValue(Array(text.utf8)) }
  private func name(_ text: String) -> ItemName { try! ItemName(text) }

  /// Two items sealed by `tier`, as a command hands them over.
  private func items(_ tier: Tier) throws -> [(name: ItemName, sealed: SealedValue)] {
    [
      (name("acme/KEY"), try tier.protection.seal(value("not-a-real-key"))),
      (name("acme/PHRASE"), try tier.protection.seal(value("not a real phrase"))),
    ]
  }

  @Test func sealsToTheStoresKeysAndItsRecoveryKeyAndAsksForNothing() throws {
    try withTestStore { testStore in
      let tier = try Tier(testStore)
      let sealed = try tier.protection.seal(value("not-a-real-key"))
      #expect(sealed.isSealed(to: try tier.keys.publicKeys(of: tier.record.keys)))
      #expect(try sealed.open(with: tier.recovery) == value("not-a-real-key"))
      #expect(tier.keys.reasons.isEmpty)
      // Sealing needs no Touch ID, so it goes on where none can be asked for.
      tier.keys.unavailable = .notInReach
      _ = try tier.protection.seal(value("not-a-real-key"))
    }
  }

  @Test func sealsNothingBeforeTheStoreHasARecoveryKey() throws {
    try withTestStore { testStore in
      let protection = Protection(store: try testStore.open(), keys: SoftwareMacKeys())
      #expect(throws: KeystowError.noRecoveryKey) { try protection.seal(value("not-a-real-key")) }
      #expect(try protection.standing() == .noRecord)
      // Nothing was made for the refusal: no store, and no record.
      #expect(!FileManager.default.fileExists(atPath: testStore.path))
    }
  }

  @Test func sealsNothingToKeysThatThisMacCannotUse() throws {
    try withTestStore { testStore in
      let tier = try Tier(testStore)
      let other = tier.onAnotherMac()
      #expect(throws: KeystowError.keysNotThisMacs) { try other.protection.seal(value("not-a-real-key")) }
      #expect(try other.protection.standing() == .keysNotThisMacs)
    }
  }

  @Test func saysHowThisMacStandsWithoutAskingForAnything() throws {
    try withTestStore { testStore in
      let tier = try Tier(testStore)
      #expect(try tier.protection.standing() == .ready(tier.record, try tier.keys.publicKeys(of: tier.record.keys)))
      // Whether Touch ID can be asked for is no part of how the keys stand.
      tier.keys.unavailable = .lockedOut
      #expect(try tier.protection.standing() == .ready(tier.record, try tier.keys.publicKeys(of: tier.record.keys)))
      #expect(tier.keys.reasons.isEmpty)
    }
  }

  @Test func opensEveryValueThatACommandNamesAfterOneDialog() throws {
    try withTestStore { testStore in
      let tier = try Tier(testStore)
      let opened = try tier.protection.open(try items(tier), reason: Self.reason)
      #expect(opened == [value("not-a-real-key"), value("not a real phrase")])
      #expect(tier.keys.reasons == [Self.reason])
    }
  }

  @Test func refusesBeforeADialogWhenTheStoreHasNoKeys() throws {
    try withTestStore { testStore in
      let tier = try Tier(testStore)
      let items = try items(tier)
      // The same items in a store with no record, as after a restore into an empty one.
      try withTestStore { emptyStore in
        let keys = SoftwareMacKeys()
        let protection = Protection(store: try emptyStore.open(), keys: keys)
        #expect(throws: KeystowError.noKeysForThisMac) { try protection.open(items, reason: Self.reason) }
        #expect(keys.reasons.isEmpty)
      }
    }
  }

  @Test func refusesBeforeADialogWhenTheKeysAreAnotherMacs() throws {
    try withTestStore { testStore in
      let tier = try Tier(testStore)
      let other = tier.onAnotherMac()
      #expect(throws: KeystowError.keysNotThisMacs) { try other.protection.open(try items(tier), reason: Self.reason) }
      #expect(other.keys.reasons.isEmpty)
      // That is said first, also where Touch ID cannot be asked for: recovery is the way on in either case.
      other.keys.unavailable = .noFinger
      #expect(throws: KeystowError.keysNotThisMacs) { try other.protection.open(try items(tier), reason: Self.reason) }
    }
  }

  @Test func refusesBeforeADialogAValueThatIsSealedToOtherKeys() throws {
    try withTestStore { testStore in
      let tier = try Tier(testStore)
      var items = try items(tier)
      // A value that the keys of an earlier record were sealed to, as an older backup holds one.
      let earlier = try tier.keys.publicKeys(of: try tier.keys.make())
      let foreign = name("acme/RESTORED")
      items.append(
        (foreign, try SealedValue.seal(value("not-a-real-key"), to: earlier, recovery: tier.recovery.recipient)))
      #expect(throws: KeystowError.sealedToOtherKeys(foreign)) { try tier.protection.open(items, reason: Self.reason) }
      #expect(tier.keys.reasons.isEmpty)
    }
  }

  @Test func refusesBeforeADialogWhenTouchIDCannotBeAskedFor() throws {
    try withTestStore { testStore in
      let tier = try Tier(testStore)
      for why in [TouchIDUnavailable.notInReach, .noFinger, .lockedOut, .other(code: -1)] {
        tier.keys.unavailable = why
        #expect(throws: KeystowError.touchIDUnavailable(why)) {
          try tier.protection.open(try items(tier), reason: Self.reason)
        }
      }
      #expect(tier.keys.reasons.isEmpty)
    }
  }

  @Test func opensNothingWhenTheDialogIsNotApproved() throws {
    try withTestStore { testStore in
      let tier = try Tier(testStore)
      for why in [NotApproved.cancelled, .unanswered, .takenAway, .noMatch] {
        tier.keys.answer = .notApproved(why)
        #expect(throws: KeystowError.notApproved(why)) {
          try tier.protection.open(try items(tier), reason: Self.reason)
        }
        #expect(KeystowError.notApproved(why).exitCode == 3)
      }
      #expect(tier.keys.reasons.count == 4)
    }
  }

  @Test func saysThatRecoveryIsTheWayOnWhenTheKeysRefuseAfterAnApproval() throws {
    try withTestStore { testStore in
      let tier = try Tier(testStore)
      tier.keys.refusesAfterApproval = true
      #expect(throws: KeystowError.keysRefused) { try tier.protection.open(try items(tier), reason: Self.reason) }
      #expect(tier.keys.reasons == [Self.reason])
    }
  }

  @Test func namesTheItemWhoseValueWasChangedAfterItWasSealed() throws {
    try withTestStore { testStore in
      let tier = try Tier(testStore)
      var items = try items(tier)
      // The last byte of the payload changed: the tag still names the keys, so only an open shows it.
      var file = try AgeArmor.decode(Array(items[1].sealed.text.utf8))
      file[file.count - 1] ^= 1
      items[1].sealed = try SealedValue(text: AgeArmor.encode(file))
      #expect(throws: KeystowError.sealedValueUnreadable(name("acme/PHRASE"))) {
        try tier.protection.open(items, reason: Self.reason)
      }
    }
  }

  @Test func readsTheSealedValueThatAnItemHolds() throws {
    try withTestStore { testStore in
      let tier = try Tier(testStore)
      let sealed = try tier.protection.seal(value("not-a-real-key"))
      let data = value(sealed.text)
      #expect(try Protection.sealedValue(of: name("acme/KEY"), in: data) == sealed)
      #expect(throws: KeystowError.sealedValueUnreadable(name("acme/KEY"))) {
        try Protection.sealedValue(of: name("acme/KEY"), in: value("not-a-real-key"))
      }
    }
  }

  @Test func listsAProtectedItemThatHoldsNoSealedValueWithNone() throws {
    try withTestStore { testStore in
      let tier = try Tier(testStore)
      let sealed = try tier.protection.seal(value("not-a-real-key"))
      let protected = ItemDocument(exposure: .protected)
      try tier.store.add(name("a"), value: value("not-a-real-key"), document: protected)
      try tier.store.add(name("b"), value: sealed.itemData, document: protected)
      try tier.store.add(name("c"), value: value("not-a-real-key"), document: protected)
      try tier.store.add(name("d"), value: value("not-a-real-key"), document: ItemDocument(exposure: .inject))
      // Bytes that no value can be, which only another program stores, are no sealed value either.
      let keychain = try #require(try tier.store.keychain())
      let written: [String: Any] = [kSecValueData as String: Data([0])]
      let query = tier.store.itemQuery(name("c"), keychain)
      #expect(SecItemUpdate(query as CFDictionary, written as CFDictionary) == errSecSuccess)

      let held = try tier.protection.heldByProtectedItems()
      #expect(held.map(\.name) == [name("a"), name("b"), name("c")])
      let values: [SealedValue?] = [nil, sealed, nil]
      #expect(held.map(\.sealed) == values)
      #expect(throws: KeystowError.sealedValueUnreadable(name("a"))) { try tier.protection.protectedItems() }
      try tier.store.remove(name("a"))
      #expect(throws: KeystowError.sealedValueUnreadable(name("c"))) { try tier.protection.protectedItems() }
      try tier.store.remove(name("c"))
      #expect(try tier.protection.protectedItems().map(\.sealed) == [sealed])
      #expect(tier.keys.reasons.isEmpty)
    }
  }

  @Test func saysWhichItemsThisMacsKeysMayStillOpenAndAsksForNothing() throws {
    try withTestStore { testStore in
      let tier = try Tier(testStore)
      let earlier = try tier.keys.publicKeys(of: try tier.keys.make())
      var items = try items(tier)
      let foreign = try SealedValue.seal(value("not-a-real-key"), to: earlier, recovery: tier.recovery.recipient)
      items.append((name("acme/RESTORED"), foreign))
      // Whether the keys work, or can be asked for, is no part of it.
      tier.keys.refusesAfterApproval = true
      tier.keys.unavailable = .lockedOut
      let own = try tier.protection.sealedToThisMacsKeys(among: items)
      #expect(own == [name("acme/KEY"), name("acme/PHRASE")])
      #expect(try tier.onAnotherMac().protection.sealedToThisMacsKeys(among: items) == [])
      try testStore.writeKeysRecord(Array(#"{"v":2}"#.utf8))
      #expect(try tier.protection.sealedToThisMacsKeys(among: items) == [])
      try withTestStore { emptyStore in
        let protection = Protection(store: try emptyStore.open(), keys: tier.keys)
        #expect(try protection.sealedToThisMacsKeys(among: items) == [])
      }
      #expect(tier.keys.reasons.isEmpty)
    }
  }

  @Test func givesTheDialogOfARecoveryTheItemOrHowManyThereAre() {
    #expect(Protection.reasonToRecover([name("acme/KEY")]) == "recover the protected item acme/KEY")
    let both = [name("acme/KEY"), name("acme/PHRASE")]
    #expect(Protection.reasonToRecover(both) == "recover 2 protected items")
  }

  @Test func givesADamagedValueTheExitCodeOfAKeyThatDoesNotOpenIt() {
    let error = KeystowError.sealedValueDamaged(name("acme/KEY"))
    #expect(error.exitCode == 11)
    #expect(
      error.message == "acme/KEY: what the item holds was changed after it was sealed, and no key opens it")
  }

  @Test func givesEachRefusalItsExitCodeAndNamesTheWayOn() {
    let item = name("acme/KEY")
    let refusals: [(KeystowError, String)] = [
      (.noRecoveryKey, "keystow rekey"), (.noKeysForThisMac, "keystow recover"), (.keysNotThisMacs, "keystow recover"),
      (.sealedToOtherKeys(item), "keystow recover"), (.keysRefused, "keystow recover"),
      (.touchIDUnavailable(.noFinger), "no finger is enrolled"), (.sealedValueUnreadable(item), "acme/KEY"),
    ]
    for (error, words) in refusals {
      #expect(error.exitCode == 7, "\(error)")
      #expect(error.message.contains(words), "\(error)")
    }
    #expect(KeystowError.notApproved(.unanswered).message.contains("60 seconds"))
    #expect(KeystowError.notApproved(.takenAway).message.contains("locked screen"))
  }
}
