import Foundation
import Testing

@testable import KeystowCLI

/// The messages that the clipboard sends, tried on Foundation's own classes, which write to no pasteboard.
@Suite struct ObjectiveCMessagesTests {
  private func messages() throws -> ObjectiveCMessages {
    try #require(ObjectiveCMessages())
  }

  @Test func sendsEachKindOfMessageThatTheClipboardSends() throws {
    let messages = try messages()
    let list = ["not-a-real-first", "not-a-real-second"] as NSArray
    #expect(messages.integer(list, "count") == 2)
    #expect(messages.object(list, "firstObject") as? String == "not-a-real-first")
    #expect(messages.flag(list, "containsObject:", "not-a-real-second" as NSString))
    #expect(!messages.flag(list, "containsObject:", "another" as NSString))
    // The encoding of UTF-8, 4, is an `NSUInteger`: the message takes one and returns one, as
    // `prepareForNewContentsWithOptions:` does with its options.
    #expect(messages.integer("héllo" as NSString, "lengthOfBytesUsingEncoding:", String.Encoding.utf8.rawValue) == 6)
  }

  /// A class with the one shape that Foundation has no selector for: a BOOL that two objects are asked for, which is
  /// whether they are the same object.
  private final class Probe: NSObject {
    @objc(isFirst:theSameAsSecond:) func isFirst(_ first: AnyObject, theSameAs second: AnyObject) -> Bool {
      first === second
    }
  }

  @Test func sendsAMessageWithTwoObjectArgumentsThatReturnsAFlag() throws {
    let messages = try messages()
    let probe = Probe()
    let (first, second) = (NSObject(), NSObject())
    #expect(messages.flag(probe, "isFirst:theSameAsSecond:", first, first))
    #expect(!messages.flag(probe, "isFirst:theSameAsSecond:", first, second))
  }

  @Test func makesAnObjectThatIsFreedWhenSwiftLetsGoOfIt() throws {
    let messages = try messages()
    weak var made: AnyObject?
    try autoreleasepool {
      let object = try #require(messages.make("NSObject"))
      made = object
      #expect(made != nil)
    }
    #expect(made == nil, "the object was left with a reference that nothing releases")
  }

  @Test func makesNothingOfAClassThatDoesNotExist() throws {
    #expect(try messages().make("NoSuchClassOfKeystow") == nil)
  }
}
