// Links Security alone, without Foundation: the least a program that reads the Keychain loads.
// The call sits behind a condition that is false when the program is timed, so no keychain is touched.
import Security

if CommandLine.arguments.count > 5 {
  var result: CFTypeRef?
  _ = SecItemCopyMatching(CFDictionaryCreate(nil, nil, nil, 0, nil, nil), &result)
}
print("hi")
