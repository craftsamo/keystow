import Foundation
import Testing

/// What the built `keystow` links (decision 0008: "Why AppKit when a value is copied"): every launch of a wrapped
/// command loads each library that the executable links, and AppKit is for the clipboard alone, which loads it at the
/// first copy.
@Suite struct LinkedLibrariesTests {
  /// The tool that lists the libraries an executable links.
  private static let otool = "/usr/bin/otool"

  @Test func theExecutableLinksNoAppKit() throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: Self.otool)
    process.arguments = ["-L", BuiltKeystow.path]
    let output = Pipe()
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    try process.run()
    let listing = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    #expect(process.terminationStatus == 0)
    // The listing is not empty: it names libSystem, which every executable links.
    #expect(listing.contains("libSystem"))
    let lines = listing.split(separator: "\n").filter { $0.contains("AppKit") }
    #expect(lines.isEmpty, "the executable links AppKit")
  }
}
