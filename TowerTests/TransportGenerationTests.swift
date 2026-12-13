import XCTest
@testable import Tower

/// Transport parameters are load-bearing. A client that cannot express one
/// must skip the node instead of importing a profile that can never connect.
final class TransportGenerationTests: XCTestCase {
    private let parser = SubscriptionParser()
    private let generator = ConfigurationGenerator()
    private let uuid = "b831381d-6324-4d53-ad4f-8cda48b30811"

    /// XHTTP `extra` (headers, padding, XMUX, split download) cannot be kept,
    /// so such nodes are rejected; an empty `extra` is harmless.
    func testXHTTPWithExtraSettingsIsRejected() throws {
        let base = "vless://\(uuid)@x.example.com:443?security=tls&sni=x.example.com&type=xhttp&mode=auto&path=%2Fsplit"
        XCTAssertNotNil(parser.parseURI(base + "#plain"))
        XCTAssertNotNil(parser.parseURI(base + "&extra=%7B%7D#empty"))
        let extra = "{\"xmux\":{\"maxConcurrency\":\"16-32\"}}".addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        XCTAssertNil(parser.parseURI(base + "&extra=\(extra)#xmux"))

        let yaml = """
        proxies:
          - name: plain
            type: vless
            server: x.example.com
            port: 443
            uuid: \(uuid)
            tls: true
            network: xhttp
            xhttp-opts:
              path: /split
              mode: auto
              headers:
                Host: x.example.com
          - name: download
            type: vless
            server: x.example.com
            port: 443
            uuid: \(uuid)
            tls: true
            network: xhttp
            xhttp-opts:
              path: /split
              download-settings:
                path: /down
        """
        let result = parser.parse(data: Data(yaml.utf8))
        XCTAssertEqual(result.nodes.map(\.name), ["plain"])
        XCTAssertEqual(result.nodes.first?.transportMode, "auto")
    }

    func testVLESSGRPCURIKeepsServiceNameAndAuthority() throws {
        let uri = "vless://\(uuid)@grpc.example.com:443?security=tls&type=grpc"
            + "&serviceName=tower.Telemetry&authority=edge.example.com#GRPC"

        let node = try XCTUnwrap(parser.parseURI(uri))

        XCTAssertEqual(node.transport, "grpc")
        XCTAssertEqual(node.path, "tower.Telemetry")
        XCTAssertEqual(node.hostHeader, "edge.example.com")
    }

    func testClashWritesEachSupportedTransportShape() {
        let grpc = generate(.clash, transport: "grpc", path: "tower.Telemetry")
        XCTAssertTrue(grpc.content.contains("network: \"grpc\""), grpc.content)
        XCTAssertTrue(grpc.content.contains("grpc-opts:"), grpc.content)
        XCTAssertTrue(grpc.content.contains("grpc-service-name: \"tower.Telemetry\""), grpc.content)

        let h2 = generate(.clash, transport: "h2", path: "/h2", host: "edge.example.com")
        XCTAssertTrue(h2.content.contains("h2-opts:"), h2.content)
        XCTAssertTrue(h2.content.contains("host: [\"edge.example.com\"]"), h2.content)

        let upgrade = generate(.clashApple, transport: "httpupgrade", path: "/up", host: "edge.example.com")
        XCTAssertTrue(upgrade.content.contains("network: \"ws\""), upgrade.content)
        XCTAssertTrue(upgrade.content.contains("v2ray-http-upgrade: true"), upgrade.content)

        let xhttp = generate(.clashApple, transport: "xhttp", path: "/split", host: "edge.example.com")
        XCTAssertTrue(xhttp.content.contains("xhttp-opts:"), xhttp.content)
    }

    func testUnsupportedGRPCIsSkippedInsteadOfDegradedToTCP() {
        let quanX = generate(.quanx, transport: "grpc", path: "tower.Telemetry")
        XCTAssertEqual(quanX.supportedNodeCount, 0, "Quantumult X 不应降级 gRPC")
        XCTAssertEqual(quanX.skippedNodeCount, 1)
        // Surge 6 writes VLESS gRPC + TLS as `grpc=true`, never plain TCP.
        let surge = generate(.surge, transport: "grpc", path: "tower.Telemetry")
        XCTAssertEqual(surge.supportedNodeCount, 1)
        XCTAssertTrue(surge.content.contains("grpc=true, grpc-service-name=tower.Telemetry"), surge.content)

        for target in [ClientTarget.clash, .clashMi, .karing, .shadowrocket, .hiddify, .egern, .singBox, .loon] {
            let result = generate(target, transport: "grpc", path: "tower.Telemetry")
            XCTAssertEqual(result.supportedNodeCount, 1, "\(target.name) 应保留 gRPC")
        }
    }

