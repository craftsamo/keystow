// Links AppKit and Foundation.
// The call sits behind a condition that is false when the program is timed, so the pasteboard is not touched.
import AppKit

if CommandLine.arguments.count > 5 {
  print(NSPasteboard.general.changeCount)
}
print("hi")
