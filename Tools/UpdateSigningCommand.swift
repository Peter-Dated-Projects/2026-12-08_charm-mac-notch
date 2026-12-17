import CryptoKit
import Darwin
import Foundation

/// Entry point for `./frieren.sh update-key` and `publish`. The private key is read from standard input as base64,
/// so it never appears in a process list.
///   update-signing generate      prints a new private key
///   update-signing public        prints the public key that goes in Config/Info.plist
///   update-signing sign <file>   prints the file's signature
@main
struct UpdateSigningCommand {
    static func main() {
        let arguments = CommandLine.arguments.dropFirst()
        do {
            switch (arguments.first, arguments.count) {
            case ("generate", 1):
                print(Curve25519.Signing.PrivateKey().rawRepresentation.base64EncodedString())
            case ("public", 1):
                print(try readKey().publicKey.rawRepresentation.base64EncodedString())
            case ("sign", 2):
                let data = try Data(contentsOf: URL(fileURLWithPath: arguments.last!), options: .alwaysMapped)
                print(try readKey().signature(for: data).base64EncodedString())
            default:
                fail("usage: update-signing generate | public | sign <file>")
            }
        } catch {
            fail(error.localizedDescription)
        }
    }

    private static func readKey() throws -> Curve25519.Signing.PrivateKey {
        let text = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
        guard let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            fail("the private key on standard input isn't base64")
        }
        return try Curve25519.Signing.PrivateKey(rawRepresentation: raw)
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("update-signing: \(message)\n".utf8))
        exit(1)
    }
}
