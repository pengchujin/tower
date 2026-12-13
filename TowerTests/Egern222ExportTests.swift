import XCTest
@testable import Tower

/// Egern 2.22.0 (App Store 2026-12-11): XHTTP, HTTPUpgrade, VLESS Encryption
/// and Snell v6. Field names follow Egern's own Sub-Store producer (PR #690),
/// because egernapp.com does not document them yet.
final class Egern222ExportTests: XCTestCase {
    private let uuid = "11111111-1111-4111-8111-111111111111"
    private let encryption = "mlkem768x25519plus.native.0rtt.fixtureKey_-AbC"
    private let generator = ConfigurationGenerator()

    private func egern(_ nodes: [ProxyNode]) -> GeneratedConfiguration {
        generator.generate(nodes: nodes, preset: RulePreset.builtIns[0], target: .egern)
    }

    func testHTTPUpgradeForVMessVLESSAndTrojan() {
        let vmess = ProxyNode(kind: .vmess, name: "VMess HU", server: "example.com", port: 80,
            uuid: uuid, transport: "httpupgrade", hostHeader: "hu.example.com", path: "/up?ed=2048", rawURI: "")
        let vlessTLS = ProxyNode(kind: .vless, name: "VLESS HU", server: "example.com", port: 443,
            uuid: uuid, transport: "httpupgrade", tls: true, sni: "tls.example.com",
            hostHeader: "hu.example.com", path: "/up", certificateFingerprint: "aa:bb", rawURI: "")
        let trojan = ProxyNode(kind: .trojan, name: "Trojan HU", server: "example.com", port: 443,
            password: "fixture", transport: "httpupgrade", tls: true, sni: "tls.example.com",
            hostHeader: "hu.example.com", path: "/t", rawURI: "")
        let result = egern([vmess, vlessTLS, trojan])
        XCTAssertEqual(result.supportedNodeCount, 3)
        let content = result.content
        XCTAssertTrue(content.contains("      transport:\n        http_upgrade:\n          path: \"/up\"\n          headers:\n            Host: \"hu.example.com\""))
        XCTAssertTrue(content.contains("      transport:\n        http_upgrade_tls:\n          path: \"/up\""))
        XCTAssertTrue(content.contains("          sni: \"tls.example.com\"\n          skip_tls_verify: false\n          fingerprint_sha256: \"aa:bb\""))
        XCTAssertTrue(content.contains("      http_upgrade:\n        path: \"/t\"\n        headers:\n          Host: \"hu.example.com\""))
        XCTAssertFalse(content.contains("fast_open"))
    }

    func testHTTPUpgradeWithRealityIsSkipped() {
        let node = ProxyNode(kind: .vless, name: "Reality HU", server: "example.com", port: 443,
            uuid: uuid, transport: "httpupgrade", tls: true, sni: "www.example.com",
            realityPublicKey: "fixture", rawURI: "")
        XCTAssertEqual(egern([node]).skippedNodeCount, 1)
    }

