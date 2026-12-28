import XCTest
@testable import Tower

/// A VLESS node carrying `pbk` is a REALITY node. Dropping those parameters
/// leaves plain TLS aimed at a borrowed SNI — it looks right in every client
/// and never connects.
final class RealityTests: XCTestCase {
    private let generator = ConfigurationGenerator()
    private let preset = RulePreset.builtIns[0]
    private let parser = SubscriptionParser()

    private let link = """
    vless://b831381d-6324-4d53-ad4f-8cda48b30811@edge.example.com:11001?mode=multi\
    &security=reality&encryption=none&type=tcp&flow=xtls-rprx-vision\
    &pbk=TestPublicKeyAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA&sid=0123456789abcdef\
    &sni=k0g1h.example.com&servername=k0g1h.example.com&spx=/&fp=chrome#HK 01
    """

    private func node() throws -> ProxyNode {
        try XCTUnwrap(parser.parseURI(link))
    }

    // MARK: - Parsing

    func testRealityParametersSurviveParsing() throws {
        let node = try node()

        XCTAssertTrue(node.usesReality)
        XCTAssertEqual(node.realityPublicKey, "TestPublicKeyAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA")
        XCTAssertEqual(node.realityShortID, "0123456789abcdef")
        XCTAssertEqual(node.fingerprint, "chrome")
        XCTAssertEqual(node.flow, "xtls-rprx-vision")
        XCTAssertEqual(node.sni, "k0g1h.example.com")
    }

    func testShadowrocketStandardAuthorityRealityParametersSurviveParsing() throws {
        let node = try XCTUnwrap(parser.parseURI(
            "vless://b831381d-6324-4d53-ad4f-8cda48b30811@edge.example.com:443"
                + "?tls=1&peer=borrowed.example.com&udp=1&xtls=2"
                + "&pbk=ShadowrocketPublicKeyAAAAAAAAAAAAAAAAAAAAAA"
                + "&sid=a99a9799398f3a&fingerprint=chrome#Reality"
        ))

        XCTAssertTrue(node.tls)
        XCTAssertTrue(node.usesReality)
        XCTAssertEqual(node.realityPublicKey, "ShadowrocketPublicKeyAAAAAAAAAAAAAAAAAAAAAA")
        XCTAssertEqual(node.realityShortID, "a99a9799398f3a")
        XCTAssertEqual(node.fingerprint, "chrome")
        XCTAssertEqual(node.flow, "xtls-rprx-vision")
        XCTAssertEqual(node.sni, "borrowed.example.com")
    }

    func testPlainTLSNodeIsNotMistakenForReality() throws {
        let plain = try XCTUnwrap(parser.parseURI(
            "vless://id@edge.example.com:443?security=tls&type=tcp&sni=a.example.com#Plain"
        ))

        XCTAssertFalse(plain.usesReality)
        XCTAssertNil(plain.realityPublicKey)
    }

    // MARK: - Emission

    func testClashCarriesRealityOptions() throws {
        let content = generator.generate(nodes: [try node()], preset: preset, target: .clash).content

        XCTAssertTrue(content.contains("    reality-opts:"), content)
        XCTAssertTrue(content.contains("      public-key: \"TestPublicKeyAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA\""))
        XCTAssertTrue(content.contains("      short-id: \"0123456789abcdef\""))
        XCTAssertTrue(content.contains("    client-fingerprint: \"chrome\""))
        XCTAssertTrue(content.contains("    flow: \"xtls-rprx-vision\""))
    }

