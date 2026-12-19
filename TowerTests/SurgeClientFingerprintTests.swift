import XCTest
@testable import Tower

/// Surge's `client-fingerprint` (manual.nssurge.com/policies/tls.html) is
/// marked iOS 6.1.0+ / Mac 6.13.0+. Surge Mac 6.13.0 shipped on Sparkle on
/// 2026-12-14 and Surge iOS 6.1.0 on the App Store on 2026-12-15, so both
/// Surge targets write it; Surfboard does not.
final class SurgeClientFingerprintTests: XCTestCase {
    private let parser = SubscriptionParser()
    private let preset = RulePreset.builtIns[0]
    private let uuid = "b831381d-6324-4d53-ad4f-8cda48b30811"

    private func vless(_ query: String, name: String) throws -> ProxyNode {
        try XCTUnwrap(parser.parseURI("vless://\(uuid)@edge.example.com:443?\(query)#\(name)"))
    }

    private func line(_ name: String, in content: String) -> String? {
        content.components(separatedBy: "\n").first { $0.hasPrefix("\(name) = ") }
    }

    func testMapping() {
        XCTAssertEqual(ConfigurationGenerator.surgeClientFingerprint("chrome"), "chromium-155")
        XCTAssertEqual(ConfigurationGenerator.surgeClientFingerprint(" Edge "), "chromium-155")
        XCTAssertEqual(ConfigurationGenerator.surgeClientFingerprint("qq"), "chromium-155")
        XCTAssertEqual(ConfigurationGenerator.surgeClientFingerprint("safari"), "apple-26")
        XCTAssertEqual(ConfigurationGenerator.surgeClientFingerprint("ios"), "apple-26")
        for other in ["firefox", "android", "random", "randomized", "", nil] as [String?] {
            XCTAssertNil(ConfigurationGenerator.surgeClientFingerprint(other), other ?? "nil")
        }
    }

    func testBothSurgeTargetsWriteIt() throws {
        let reality = try vless(
            "security=reality&flow=xtls-rprx-vision&pbk=dwrjY6KiAMPxKdlF7T4AWFXXBtsxeHCXtBQYeCOdZV4"
                + "&sid=01&sni=www.microsoft.com&fp=chrome",
            name: "V-REALITY"
        )
        let tls = try vless("security=tls&sni=edge.example.com&fp=safari", name: "V-TLS")
        let trojan = try XCTUnwrap(parser.parseURI("trojan://pw@t.example.com:443?sni=t.example.com&fp=chrome#T"))

        for target in [ClientTarget.surge, .surgeMac] {
            let content = ConfigurationGenerator().generate(nodes: [reality, tls, trojan], preset: preset, target: target).content
            XCTAssertEqual(
                line("V-REALITY", in: content),
                "V-REALITY = vless, edge.example.com, 443, username=\(uuid), flow=xtls-rprx-vision, sni=www.microsoft.com, "
                    + "reality-public-key=dwrjY6KiAMPxKdlF7T4AWFXXBtsxeHCXtBQYeCOdZV4, reality-short-id=01, "
                    + "client-fingerprint=chromium-155",
                target.rawValue
            )
            XCTAssertTrue(line("V-TLS", in: content)?.hasSuffix("client-fingerprint=apple-26") == true, target.rawValue)
            XCTAssertTrue(line("T", in: content)?.contains("client-fingerprint=chromium-155") == true, target.rawValue)
        }

        // Surfboard's manual has no such key, on either Surge target. (Shadowrocket's
        // preset is Clash YAML, which has always carried `client-fingerprint:`.)
        for target in [ClientTarget.surge, .surgeMac] {
            let surfboard = ConfigurationGenerator().generate(
                nodes: [reality, tls, trojan], preset: preset, target: target, surgeDialect: .surfboard
            ).content
            XCTAssertFalse(surfboard.contains("client-fingerprint"), target.rawValue)
        }
    }

    func testSchemeAndNodeSubscriptionPaths() throws {
        let tls = try vless("security=tls&sni=edge.example.com&fp=chrome", name: "V-TLS")
        let scheme = try XCTUnwrap(RuleSchemeRepository(bundle: .main).bundledSchemes().first)
        let schemeMac = ConfigurationGenerator().generate(nodes: [tls], scheme: scheme, target: .surgeMac).content
        XCTAssertTrue(line("V-TLS", in: schemeMac)?.contains("client-fingerprint=chromium-155") == true)
        let schemeIOS = ConfigurationGenerator().generate(nodes: [tls], scheme: scheme, target: .surge).content
        XCTAssertTrue(line("V-TLS", in: schemeIOS)?.contains("client-fingerprint=chromium-155") == true)

        let nodesMac = ConfigurationGenerator().generateNodeSubscription(nodes: [tls], target: .surgeMac).content
        XCTAssertTrue(line("V-TLS", in: nodesMac)?.contains("client-fingerprint=chromium-155") == true)
        let nodesIOS = ConfigurationGenerator().generateNodeSubscription(nodes: [tls], target: .surge).content
        XCTAssertTrue(line("V-TLS", in: nodesIOS)?.contains("client-fingerprint=chromium-155") == true)
    }

    /// QUIC protocols build their own ClientHello, plain-TCP nodes have no
    /// TLS, and an unmapped `fp` is left to Surge's default `auto`.
    func testSkippedWhereSurgeIgnoresIt() throws {
        let hy2 = try XCTUnwrap(parser.parseURI("hysteria2://pw@h.example.com:443?sni=h.example.com&fp=chrome#H"))
        let plainWS = try vless("type=ws&path=%2Fv&fp=chrome", name: "V-WS")
        let firefox = try vless("security=tls&sni=edge.example.com&fp=firefox", name: "V-FF")
        let noFP = try vless("security=tls&sni=edge.example.com", name: "V-NOFP")
        let mac = ConfigurationGenerator().generate(nodes: [hy2, plainWS, firefox, noFP], preset: preset, target: .surgeMac).content
        for name in ["H", "V-WS", "V-FF", "V-NOFP"] {
            let proxy = try XCTUnwrap(line(name, in: mac), name)
            XCTAssertFalse(proxy.contains("client-fingerprint"), name)
        }
    }
}