    /// Loon 3.5.4 gRPC, nsloon.app/docs/Node/#grpc.
    func testLoonWritesGRPCServiceNameAndAuthority() throws {
        let vless = try loonLine(ProxyNode(
            kind: .vless, name: "VLESS gRPC", server: "1.2.3.4", port: 443, uuid: uuid,
            transport: "grpc", tls: true, sni: "edge.example.com",
            hostHeader: "authority.example.com", path: "/edge/Bridge|BridgeMulti",
            rawURI: "vless://grpc"
        ))
        XCTAssertTrue(vless.contains("transport=grpc"), vless)
        XCTAssertTrue(vless.contains("grpc-service-name=\"/edge/Bridge|BridgeMulti\""), vless)
        XCTAssertTrue(vless.contains("host=authority.example.com"), vless)
        XCTAssertTrue(vless.contains("over-tls=true"), vless)
        XCTAssertFalse(vless.contains("path="), vless)

        // h2c VMess: Loon needs over-tls=false spelled out.
        let vmess = try loonLine(ProxyNode(
            kind: .vmess, name: "VMess gRPC", server: "1.2.3.4", port: 8080, cipher: "auto", uuid: uuid,
            transport: "grpc", tls: false, path: "vmess-grpc", alterID: 0,
            rawURI: "vmess://grpc"
        ))
        XCTAssertTrue(vmess.contains("transport=grpc"), vmess)
        XCTAssertTrue(vmess.contains("grpc-service-name=\"vmess-grpc\""), vmess)
        XCTAssertTrue(vmess.contains("over-tls=false"), vmess)

        let trojan = try loonLine(ProxyNode(
            kind: .trojan, name: "Trojan gRPC", server: "1.2.3.4", port: 443,
            password: "secret", transport: "grpc", tls: true, sni: "edge.example.com",
            path: "trojan-grpc", alpn: "h2,http/1.1", rawURI: "trojan://grpc"
        ))
        XCTAssertTrue(trojan.contains("transport=grpc"), trojan)
        XCTAssertTrue(trojan.contains("grpc-service-name=\"trojan-grpc\""), trojan)
        XCTAssertFalse(trojan.contains("path="), trojan)
        XCTAssertFalse(trojan.contains("alpn="), "gRPC 只认单值 h2：\(trojan)")
        XCTAssertFalse(trojan.contains("over-tls=false"), trojan)
    }

    /// Trojan is always TLS in Tower, so a plaintext link must not import as
    /// a TLS node that can never connect.
    func testPlaintextTrojanLinkIsRejected() throws {
        let base = "trojan://secret@1.2.3.4:24132?type=grpc&serviceName=trojan-grpc"
        XCTAssertNil(parser.parseURI(base + "&security=none#h2c"))
        XCTAssertNil(parser.parseURI(base + "&security=NONE#h2c-upper"))
        XCTAssertTrue(try XCTUnwrap(parser.parseURI(base + "&security=tls&sni=edge.example.com#tls")).tls)
        XCTAssertTrue(try XCTUnwrap(parser.parseURI(base + "#implicit")).tls)

        let result = parser.parse(data: Data((base + "&security=none#h2c\n" + base + "&security=tls#tls").utf8))
        XCTAssertEqual(result.nodes.map(\.name), ["tls"])
        XCTAssertEqual(result.rejectedLineCount, 1)
    }

    /// Older builds stored TLS Trojan nodes with `tls: false`; Loon must keep
    /// writing them as TLS rather than `over-tls=false`.
    func testLoonStoredTrojanGRPCWithoutTLSFlagStaysTLS() throws {
        let line = try loonLine(ProxyNode(
            kind: .trojan, name: "Stored Trojan gRPC", server: "1.2.3.4", port: 443,
            password: "secret", transport: "grpc", tls: false, sni: "edge.example.com",
            path: "trojan-grpc", rawURI: "trojan://stored-grpc"
        ))
        XCTAssertTrue(line.contains("transport=grpc"), line)
        XCTAssertFalse(line.contains("over-tls=false"), line)
    }

