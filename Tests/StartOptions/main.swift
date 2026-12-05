// Standalone regression tests: real protocol extension + real WireGuard parser.
// Keychain is mocked so no user credentials or VPN configuration are touched.
import Foundation
import NetworkExtension

private var messages: [String] = []
enum TestLogLevel { case info, error }
func wg_log(_ level: TestLogLevel, message: String) { messages.append(message) }
func wg_log(_ level: TestLogLevel, staticMessage: StaticString) { messages.append(String(describing: staticMessage)) }

enum Keychain {
    static var reads = 0
    static var stored: String?
    static func openReference(called ref: Data) -> String? { reads += 1; return stored }
    static func makeReference(containing config: String, called name: String, previouslyReferencedBy old: Data? = nil) -> Data? { fatalError("Unexpected write") }
    static func deleteReference(called ref: Data) { fatalError("Unexpected delete") }
    static func verifyReference(called ref: Data) -> Bool { return stored != nil }
}

func check(_ condition: @autoclosure () -> Bool, _ description: String) {
    guard condition() else { fatalError("FAIL: \(description)") }
    print("PASS: \(description)")
}
let privateKey = PrivateKey()
let peer = PrivateKey().publicKey
let presharedKey = Data(repeating: 0x73, count: 32).base64EncodedString()
let text = """
[Interface]
PrivateKey = \(privateKey.base64Key)
Address = 10.99.19.2/32
DNS = 10.99.19.1
MTU = 1420

[Peer]
PublicKey = \(peer.base64Key)
PresharedKey = \(presharedKey)
AllowedIPs = 10.99.19.0/24
Endpoint = 127.0.0.1:51820
PersistentKeepalive = 25
"""
let expected = try TunnelConfiguration(fromWgQuickConfig: text)
let proto = NETunnelProviderProtocol()
proto.passwordReference = Data([1, 2, 3]) // deliberately not a real keychain reference
proto.providerConfiguration = ["UID": getuid()]
let input = expected.asWgQuickConfig()
let parsed = proto.asTunnelConfiguration(fromStartOptions: ["WgQuickConfig": input as NSString])
check(parsed?.asWgQuickConfig() == input, "start-options round-trip includes keys and network fields")
check(Keychain.reads == 0, "valid start-options bypass Keychain")
Keychain.stored = input
check(proto.asTunnelConfiguration(fromStartOptions: ["WgQuickConfig": "not a config" as NSString]) == nil, "malformed options fail closed")
check(proto.asTunnelConfiguration(fromStartOptions: ["WgQuickConfig": NSNumber(value: 123)]) == nil, "wrong-type options fail closed")
check(proto.asTunnelConfiguration(fromStartOptions: ["WgQuickConfig": "" as NSString]) == nil, "empty options fail closed")
check(Keychain.reads == 0, "invalid supplied options never fall back to saved credentials")
check(proto.asTunnelConfiguration(fromStartOptions: nil)?.asWgQuickConfig() == input && Keychain.reads == 1, "nil options retain legacy read path")
check(proto.asTunnelConfiguration(fromStartOptions: ["activationAttemptId": "test" as NSString]) != nil && Keychain.reads == 2, "old app options retain compatibility")
Keychain.stored = nil
check(proto.asTunnelConfiguration(fromStartOptions: nil) == nil && Keychain.reads == 3, "missing legacy credentials fail without a crash")
proto.providerConfiguration = ["UID": getuid(), "WgQuickConfig": input]
check(proto.asTunnelConfiguration(fromStartOptions: nil)?.asWgQuickConfig() == input, "existing legacy providerConfiguration fallback preserved")
check(!messages.joined().contains(privateKey.base64Key) && !messages.joined().contains(presharedKey) && !messages.joined().contains(input), "diagnostic messages omit configuration and secret values")
print("START_OPTIONS_TESTS_OK")
