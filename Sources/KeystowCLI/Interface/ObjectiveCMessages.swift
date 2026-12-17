import Foundation

/// Messages to Objective-C objects, sent through the runtime with no framework linked for them (decision 0008: "Why
/// AppKit when a value is copied"). `objc_msgSend` is one function that every message goes through, and each message
/// needs it called as a function of the type that the message has, so each type has a cast of its own, with nothing
/// that the compiler can check: a wrong type is a crash, which is why the messages that keystow sends are these few.
struct ObjectiveCMessages {
  /// The handle that `dlsym` takes to look in every image of the process: `RTLD_DEFAULT`, which Swift does not import
  /// as it is a macro for `(void *)-2`.
  private static var defaultImages: UnsafeMutableRawPointer? { UnsafeMutableRawPointer(bitPattern: -2) }

  /// `objc_msgSend`, found in the process.
  private let msgSend: UnsafeMutableRawPointer

  /// The messages, or `nil` when the runtime has no `objc_msgSend`.
  init?() {
    guard let found = dlsym(Self.defaultImages, "objc_msgSend") else { return nil }
    msgSend = found
  }

  /// A message with no argument that returns an object, as `generalPasteboard` does. Such a result belongs to the
  /// runtime's autorelease pool, and Swift keeps its own reference to it for as long as it uses it.
  func object(_ target: AnyObject, _ name: String) -> AnyObject? {
    typealias Call = @convention(c) (AnyObject, Selector) -> AnyObject?
    return unsafeBitCast(msgSend, to: Call.self)(target, sel_registerName(name))
  }

  /// A message with one object argument that returns an object, as `pasteboardWithName:` does.
  func object(_ target: AnyObject, _ name: String, _ argument: AnyObject) -> AnyObject? {
    typealias Call = @convention(c) (AnyObject, Selector, AnyObject) -> AnyObject?
    return unsafeBitCast(msgSend, to: Call.self)(target, sel_registerName(name), argument)
  }

  /// A message with no argument that returns an integer, as `changeCount` and `clearContents` do.
  func integer(_ target: AnyObject, _ name: String) -> Int {
    typealias Call = @convention(c) (AnyObject, Selector) -> Int
    return unsafeBitCast(msgSend, to: Call.self)(target, sel_registerName(name))
  }

  /// A message with one unsigned integer argument that returns an integer, as `prepareForNewContentsWithOptions:` does,
  /// whose options are an `NSUInteger` and whose result is the change count, an `NSInteger`.
  func integer(_ target: AnyObject, _ name: String, _ argument: UInt) -> Int {
    typealias Call = @convention(c) (AnyObject, Selector, UInt) -> Int
    return unsafeBitCast(msgSend, to: Call.self)(target, sel_registerName(name), argument)
  }

  /// A message with one object argument that returns a BOOL, as `writeObjects:` does.
  func flag(_ target: AnyObject, _ name: String, _ argument: AnyObject) -> Bool {
    typealias Call = @convention(c) (AnyObject, Selector, AnyObject) -> Bool
    return unsafeBitCast(msgSend, to: Call.self)(target, sel_registerName(name), argument)
  }

  /// A message with two object arguments that returns a BOOL, as `setString:forType:` and `setData:forType:` do.
  func flag(_ target: AnyObject, _ name: String, _ first: AnyObject, _ second: AnyObject) -> Bool {
    typealias Call = @convention(c) (AnyObject, Selector, AnyObject, AnyObject) -> Bool
    return unsafeBitCast(msgSend, to: Call.self)(target, sel_registerName(name), first, second)
  }

  /// A new instance of the class called `name`, made with `alloc` and `init`, or `nil` when there is no such class or
  /// `init` gives none. The caller owns the instance, and Swift releases it as it does any object, which frees what the
  /// instance holds.
  ///
  /// Both messages return an object that the caller owns. A result that is typed as an object would be retained once
  /// more by Swift, and that second reference would never be released: the instance, and the copy of a value that it
  /// holds, would live on. So the two messages go through raw pointers, and the one reference that `init` returns,
  /// which takes over what `alloc` returned, is handed to Swift with `takeRetainedValue()`.
  func make(_ name: String) -> AnyObject? {
    typealias Call = @convention(c) (UnsafeRawPointer, Selector) -> UnsafeMutableRawPointer?
    guard let type = NSClassFromString(name) else { return nil }
    let send = unsafeBitCast(msgSend, to: Call.self)
    guard let allocated = send(Unmanaged.passUnretained(type as AnyObject).toOpaque(), sel_registerName("alloc")),
      let initialized = send(allocated, sel_registerName("init"))
    else { return nil }
    return Unmanaged<AnyObject>.fromOpaque(initialized).takeRetainedValue()
  }
}