    func testLoonGRPCKeepsRealityAndSkipsVision() throws {
        let reality = try loonLine(ProxyNode(
            kind: .vless, name: "REALITY gRPC", server: "1.2.3.4", port: 443, uuid: uuid,
            transport: "grpc", tls: true, sni: "www.example.com", path: "grpc",
            realityPublicKey: "pbk", realityShortID: "ab", rawURI: "vless://reality-grpc"
        ))
        XCTAssertTrue(reality.contains("transport=grpc"), reality)
        XCTAssertTrue(reality.contains("public-key=\"pbk\""), reality)
        XCTAssertTrue(reality.contains("over-tls=true"), reality)
        XCTAssertTrue(reality.contains("sni=www.example.com"), reality)

        // Vision over gRPC needs VLESS Encryption in Loon.
        let vision = ProxyNode(
            kind: .vless, name: "Vision gRPC", server: "1.2.3.4", port: 443, uuid: uuid,
            transport: "grpc", tls: true, sni: "www.example.com", path: "grpc",
            flow: "xtls-rprx-vision", rawURI: "vless://vision-grpc"
        )
        let result = generator.generate(nodes: [vision], preset: RulePreset.builtIns[0], target: .loon)
        XCTAssertEqual(result.supportedNodeCount, 0)
        XCTAssertEqual(result.skippedNodeCount, 1)
    }

    /// Loon 3.5.4 (1017) Snell, nsloon.app/docs/Node.
    func testLoonWritesSnellV4AndV5Only() throws {
        let v5 = try loonLine(ProxyNode(
            kind: .snell, name: "Snell v5", server: "1.2.3.4", port: 8443, password: "psk",
            obfs: "http", obfsParam: "bing.com", version: 5, rawURI: "snell://v5"
        ))
        XCTAssertTrue(v5.hasPrefix("Snell v5 = Snell,1.2.3.4,8443,\"psk\",version=5"), v5)
        XCTAssertTrue(v5.contains("obfs-name=http,obfs-host=bing.com"), v5)
        XCTAssertTrue(v5.contains("udp=true"), v5)

        let v4 = try loonLine(ProxyNode(
            kind: .snell, name: "Snell v4", server: "1.2.3.4", port: 8443, password: "psk",
            version: 4, rawURI: "snell://v4"
        ))
        XCTAssertFalse(v4.contains("obfs"), v4)

        let skipped: [ProxyNode] = [
            ProxyNode(kind: .snell, name: "v3", server: "1.2.3.4", port: 1, password: "psk", version: 3, rawURI: "snell://3"),
            ProxyNode(kind: .snell, name: "v6", server: "1.2.3.4", port: 1, password: "psk", version: 6, rawURI: "snell://6"),
            ProxyNode(kind: .snell, name: "none", server: "1.2.3.4", port: 1, password: "psk", rawURI: "snell://nil"),
            ProxyNode(kind: .snell, name: "tls", server: "1.2.3.4", port: 1, password: "psk", obfs: "tls", version: 4, rawURI: "snell://tls")
        ]
        let result = generator.generate(nodes: skipped, preset: RulePreset.builtIns[0], target: .loon)
        XCTAssertEqual(result.supportedNodeCount, 0, result.content)
        XCTAssertEqual(result.skippedNodeCount, skipped.count)
    }

    func testLoonWritesHysteria2Gecko() throws {
        let gecko = try loonLine(ProxyNode(
            kind: .hysteria2, name: "Gecko", server: "1.2.3.4", port: 443, password: "auth",
            sni: "edge.example.com", obfs: "gecko", obfsParam: "obfs-secret", rawURI: "hysteria2://gecko"
        ))
        XCTAssertTrue(gecko.contains("gecko-password=obfs-secret"), gecko)
        XCTAssertFalse(gecko.contains("salamander-password"), gecko)

        let salamander = try loonLine(ProxyNode(
            kind: .hysteria2, name: "Salamander", server: "1.2.3.4", port: 443, password: "auth",
            obfs: "salamander", obfsParam: "obfs-secret", rawURI: "hysteria2://salamander"
        ))
        XCTAssertTrue(salamander.contains("salamander-password=obfs-secret"), salamander)

        let unknown = ProxyNode(
            kind: .hysteria2, name: "Other", server: "1.2.3.4", port: 443, password: "auth",
            obfs: "other", obfsParam: "obfs-secret", rawURI: "hysteria2://other"
        )
        XCTAssertEqual(generator.generate(nodes: [unknown], preset: RulePreset.builtIns[0], target: .loon).supportedNodeCount, 0)
    }