    /// Xray reads `fp` in any case and takes versioned uTLS names; mihomo knows
    /// only its own lowercase names and refuses REALITY without one.
    func testClashFamilyWritesFingerprintNamesMihomoKnows() throws {
        let reality = "vless://11111111-1111-1111-1111-111111111111@edge.example.com:443?security=reality&type=tcp"
            + "&sni=cover.example.com&pbk=TestPublicKeyAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA&sid=0123456789abcdef"
        let tls = "vless://11111111-1111-1111-1111-111111111111@edge.example.com:443?security=tls&type=tcp&sni=a.example.com"
        // fp, written for REALITY, written for plain TLS (nil: left out)
        let cases: [(String, String, String?)] = [
            ("Chrome", "chrome", "chrome"),
            ("HelloChrome_133", "chrome", "chrome"),
            ("hellosafari_26_3", "safari", "safari"),
            ("Hello360_Auto", "360", "360"),
            ("randomizednoalpn", "randomized", "randomized"),
            ("chrome120", "chrome120", "chrome120"),
            ("firefox", "firefox", "firefox"),
            ("hellogolang", "chrome", nil),
            ("unsafe", "chrome", nil),
            ("none", "chrome", nil),
            ("", "chrome", nil)
        ]
        let targets = ClientTarget.allCases.filter { $0.usesClashFormat || $0 == .shadowrocket }
        XCTAssertFalse(targets.isEmpty)
        for (fp, expectedReality, expectedTLS) in cases {
            let realityNode = try XCTUnwrap(parser.parseURI("\(reality)&fp=\(fp)#R"))
            let tlsNode = try XCTUnwrap(parser.parseURI("\(tls)&fp=\(fp)#T"))
            for target in targets {
                let first = generator.generate(nodes: [realityNode], preset: preset, target: target)
                if first.supportedNodeCount == 1 {
                    XCTAssertTrue(first.content.contains("    client-fingerprint: \"\(expectedReality)\"\n"), "\(target.name) \(fp)")
                }
                let second = generator.generate(nodes: [tlsNode], preset: preset, target: target).content
                if let expectedTLS {
                    XCTAssertTrue(second.contains("    client-fingerprint: \"\(expectedTLS)\"\n"), "\(target.name) \(fp)")
                } else {
                    XCTAssertFalse(second.contains("client-fingerprint"), "\(target.name) \(fp)")
                }
            }
        }
    }

    func testClashCarriesVisionFlowWithoutReality() throws {
        let plainVision = try XCTUnwrap(parser.parseURI(
            "vless://11111111-1111-1111-1111-111111111111@edge.example.com:443"
                + "?security=tls&type=tcp&sni=cover.example.com&flow=xtls-rprx-vision#Vision"
        ))

        XCTAssertFalse(plainVision.usesReality)
        let content = generator.generate(nodes: [plainVision], preset: preset, target: .shadowrocket).content
        XCTAssertTrue(content.contains("    flow: \"xtls-rprx-vision\""), content)
    }

