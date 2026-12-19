import XCTest
@testable import Tower

/// TestFlight feedback on 1.0.34 (84), 2026-12-17: a VLESS link whose server
/// is `downloadcfpro.xn--ghq880n3na965a.com` was exported to Surge as
/// `downloadcfpro.高速下载.com`. `URLComponents.host` decodes Punycode; Surge
/// cannot parse a non-ASCII server, so the whole node line was dropped. The
/// server must stay in ASCII exactly as the link wrote it.
final class PunycodeHostTests: XCTestCase {
    private let parser = SubscriptionParser()
    private let uuid = "b831381d-6324-4d53-ad4f-8cda48b30811"
    private let punycodeHost = "downloadcfpro.xn--ghq880n3na965a.com"

    private func line(_ name: String, in content: String) -> String? {
        content.components(separatedBy: "\n").first { $0.hasPrefix("\(name) = ") }
    }

    func testVLESSKeepsPunycodeServerInSurgeExport() throws {
        let link = "vless://\(uuid)@\(punycodeHost):443?encryption=none&security=tls"
            + "&sni=sg1p1.xn--ghq880n3na965a.com&type=ws&host=sg1p1.xn--ghq880n3na965a.com&path=%2Fpq%2Fsg1#SG"
        let node = try XCTUnwrap(parser.parseURI(link))
        XCTAssertEqual(node.server, punycodeHost)
        XCTAssertEqual(node.sni, "sg1p1.xn--ghq880n3na965a.com")

        let content = ConfigurationGenerator().generate(nodes: [node], preset: RulePreset.builtIns[0], target: .surge).content
        let proxy = try XCTUnwrap(line("SG", in: content))
        XCTAssertTrue(proxy.hasPrefix("SG = vless, \(punycodeHost), 443, "), proxy)
        XCTAssertFalse(content.contains("高速下载"))
    }

    func testOtherShareLinkFormatsKeepPunycode() throws {
        let links = [
            "trojan://secret@\(punycodeHost):443?sni=\(punycodeHost)#T",
            "ss://YWVzLTI1Ni1nY206c2VjcmV0@\(punycodeHost):8388#SS",
            "hysteria2://secret@\(punycodeHost):443?sni=\(punycodeHost)#H",
            "socks5://\(punycodeHost):1080#S"
        ]
        for link in links {
            let node = try XCTUnwrap(parser.parseURI(link), link)
            XCTAssertEqual(node.server, punycodeHost, link)
        }
    }

    /// A Unicode or percent-encoded host is IDNA-encoded, so every client
    /// gets an ASCII server.
    func testUnicodeAndPercentEncodedHostsBecomePunycode() throws {
        let unicode = try XCTUnwrap(parser.parseURI("trojan://secret@高速下载.com:443#U"))
        XCTAssertEqual(unicode.server, "xn--ghq880n3na965a.com")
        let encoded = try XCTUnwrap(parser.parseURI("trojan://secret@%E9%AB%98%E9%80%9F%E4%B8%8B%E8%BD%BD.com:443#P"))
        XCTAssertEqual(encoded.server, "xn--ghq880n3na965a.com")
    }

    func testIPAddressesAreUnchanged() throws {
        let v4 = try XCTUnwrap(parser.parseURI("trojan://secret@203.0.113.9:443#V4"))
        XCTAssertEqual(v4.server, "203.0.113.9")
        let v6 = try XCTUnwrap(parser.parseURI("trojan://secret@[2001:db8::1]:443#V6"))
        XCTAssertEqual(v6.server, "2001:db8::1")
    }

    func testURLFormSNIKeepsPunycode() {
        XCTAssertEqual(ProxyNode.normalizedSNI("https://sg1p1.xn--ghq880n3na965a.com/"), "sg1p1.xn--ghq880n3na965a.com")
    }
}
