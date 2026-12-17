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
    // The encoding of UTF-8, 4: the message takes an integer and returns one, as `prepareForNewContentsWithOptions:` does.
    #expect(
      messages.integer("héllo" as NSString, "lengthOfBytesUsingEncoding:", Int(String.Encoding.utf8.rawValue)) == 6)
  }

  @Test func sendsAMessageWithTwoObjectArguments() throws {
    let messages = try messages()
    let dictionary = NSMutableDictionary()
    let (key, value) = ("not-a-real-key" as NSString, "not-a-real-value" as NSString)
    // `setObject:forKey:` returns nothing, and the message that it is sent as returns a flag that is not read.
    _ = messages.flag(dictionary, "setObject:forKey:", value, key)
    #expect(dictionary.count == 1)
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