    func testHiddifyNestsRealityUnderTLS() throws {
        let content = generator.generate(nodes: [try node()], preset: preset, target: .hiddify).content
        let config = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(content.utf8)) as? [String: Any]
        )
        let outbounds = try XCTUnwrap(config["outbounds"] as? [[String: Any]])
        let vless = try XCTUnwrap(outbounds.first { $0["type"] as? String == "vless" })
        let tls = try XCTUnwrap(vless["tls"] as? [String: Any])
        let reality = try XCTUnwrap(tls["reality"] as? [String: Any])

        XCTAssertEqual(reality["enabled"] as? Bool, true)
        XCTAssertEqual(reality["public_key"] as? String, "TestPublicKeyAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA")
        XCTAssertEqual(reality["short_id"] as? String, "0123456789abcdef")
        // sing-box rejects REALITY without uTLS.
        XCTAssertEqual((tls["utls"] as? [String: Any])?["enabled"] as? Bool, true)
        XCTAssertEqual(vless["flow"] as? String, "xtls-rprx-vision")
    }

    func testLoonAndQuanXUseTheirOwnKeyNames() throws {
        let loon = generator.generate(nodes: [try node()], preset: preset, target: .loon).content
        XCTAssertTrue(loon.contains("public-key=\"TestPublicKeyAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA\""), loon)
        XCTAssertTrue(loon.contains("short-id=0123456789abcdef"), loon)

        let quanx = generator.generate(nodes: [try node()], preset: preset, target: .quanx).content
        XCTAssertTrue(quanx.contains("reality-base64-pubkey=TestPublicKeyAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"), quanx)
        XCTAssertTrue(quanx.contains("reality-hex-shortid=0123456789abcdef"), quanx)
    }

    func testEgernNestsRealityUnderTheProxy() throws {
        let content = generator.generate(nodes: [try node()], preset: preset, target: .egern).content

        XCTAssertTrue(content.contains("      reality:"), content)
        XCTAssertTrue(content.contains("        public_key: \"TestPublicKeyAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA\""))
        XCTAssertTrue(content.contains("        short_id: \"0123456789abcdef\""))
    }

    // MARK: - Clients that cannot express it

    func testShadowrocketClashProfileKeepsRealityFields() throws {
        let output = generator.generate(nodes: [try node()], preset: preset, target: .shadowrocket)

        XCTAssertEqual(output.supportedNodeCount, 1)
        XCTAssertTrue(output.content.contains("reality-opts:"), output.content)
        XCTAssertTrue(output.content.contains("public-key: \"TestPublicKeyAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA\""), output.content)
        XCTAssertTrue(output.content.contains("short-id: \"0123456789abcdef\""), output.content)
        XCTAssertTrue(output.content.contains("client-fingerprint: \"chrome\""), output.content)
        XCTAssertTrue(output.content.contains("flow: \"xtls-rprx-vision\""), output.content)
    }

    func testLoonKeepsItsOwnSpelling() throws {
        let loon = generator.generate(nodes: [try node()], preset: preset, target: .loon).content

        XCTAssertTrue(loon.contains("public-key="), loon)
        XCTAssertFalse(loon.contains("xtls="))
    }

    /// Surge iOS 6.0 / Mac 6.12 carry REALITY on the `vless` policy, so no
    /// full-configuration client skips a VLESS REALITY node any more.
    func testNoTargetSkipsVLESSReality() throws {
        let node = try node()
        let skipping = ClientTarget.allCases.filter { target in
            guard target.supportsFullConfigurationExport else { return false }
            return generator.generate(nodes: [node], preset: preset, target: target).supportedNodeCount == 0
        }

        XCTAssertEqual(skipping, [])
    }

    func testNoTargetEverWritesARealityNodeWithoutItsPublicKey() throws {
        let node = try node()

        for target in ClientTarget.allCases where target.supportsFullConfigurationExport {
            let output = generator.generate(nodes: [node], preset: preset, target: target)
            guard output.supportedNodeCount > 0 else { continue }
            XCTAssertTrue(
                output.content.contains("TestPublicKeyAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"),
                "\(target.name) 写入了节点却丢了 REALITY 公钥"
            )
        }
    }
}

/// Share links encode names form-style, so `+` stands for a space.
extension RealityTests {
    func testPlusInTheNameBecomesASpace() throws {
        let node = try XCTUnwrap(parser.parseURI(
            "vless://id@edge.example.com:443?security=tls&type=tcp#%F0%9F%87%AD%F0%9F%87%B0+HongKong+01"
        ))

        XCTAssertEqual(node.name, "🇭🇰 HongKong 01")
    }

    func testAnAlreadySpacedNameIsUnchanged() throws {
        let node = try XCTUnwrap(parser.parseURI(
            "vless://id@edge.example.com:443?security=tls&type=tcp#HK%20Premium%2001"
        ))

        XCTAssertEqual(node.name, "HK Premium 01")
    }

    // MARK: - X25519MLKEM768 (issue #57)

    /// Xray 26 的 REALITY 服务端要求握手带 X25519MLKEM768，Mihomo 默认会剥掉，
    /// 只有 `support-x25519mlkem768: true` 才保留。塔台以前导入时丢掉、导出时不写。
    private var mlkemYAML: String { """
    proxies:
      - name: Inline
        type: vless
        server: a.example.com
        port: 443
        uuid: 11111111-1111-1111-1111-111111111111
        tls: true
        servername: cover.example.com
        client-fingerprint: chrome
        reality-opts: {public-key: TestPublicKeyAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA, short-id: 0123456789abcdef, support-x25519mlkem768: true}
      - name: Block
        type: vless
        server: b.example.com
        port: 443
        uuid: 11111111-1111-1111-1111-111111111111
        tls: true
        servername: cover.example.com
        reality-opts:
          public-key: TestPublicKeyAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
          support-x25519mlkem768: true
      - name: Off
        type: vless
        server: c.example.com
        port: 443
        uuid: 11111111-1111-1111-1111-111111111111
        tls: true
        servername: cover.example.com
        reality-opts:
          public-key: TestPublicKeyAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
          support-x25519mlkem768: false
    """ }

