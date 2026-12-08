// Links Security and Foundation.
// The call sits behind a condition that is false when the program is timed, so no keychain is touched.
import Foundation
import Security

if CommandLine.arguments.count > 5 {
  var result: CFTypeRef?
  _ = SecItemCopyMatching([:] as CFDictionary, &result)
}
print("hi")