    func testLoonWritesVLESSXHTTP() throws {
        let line = try loonLine(ProxyNode(
            kind: .vless, name: "XHTTP", server: "1.2.3.4", port: 443, uuid: uuid,
            transport: "xhttp", transportMode: "packet-up", tls: true, sni: "edge.example.com",
            hostHeader: "cdn.example.com", path: "/split", rawURI: "vless://xhttp"
        ))
        XCTAssertTrue(line.contains("transport=xhttp"), line)
        XCTAssertTrue(line.contains("path=/split"), line)
        XCTAssertTrue(line.contains("host=cdn.example.com"), line)
        XCTAssertTrue(line.contains("xhttp-mode=packet-up"), line)
        XCTAssertTrue(line.contains("over-tls=true"), line)

        let auto = try loonLine(ProxyNode(
            kind: .vless, name: "XHTTP auto", server: "1.2.3.4", port: 443, uuid: uuid,
            transport: "xhttp", transportMode: "auto", tls: true, path: "/split", rawURI: "vless://xhttp-auto"
        ))
        XCTAssertFalse(auto.contains("xhttp-mode"), auto)

        // Vision over XHTTP needs Encryption; VMess has no XHTTP in Loon.
        let skipped = [
            ProxyNode(kind: .vless, name: "Vision", server: "1.2.3.4", port: 443, uuid: uuid,
                      transport: "xhttp", tls: true, path: "/x", flow: "xtls-rprx-vision", rawURI: "vless://v"),
            ProxyNode(kind: .vmess, name: "VMess", server: "1.2.3.4", port: 443, uuid: uuid,
                      transport: "xhttp", tls: true, path: "/x", rawURI: "vmess://x")
        ]
        XCTAssertEqual(generator.generate(nodes: skipped, preset: RulePreset.builtIns[0], target: .loon).supportedNodeCount, 0)
    }

    func testLoonSplitsVLESSEncryption() throws {
        let key1 = "E_nxfdeMZDRUt9yIBNLlGuF9nP6bR35EZb_11Hvv7ys"
        let key2 = "AbCdEfGhIjKlMnOpQrStUvWxYz0123456789-_AbCd"
        let parsed = try XCTUnwrap(ConfigurationGenerator.loonVLESSEncryption(
            "mlkem768x25519plus.xorpub.1rtt.100-111-1111.75-0-111.\(key1).\(key2)"
        ))
        XCTAssertEqual(parsed.mode, "xorpub")
        XCTAssertEqual(parsed.rtt, "1rtt")
        XCTAssertEqual(parsed.padding, ["100-111-1111", "75-0-111"])
        XCTAssertEqual(parsed.publicKeys, [key1, key2])
        XCTAssertNil(ConfigurationGenerator.loonVLESSEncryption("mlkem768x25519plus.native.0rtt.100-111-1111"))
        XCTAssertNil(ConfigurationGenerator.loonVLESSEncryption("other.native.0rtt.\(key1)"))

        let line = try loonLine(ProxyNode(
            kind: .vless, name: "Encrypted", server: "1.2.3.4", port: 443, uuid: uuid,
            transport: "grpc", tls: true, sni: "edge.example.com", path: "grpc",
            flow: "xtls-rprx-vision", rawURI: "vless://enc",
            vlessEncryption: "mlkem768x25519plus.native.0rtt.\(key1)"
        ))
        XCTAssertTrue(line.contains("encryption-mode=native,encryption-rtt=0rtt,encryption-public-keys=\(key1)"), line)
        XCTAssertFalse(line.contains("encryption-padding"), line)
        XCTAssertTrue(line.contains("flow=xtls-rprx-vision"), "Encryption 打开后 Vision over gRPC 可以写：\(line)")
    }