    func testClashImportKeepsX25519MLKEM768Support() {
        let nodes = parser.parse(data: Data(mlkemYAML.utf8)).nodes
        XCTAssertEqual(nodes.map(\.name), ["Inline", "Block", "Off"])
        XCTAssertEqual(nodes.map(\.realitySupportsX25519MLKEM768), [true, true, nil])
        XCTAssertTrue(nodes.allSatisfy(\.usesReality))
    }

    func testOnlyMihomoTargetsWriteX25519MLKEM768Support() throws {
        let nodes = parser.parse(data: Data(mlkemYAML.utf8)).nodes
        let flag = "      support-x25519mlkem768: true"

        for target in RoutingRuleCapabilities.mihomoTargets where target != .karing {
            let content = generator.generate(nodes: nodes, preset: preset, target: target).content
            XCTAssertEqual(content.components(separatedBy: flag).count - 1, 2, "\(target.name) 应只给开启的两个节点写")
            // 重新导入后仍保留，不会在二次转换时丢掉。
            let reparsed = parser.parse(data: Data(content.utf8)).nodes
            XCTAssertEqual(reparsed.filter { $0.realitySupportsX25519MLKEM768 == true }.count, 2, target.name)
        }
        for target in [ClientTarget.clash, .shadowrocket, .karing] {
            let content = generator.generate(nodes: nodes, preset: preset, target: target).content
            XCTAssertTrue(content.contains("reality-opts:"), target.name)
            XCTAssertFalse(content.contains("support-x25519mlkem768"), "\(target.name) 没有这个字段的文档")
        }
        // 默认节点不写，避免旧服务端回归。
        let plain = generator.generate(nodes: [try node()], preset: preset, target: .clashVerge).content
        XCTAssertFalse(plain.contains("support-x25519mlkem768"))
    }

    func testManualDraftCarriesX25519MLKEM768Support() throws {
        var draft = ManualNodeDraft(
            kind: .vless, name: "Manual", server: "edge.example.com", port: "443",
            secret: "de305d54-75b4-431b-adb2-eb6b9e546014", tls: true, sni: "cover.example.com",
            realityPublicKey: "server-public-key", fingerprint: "chrome", security: "reality"
        )
        XCTAssertNil(try draft.makeNode().realitySupportsX25519MLKEM768)

        draft.realitySupportsX25519MLKEM768 = true
        let node = try draft.makeNode()
        XCTAssertEqual(node.realitySupportsX25519MLKEM768, true)
        XCTAssertTrue(ManualNodeDraft(node: node).realitySupportsX25519MLKEM768)

        draft.security = "tls"
        XCTAssertNil(try draft.makeNode().realitySupportsX25519MLKEM768, "非 REALITY 节点不保留")
    }
}

/// ArgoSBX 链接（issue #59）。
final class ArgoSBXRealityTests: XCTestCase {
    private let generator = ConfigurationGenerator()
    private let preset = RulePreset.builtIns[0]
    private let parser = SubscriptionParser()

    // MARK: - ArgoSBX 链接（issue #59）

    /// ArgoSBX 生成的 XHTTP + REALITY + VLESS encryption 链接：SNI 带 `http://`，
    /// 没有 X25519MLKEM768 参数。Mihomo 拿到带协议头的 servername 会拼出
    /// `https://http:%2F%2F…` 直接报错，去掉后又因缺 key share 报 REALITY 认证失败。
    private let argoLink = """
    vless://210d87c9-0000-4000-8000-000000000000@203.0.113.7:55378?type=xhttp\
    &encryption=mlkem768x25519plus.native.0rtt.TestClientKey&mode=auto&security=reality\
    &pbk=TestPublicKeyAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA&sid=2b82f5c8&fp=chrome\
    &flow=xtls-rprx-vision&sni=http://cover.example.com&path=uuid-xh#Argo XHTTP
    """

