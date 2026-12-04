import XCTest
@testable import Tower

/// Pharos Pro (iOS) imports Clash.Meta YAML. It publishes no protocol or DNS
/// reference, so Tower writes only what its App Store description and
/// TestFlight notes name, and hands the profile over as a file because the
/// only announced URL Scheme installs modules, not profiles.
final class PharosTests: XCTestCase {
    private let parser = SubscriptionParser()
    private let uuid = "11111111-2222-3333-4444-555555555555"

    private func generate(_ lines: [String]) throws -> GeneratedConfiguration {
        let nodes = try lines.map { try XCTUnwrap(parser.parseURI($0), $0) }
        return ConfigurationGenerator().generate(
            nodes: nodes,
            preset: RulePreset.builtIns[0],
            target: .pharos
        )
    }

    func testIsAClashYAMLTargetImportedThroughItsScheme() throws {
        XCTAssertEqual(ClientTarget.pharos.name, "Pharos Pro")
        XCTAssertTrue(ClientTarget.pharos.usesClashFormat)
        XCTAssertEqual(ClientTarget.pharos.fileExtension, "yaml")
        XCTAssertTrue(ClientTarget.pharos.supportsDirectConfigurationImport)
        XCTAssertTrue(ClientTarget.pharos.supportsEmbeddedRemoteSubscriptions)
        let url = try ClientImportURLBuilder.make(
            target: .pharos,
            configurationURL: URL(string: "http://127.0.0.1:1/t/config.yaml?a=1&b=2")!
        )
        XCTAssertEqual(
            url.absoluteString,
            "pharos://install-config?url=http%3A%2F%2F127.0.0.1%3A1%2Ft%2Fconfig.yaml%3Fa%3D1%26b%3D2"
        )
    }

    func testProtocolsFollowWhatPharosAnnounced() {
        for kind: ProxyKind in [.shadowsocks, .shadowsocksR, .vmess, .vless, .trojan, .hysteria, .hysteria2,
                                .tuic, .wireguard, .anytls, .socks5, .http, .ssh, .masque, .trustTunnel] {
            XCTAssertTrue(ClientTarget.pharos.supports(kind), kind.rawValue)
        }
        XCTAssertFalse(ClientTarget.pharos.supports(.snell))
        XCTAssertFalse(ClientTarget.pharos.supports(.unknown))
    }

    func testWritesMihomoProxiesAndSkipsSnell() throws {
        let result = try generate([
            "ss://YWVzLTI1Ni1nY206cGFzcw@198.51.100.1:8388#SS",
            "vless://\(uuid)@v.example.com:443?security=tls&sni=v.example.com&type=ws&path=%2Fws#VLESS-WS",
            "hysteria2://secret@h.example.com:443?sni=h.example.com#HY2",
            "日本 IEPL = snell, 203.0.113.9, 8388, psk=\"secret-key\", version=4"
        ])

        XCTAssertEqual(result.supportedNodeCount, 3, result.content)
        XCTAssertEqual(result.skippedNodeCount, 1)
        XCTAssertTrue(result.content.contains("proxies:"), result.content)
        XCTAssertTrue(result.content.contains("type: vless"), result.content)
        XCTAssertTrue(result.content.contains("type: hysteria2"), result.content)
        XCTAssertFalse(result.content.contains("203.0.113.9"), "Pharos 没有宣布支持 Snell")
    }

    func testSkipsMihomoOnlyVLESSExtensions() throws {
        // XHTTP runs through Pharos's own `type: xray` plugin, and VLESS
        // Encryption was only verified on mihomo, so neither is written.
        let xhttp = "vless://\(uuid)@x.example.com:443?security=tls&sni=x.example.com&type=xhttp&mode=auto&path=%2Fsplit#XHTTP"
        let result = try generate([xhttp])

        XCTAssertEqual(result.supportedNodeCount, 0, result.content)
        XCTAssertEqual(result.skippedNodeCount, 1)

        var encrypted = try XCTUnwrap(parser.parseURI(
            "vless://\(uuid)@e.example.com:443?security=tls&sni=e.example.com#ENC"
        ))
        encrypted.vlessEncryption = "mlkem768x25519plus.native.0rtt.secret"
        let encryptedResult = ConfigurationGenerator().generate(
            nodes: [encrypted], preset: RulePreset.builtIns[0], target: .pharos
        )
        XCTAssertEqual(encryptedResult.supportedNodeCount, 0, encryptedResult.content)
    }

    func testDoesNotUseUndocumentedMihomoDNSSuffixes() {
        XCTAssertFalse(ConfigurationGenerator.clashStrictDNSTargets.contains(.pharos))
        XCTAssertTrue(RoutingRuleCapabilities.mihomoTargets.contains(.pharos))
        XCTAssertNil(TailnetConfigurationWriter.flavor(for: .pharos))
    }

    func testDrawsPolicyGroupIcons() {
        XCTAssertTrue(PolicyGroupIconSupport.writesIcons.contains(.pharos))
        XCTAssertTrue(PolicyGroupIconSupport.drawsIcons.contains(.pharos))
    }

    func testHasItsOwnLANFormatAndUserAgentRoute() throws {
        XCTAssertEqual(LANSubscriptionFormat(target: .pharos), .pharos)
        XCTAssertEqual(LANSubscriptionFormat.pharos.generationTarget, .pharos)
        XCTAssertEqual(
            try LANSubscriptionTargetResolver.resolveFormat(explicitTarget: "pharos", userAgent: nil),
            .pharos
        )
        // Checked before the generic "clash" token so it never gets Clash Mi's dialect.
        XCTAssertEqual(
            try LANSubscriptionTargetResolver.resolveFormat(explicitTarget: nil, userAgent: "PharosPro/1.8.8 clash.meta"),
            .pharos
        )
        XCTAssertNotNil(UIImage(named: ClientTarget.pharos.appIconAssetName ?? ""))
    }

    func testShowsOnPhoneByDefaultButStaysHiddenOnMac() {
        XCTAssertTrue(ClientTargetOrder.defaultOrder.contains(.pharos))
        XCTAssertTrue(ClientPlatform.phone.defaultVisibleTargets.contains(.pharos))
        XCTAssertFalse(ClientPlatform.mac.defaultVisibleTargets.contains(.pharos))
    }
}