    private func loonLine(_ node: ProxyNode) throws -> String {
        let result = generator.generate(nodes: [node], preset: RulePreset.builtIns[0], target: .loon)
        XCTAssertEqual(result.supportedNodeCount, 1, result.content)
        return try XCTUnwrap(result.content.split(separator: "\n").map(String.init).first { $0.hasPrefix("\(node.name) = ") })
    }

    func testXHTTPIsOnlyWrittenWhereTheClientCanExpressIt() {
        // Egern from 2.22.0 (`transport.xhttp`, see Egern222ExportTests).
        for target in [ClientTarget.clashApple, .clashMi, .karing, .shadowrocket, .loon, .egern] {
            XCTAssertEqual(generate(target, transport: "xhttp", path: "/split").supportedNodeCount, 1)
        }
        for target in [ClientTarget.clash, .quanx, .hiddify, .singBox] {
            let result = generate(target, transport: "xhttp", path: "/split")
            XCTAssertEqual(result.supportedNodeCount, 0, "\(target.name) 不应吞掉 XHTTP 参数")
            XCTAssertEqual(result.skippedNodeCount, 1)
        }
        // Surge iOS 6.0 / Mac 6.12 write `xhttp=true`.
        let surge = generate(.surge, transport: "xhttp", path: "/split")
        XCTAssertEqual(surge.supportedNodeCount, 1)
        XCTAssertTrue(surge.content.contains("xhttp=true, xhttp-path=/split"), surge.content)
    }

    func testShadowrocketWritesXHTTPAsStructuredTransport() {
        assertShadowrocketTransport(
            transport: "xhttp",
            fragments: ["network: \"xhttp\"", "xhttp-opts:", "path: \"/transport\""]
        )
    }

    func testShadowrocketWritesGRPCAsStructuredTransport() {
        assertShadowrocketTransport(
            transport: "grpc",
            fragments: ["network: \"grpc\"", "grpc-opts:", "grpc-service-name: \"transport\""]
        )
    }

    func testShadowrocketWritesH2AsStructuredTransport() {
        assertShadowrocketTransport(
            transport: "h2",
            fragments: ["network: \"h2\"", "h2-opts:", "path: \"/transport\""]
        )
    }

    func testShadowrocketWritesHTTPUpgradeAsStructuredTransport() {
        assertShadowrocketTransport(
            transport: "httpupgrade",
            fragments: ["network: \"ws\"", "ws-opts:", "v2ray-http-upgrade: true"]
        )
    }

    func testHiddifyWritesHTTPUpgradeTransport() {
        let result = generate(.hiddify, transport: "httpupgrade", path: "/up", host: "edge.example.com")
        XCTAssertEqual(result.supportedNodeCount, 1)
        XCTAssertTrue(result.content.contains("\"type\" : \"httpupgrade\""), result.content)
    }

    func testQuanXTrojanWebsocketKeepsItsWebsocketParameters() {
        let node = ProxyNode(
            kind: .trojan, name: "Trojan WS", server: "1.2.3.4", port: 443,
            password: "secret", transport: "ws", tls: true,
            sni: "edge.example.com", hostHeader: "edge.example.com", path: "/trojan",
            rawURI: "trojan://transport"
        )
        let result = generator.generate(nodes: [node], preset: RulePreset.builtIns[0], target: .quanx)
        XCTAssertEqual(result.supportedNodeCount, 1)
        XCTAssertTrue(result.content.contains("obfs=wss"), result.content)
        XCTAssertTrue(result.content.contains("obfs-uri=/trojan"), result.content)
    }

    func testShadowrocketTrojanWebsocketPluginExportsQuanXWSS() throws {
        let uri = "trojan://secret@1.2.3.4:443"
            + "?peer=tls.example.com"
            + "&plugin=obfs-local%3Bobfs%3Dwebsocket%3Bobfs-host%3Dcdn.example.com"
            + "%3Bobfs-uri%3D%2Fgateway#Trojan%20WS"
        let node = try XCTUnwrap(parser.parseURI(uri))

        XCTAssertEqual(node.transport, "ws")
        XCTAssertTrue(node.tls)
        XCTAssertEqual(node.sni, "tls.example.com")
        XCTAssertEqual(node.hostHeader, "cdn.example.com")
        XCTAssertEqual(node.path, "/gateway")

        let result = generator.generate(nodes: [node], preset: RulePreset.builtIns[0], target: .quanx)
        let line = try XCTUnwrap(result.content.split(separator: "\n").first { $0.hasPrefix("trojan=") })

        XCTAssertTrue(line.contains("obfs=wss"), String(line))
        XCTAssertTrue(line.contains("obfs-host=cdn.example.com"), String(line))
        XCTAssertTrue(line.contains("obfs-uri=/gateway"), String(line))
        XCTAssertFalse(line.contains("over-tls=true"), String(line))
        XCTAssertFalse(line.contains("tls-host="), String(line))
    }