    func testSchemePrefixedSNIIsReducedToHost() throws {
        let node = try XCTUnwrap(parser.parseURI(argoLink))
        XCTAssertEqual(node.sni, "cover.example.com")
        XCTAssertEqual(ProxyNode.normalizedSNI("HTTPS://cover.example.com/"), "cover.example.com")
        XCTAssertEqual(ProxyNode.normalizedSNI("cover.example.com"), "cover.example.com")
        XCTAssertEqual(ProxyNode.normalizedSNI("off"), "off")
        XCTAssertNil(ProxyNode.normalizedSNI(nil))

        var saved = node
        saved.sni = "http://cover.example.com"
        XCTAssertEqual(saved.withNormalizedSNI.sni, "cover.example.com")

        for target in RoutingRuleCapabilities.mihomoTargets {
            let content = generator.generate(nodes: [node], preset: preset, target: target).content
            XCTAssertFalse(content.contains("http://cover.example.com"), target.name)
        }
        let surge = generator.generate(nodes: [node], preset: preset, target: .surge).content
        XCTAssertFalse(surge.contains("http://cover.example.com"))
    }

    func testVLESSMLKEMEncryptionTurnsOnX25519MLKEM768ForMihomo() throws {
        let node = try XCTUnwrap(parser.parseURI(argoLink))
        XCTAssertNil(node.realitySupportsX25519MLKEM768)
        XCTAssertTrue(node.usesVLESSMLKEMEncryption)
        // Pharos Pro skips VLESS Encryption nodes altogether (PharosTests).
        for target in RoutingRuleCapabilities.mihomoTargets where ![.karing, .pharos].contains(target) {
            let content = generator.generate(nodes: [node], preset: preset, target: target).content
            XCTAssertTrue(content.contains("      support-x25519mlkem768: true"), target.name)
            XCTAssertTrue(content.contains("    servername: cover.example.com") || content.contains("    servername: \"cover.example.com\""), target.name)
        }
        // 没有 VLESS encryption 的普通 REALITY 节点仍不写。
        let plain = generator.generate(nodes: [try XCTUnwrap(parser.parseURI("vless://b831381d-6324-4d53-ad4f-8cda48b30811@edge.example.com:11001?security=reality&encryption=none&type=tcp&flow=xtls-rprx-vision&pbk=TestPublicKeyAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA&sid=0123456789abcdef&sni=k0g1h.example.com&fp=chrome#HK"))], preset: preset, target: .clashVerge).content
        XCTAssertFalse(plain.contains("support-x25519mlkem768"))
    }

    // MARK: - VMess links

    private let vmessID = "11111111-2222-4333-8444-555555555555"

    private func vmessJSONLink(_ extra: [String: String]) throws -> String {
        var object = ["v": "2", "ps": "Reality", "add": "edge.example.com", "port": "443", "id": vmessID,
                      "aid": "0", "scy": "auto", "net": "tcp", "type": "none", "host": "", "path": "",
                      "sni": "www.example.com", "fp": "chrome"]
        object.merge(extra) { $1 }
        return "vmess://" + (try JSONSerialization.data(withJSONObject: object)).base64EncodedString()
    }

    /// v2rayN writes `tls: "reality"` but has no field for the key. That link
    /// used to import as a plaintext node.
    func testRealityLinksWithoutAPublicKeyAreRejectedAndCounted() throws {
        let legacy = Data("auto:\(vmessID)@edge.example.com:443".utf8).base64EncodedString()
        let links = [
            try vmessJSONLink(["tls": "reality"]),
            try vmessJSONLink(["tls": "reality", "pbk": ""]),
            "vmess://\(legacy)?remarks=Reality&tls=reality",
            "vmess://\(vmessID)@edge.example.com:443?security=reality&type=tcp#Reality",
            "vless://\(vmessID)@edge.example.com:443?security=reality&type=tcp#Reality",
            "vless://\(legacy)?remarks=Reality&tls=reality",
            "trojan://fixture@edge.example.com:443?security=reality&type=tcp#Reality"
        ]
        for link in links { XCTAssertNil(parser.parseURI(link), link) }

        let plain = try vmessJSONLink(["tls": "tls"])
        let parsed = parser.parse(data: Data((links + [plain]).joined(separator: "\n").utf8))
        XCTAssertEqual(parsed.nodes.count, 1)
        XCTAssertEqual(parsed.nodes.first?.tls, true)
        XCTAssertEqual(parsed.nodes.first?.usesReality, false)
        XCTAssertEqual(parsed.rejectedLineCount, links.count)
    }