    func testXHTTPWithTLSRealityAndPlainText() {
        let tls = ProxyNode(kind: .vless, name: "XHTTP TLS", server: "example.com", port: 443,
            uuid: uuid, transport: "xhttp", transportMode: "packet-up", tls: true, sni: "tls.example.com",
            hostHeader: "x.example.com", path: "/x", alpn: "h3", certificateFingerprint: "aa:bb", rawURI: "")
        let reality = ProxyNode(kind: .vless, name: "XHTTP Reality", server: "example.com", port: 443,
            uuid: uuid, transport: "xhttp", tls: true, sni: "www.example.com", path: "/r",
            realityPublicKey: "fixture", realityShortID: "1234", certificateFingerprint: "aa:bb", rawURI: "")
        let plain = ProxyNode(kind: .vmess, name: "XHTTP Plain", server: "example.com", port: 80,
            uuid: uuid, transport: "xhttp", transportMode: "stream-up", path: "/p", rawURI: "")
        let result = egern([tls, reality, plain])
        XCTAssertEqual(result.supportedNodeCount, 3)
        let content = result.content
        XCTAssertTrue(content.contains([
            "      transport:", "        xhttp:", "          path: \"/x\"", "          host: \"x.example.com\"",
            "          mode: \"packet-up\"", "          tls: true", "          sni: \"tls.example.com\"",
            "          alpn: \"h3\"", "          skip_tls_verify: false", "          fingerprint_sha256: \"aa:bb\"",
        ].joined(separator: "\n")))
        XCTAssertTrue(content.contains([
            "          path: \"/r\"", "          tls: true", "          sni: \"www.example.com\"",
            "          reality:", "            public_key: \"fixture\"", "            short_id: \"1234\"",
            "          skip_tls_verify: false",
        ].joined(separator: "\n")))
        // REALITY never takes the certificate fingerprint.
        XCTAssertEqual(content.components(separatedBy: "fingerprint_sha256").count, 2)
        // Egern runs only packet-up over HTTP/1.1, so plain stream-up goes h2c.
        XCTAssertTrue(content.contains("        path: \"/p\"\n          mode: \"stream-up\"\n          tls: false\n          alpn: \"h2\""))
    }

    func testXHTTPSkipsWhatEgernCannotRun() {
        let streamOverHTTP1 = ProxyNode(kind: .vless, name: "Stream H1", server: "example.com", port: 80,
            uuid: uuid, transport: "xhttp", transportMode: "stream-one", alpn: "http/1.1", rawURI: "")
        let unknownMode = ProxyNode(kind: .vless, name: "Odd Mode", server: "example.com", port: 443,
            uuid: uuid, transport: "xhttp", transportMode: "bogus", tls: true, rawURI: "")
        let visionWithoutEncryption = ProxyNode(kind: .vless, name: "Vision XHTTP", server: "example.com", port: 443,
            uuid: uuid, transport: "xhttp", tls: true, flow: "xtls-rprx-vision", rawURI: "")
        let result = egern([streamOverHTTP1, unknownMode, visionWithoutEncryption])
        XCTAssertEqual(result.supportedNodeCount, 0)
        XCTAssertEqual(result.skippedNodeCount, 3)
    }

    func testVLESSEncryptionCarriesVisionOnAnyTransport() {
        let node = ProxyNode(kind: .vless, name: "Encrypted", server: "example.com", port: 443,
            uuid: uuid, transport: "xhttp", tls: true, sni: "tls.example.com", flow: "xtls-rprx-vision",
            rawURI: "", vlessEncryption: encryption)
        let result = egern([node])
        XCTAssertEqual(result.supportedNodeCount, 1)
        XCTAssertTrue(result.content.contains("      flow: \"xtls-rprx-vision\"\n      encryption: \"\(encryption)\""))
        let malformed = ProxyNode(kind: .vless, name: "Malformed", server: "example.com", port: 443,
            uuid: uuid, tls: true, rawURI: "", vlessEncryption: "mlkem768x25519plus.native")
        XCTAssertEqual(egern([malformed]).skippedNodeCount, 1)
    }

    func testSnellV6WithoutObfsIsWritten() {
        let v6 = ProxyNode(kind: .snell, name: "Snell v6", server: "example.com", port: 443,
            password: "fixture-psk-123", version: 6, rawURI: "")
        let result = egern([v6])
        XCTAssertEqual(result.supportedNodeCount, 1)
        XCTAssertTrue(result.content.contains("      version: 6"))
        XCTAssertFalse(result.content.contains("      mode:"))
        let obfuscated = ProxyNode(kind: .snell, name: "Snell v6 obfs", server: "example.com", port: 443,
            password: "fixture-psk-123", obfs: "http", version: 6, rawURI: "")
        XCTAssertEqual(egern([obfuscated]).skippedNodeCount, 1)
    }
}