    func testQuanXTrojanTCPUsesNativeTLSFields() throws {
        let node = ProxyNode(
            kind: .trojan, name: "Trojan TLS", server: "1.2.3.4", port: 443,
            password: "secret", tls: true, sni: "edge.example.com",
            rawURI: "trojan://transport"
        )

        let result = generator.generate(nodes: [node], preset: RulePreset.builtIns[0], target: .quanx)
        let line = try XCTUnwrap(result.content.split(separator: "\n").first { $0.hasPrefix("trojan=") })

        XCTAssertTrue(line.contains("over-tls=true"), String(line))
        XCTAssertTrue(line.contains("tls-host=edge.example.com"), String(line))
        XCTAssertFalse(line.contains("obfs=over-tls"), String(line))
        XCTAssertFalse(line.contains("obfs-host=edge.example.com"), String(line))
    }

    func testQuanXTrojanWebsocketIsSecureForPreviouslyStoredNodes() throws {
        let node = ProxyNode(
            kind: .trojan, name: "Stored Trojan WS", server: "1.2.3.4", port: 443,
            password: "secret", transport: "ws", tls: false,
            sni: "edge.example.com", hostHeader: "edge.example.com", path: "/trojan",
            rawURI: "trojan://stored"
        )

        let result = generator.generate(nodes: [node], preset: RulePreset.builtIns[0], target: .quanx)
        let line = try XCTUnwrap(result.content.split(separator: "\n").first { $0.hasPrefix("trojan=") })

        XCTAssertTrue(line.contains("obfs=wss"), String(line))
        XCTAssertTrue(line.contains("obfs-host=edge.example.com"), String(line))
        XCTAssertTrue(line.contains("obfs-uri=/trojan"), String(line))
        XCTAssertFalse(line.contains("obfs=ws,"), String(line))
    }

    func testShadowsocksV2RayWebsocketPluginIsParsedAndNotSilentlyFlattened() throws {
        let uri = "ss://YWVzLTI1Ni1nY206cGFzc3dvcmQ@1.2.3.4:8388"
            + "?plugin=v2ray-plugin%3Bmode%3Dwebsocket%3Bhost%3Dedge.example.com%3Bpath%3D%2Fss%3Btls#SS"

        let node = try XCTUnwrap(parser.parseURI(uri))
        XCTAssertEqual(node.transport, "ws")
        XCTAssertEqual(node.hostHeader, "edge.example.com")
        XCTAssertEqual(node.path, "/ss")
        XCTAssertTrue(node.tls)

        let clash = generator.generate(nodes: [node], preset: RulePreset.builtIns[0], target: .clash)
        XCTAssertTrue(clash.content.contains("plugin: v2ray-plugin"), clash.content)
    }

    private func generate(
        _ target: ClientTarget,
        transport: String,
        path: String? = nil,
        host: String? = nil
    ) -> GeneratedConfiguration {
        let node = ProxyNode(
            kind: .vless,
            name: "Transport",
            server: "1.2.3.4",
            port: 443,
            uuid: uuid,
            transport: transport,
            tls: true,
            sni: "edge.example.com",
            hostHeader: host,
            path: path,
            rawURI: "vless://transport"
        )
        return generator.generate(nodes: [node], preset: RulePreset.builtIns[0], target: target)
    }

    private func assertShadowrocketTransport(transport: String, fragments: [String]) {
        let result = generate(.shadowrocket, transport: transport, path: "/transport")
        XCTAssertEqual(result.supportedNodeCount, 1)
        for fragment in fragments {
            XCTAssertTrue(result.content.contains(fragment), "Shadowrocket \(transport) 缺少 \(fragment):\n\(result.content)")
        }
        XCTAssertFalse(result.content.contains("transport=\(transport)"), result.content)
    }
}