    func testVMessRealityKeepsItsKeyFromEveryLinkForm() throws {
        let key = "TestPublicKeyAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
        let legacy = Data("auto:\(vmessID)@edge.example.com:443".utf8).base64EncodedString()
        let links = [
            try vmessJSONLink(["tls": "reality", "pbk": key, "sid": "0123"]),
            "vmess://\(legacy)?remarks=Reality&tls=reality&pbk=\(key)&sid=0123&peer=www.example.com&fp=chrome",
            "vmess://\(vmessID)@edge.example.com:443?encryption=auto&security=reality&pbk=\(key)&sid=0123"
                + "&sni=www.example.com&fp=chrome&type=tcp#Reality"
        ]
        for link in links {
            let node = try XCTUnwrap(parser.parseURI(link), link)
            XCTAssertEqual(node.kind, .vmess)
            XCTAssertEqual(node.name, "Reality")
            XCTAssertEqual(node.server, "edge.example.com")
            XCTAssertEqual(node.uuid, vmessID)
            XCTAssertEqual(node.cipher, "auto")
            XCTAssertTrue(node.tls)
            XCTAssertEqual(node.realityPublicKey, key)
            XCTAssertEqual(node.realityShortID, "0123")
            XCTAssertEqual(node.sni, "www.example.com")
            XCTAssertEqual(node.fingerprint, "chrome")

            let shared = ProxyNodeShareLinkGenerator().canonicalLink(for: node)
            let reparsed = try XCTUnwrap(parser.parseURI(shared), shared)
            XCTAssertEqual(reparsed.realityPublicKey, key)
            XCTAssertEqual(reparsed.realityShortID, "0123")
            XCTAssertEqual(reparsed.uuid, vmessID)

            let clash = generator.generate(nodes: [node], preset: preset, target: .clashApple).content
            XCTAssertTrue(clash.contains("public-key: \"\(key)\""))

            // Every client either gets the key or skips the node.
            for target in ClientTarget.allCases {
                let full = generator.generate(nodes: [node], preset: preset, target: target)
                XCTAssertEqual(full.content.contains(key), full.supportedNodeCount == 1, target.name)
                let list = generator.generateNodeSubscription(nodes: [node], target: target)
                let text = Data(base64Encoded: list.content).flatMap { String(data: $0, encoding: .utf8) } ?? list.content
                XCTAssertEqual(text.contains(key), list.supportedNodeCount == 1, "\(target.name) nodes only")
            }
            XCTAssertEqual(generator.generateNodeSubscription(nodes: [node], target: .v2box).skippedNodeCount, 1)
            XCTAssertTrue(generator.generateNodeSubscription(nodes: [node], target: .shadowrocket).content
                .contains("reality-opts:"))
        }
    }

    /// The Xray standard URL form was unreadable for VMess altogether.
    func testStandardVMessURLs() throws {
        let ws = try XCTUnwrap(parser.parseURI(
            "vmess://\(vmessID)@edge.example.com:443?encryption=aes-128-gcm&security=tls&type=ws"
                + "&host=cdn.example.com&path=%2Fws&sni=cdn.example.com#WS%20%40%20Node"
        ))
        XCTAssertEqual(ws.name, "WS @ Node")
        XCTAssertEqual(ws.cipher, "aes-128-gcm")
        XCTAssertEqual(ws.transport, "ws")
        XCTAssertEqual(ws.hostHeader, "cdn.example.com")
        XCTAssertTrue(ws.tls)
        XCTAssertFalse(ws.usesReality)

        // An older dialect puts the transport where the id belongs.
        XCTAssertNil(parser.parseURI("vmess://ws+tls:\(vmessID)-0@edge.example.com:443/?path=/ws#Old"))
    }
}
