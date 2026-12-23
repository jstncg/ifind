import CryptoKit
import Foundation
import Security

/// Our half of the key for updates (mac/updater.swift). It is made on one Mac, stays in the keychain there, and nothing ever shows it. macOS gives it only to this program, by its signature, and asks before any other one gets it.
/// Usage, through sign.sh: key make         makes it, once, and prints the public half: PUBLIC in build.sh
///                         key public       prints that half again
///                         key sign FILE    prints what the appcast needs for this file: sparkle:edSignature="…" length="…"
func end(_ why: String) -> Never { FileHandle.standardError.write(Data((why + "\n").utf8)); exit(1) }
let place: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "co.ryulabs.ifind.updates", kSecAttrAccount: "ed25519"]
func kept() -> Curve25519.Signing.PrivateKey? {
    #if IFIND_TESTS
    return try? .init(rawRepresentation: SHA256.hash(data: Data("made up, for update.sh".utf8))) // a test never touches a keychain
    #else
    var got: CFTypeRef?
    let said = SecItemCopyMatching(place.merging([kSecReturnData: true]) { $1 } as CFDictionary, &got)
    if said == errSecItemNotFound { return nil }
    guard said == errSecSuccess, let data = got as? Data, let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: data) else { end("macOS did not give the key: \(SecCopyErrorMessageString(said, nil) as String? ?? "\(said)")") }
    return key
    #endif
}
let words = Array(CommandLine.arguments.dropFirst())
switch (words.first, words.count) {
case ("make", 1):
    if kept() != nil { end("There is one already. A second one would lock out everybody who has the first in their iFind.") }
    let key = Curve25519.Signing.PrivateKey()
    let said = SecItemAdd(place.merging([kSecValueData: key.rawRepresentation, kSecAttrLabel: "iFind updates"]) { $1 } as CFDictionary, nil)
    guard said == errSecSuccess, kept()?.publicKey.rawRepresentation == key.publicKey.rawRepresentation else { end("The keychain did not take it: \(said)") }
    print(key.publicKey.rawRepresentation.base64EncodedString())
case ("public", 1):
    guard let key = kept() else { end("There is no key on this Mac.") }
    print(key.publicKey.rawRepresentation.base64EncodedString())
case ("sign", 2):
    guard let key = kept() else { end("There is no key on this Mac.") }
    guard let file = try? Data(contentsOf: URL(fileURLWithPath: words[1]), options: .mappedIfSafe), !file.isEmpty, let mark = try? key.signature(for: file), key.publicKey.isValidSignature(mark, for: file) else { end("This file cannot be signed.") }
    print("sparkle:edSignature=\"\(mark.base64EncodedString())\" length=\"\(file.count)\"")
default: end("key make | public | sign FILE")
}
