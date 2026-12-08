// Links every framework keystow uses: Security, Foundation, CryptoKit and LocalAuthentication.
// This is what the shim loads when it is the same executable as the command-line interface.
// The calls sit behind a condition that is false when the program is timed, so no keychain is touched.
import CryptoKit
import Foundation
import LocalAuthentication
import Security

if CommandLine.arguments.count > 5 {
  var result: CFTypeRef?
  _ = SecItemCopyMatching([:] as CFDictionary, &result)
  print(SecureEnclave.isAvailable)
  print(LAContext().biometryType.rawValue)
}
print("hi")
