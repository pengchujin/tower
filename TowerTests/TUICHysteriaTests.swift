import XCTest
@testable import Tower

/// TUIC and Hysteria 1 are the two protocols Mihomo carries that real airports
/// actually ship and that at least one target client can express. Everything
/// else missing from Tower's list (mieru, shadowquic, trusttunnel,
/// sudoku, tailscale, openvpn, ssh) has no target support to write it into, so
/// importing it would only produce nodes that look healthy and never connect.
///
/// Each client's syntax below comes from that client's own material rather
/// than from a guess: Surge and Egern from Sub-Store's producers, Shadowrocket
/// from its manual's "编写本地节点" section, Clash from Mihomo, and Hiddify
/// from sing-box's outbound schema.
final class TUICHysteriaTests: XCTestCase {
    private let parser = SubscriptionParser()

    // TUIC v5 puts a pair in the userinfo — uuid first, password second — which
    // no other scheme Tower reads does.
    private let tuicURI = "tuic://3d3ab7b1-4a63-4f2e-9c1d-6b0e5a2f8c47:pass-word-1234"
        + "@node.example.com:44300"
        + "?sni=cover.example.com&alpn=h3&congestion_control=bbr&udp_relay_mode=native"
        + "&allow_insecure=1#香港 01 TUIC"

    private let hysteriaURI = "hysteria://node.example.com:36712"
        + "?auth=pass-word-1234&protocol=udp&obfs=scramble&upmbps=80&downmbps=240"
        + "&peer=cover.example.com&alpn=h3&insecure=1#日本 02 Hysteria"

    // Left without a fragment so the obfs cases below can append to the query.
    private let hysteria2URI = "hysteria2://pass-word-1234@node.example.com:443"
        + "?sni=cover.example.com&alpn=h3&insecure=1"

    // MARK: - Parsing

    func testParsesTUICUserinfoAsUUIDAndPassword() throws {
        let node = try XCTUnwrap(parser.parseURI(tuicURI))

        XCTAssertEqual(node.kind, .tuic)
        XCTAssertEqual(node.server, "node.example.com")
        XCTAssertEqual(node.port, 44300)
        XCTAssertEqual(node.uuid, "3d3ab7b1-4a63-4f2e-9c1d-6b0e5a2f8c47")
        XCTAssertEqual(node.password, "pass-word-1234")
        XCTAssertEqual(node.sni, "cover.example.com")
        XCTAssertEqual(node.congestionControl, "bbr")
        XCTAssertEqual(node.udpRelayMode, "native")
        XCTAssertTrue(node.tls)
        XCTAssertTrue(node.skipCertificateVerification)
        XCTAssertEqual(node.name, "香港 01 TUIC")
    }

    func testParsesShadowrocketTUICQueryCredentialsAndIndexedALPN() throws {
        let node = try XCTUnwrap(
            parser.parseURI(
                "tuic://node.example.com:44300"
                    + "?uuid=3d3ab7b1-4a63-4f2e-9c1d-6b0e5a2f8c47"
                    + "&password=pass-word-1234&sni=cover.example.com"
                    + "&alpn[0]=h3&insecure=1#香港 02 TUIC"
            )
        )

        XCTAssertEqual(node.kind, .tuic)
        XCTAssertEqual(node.uuid, "3d3ab7b1-4a63-4f2e-9c1d-6b0e5a2f8c47")
        XCTAssertEqual(node.password, "pass-word-1234")
        XCTAssertEqual(node.sni, "cover.example.com")
        XCTAssertEqual(node.alpn, "h3")
        XCTAssertTrue(node.skipCertificateVerification)
        XCTAssertEqual(node.name, "香港 02 TUIC")
    }

    func testNormalizesBracketedALPNFromTUICURI() throws {
        let node = try XCTUnwrap(
            parser.parseURI(
                "tuic://3d3ab7b1-4a63-4f2e-9c1d-6b0e5a2f8c47:pass-word-1234"
                    + "@node.example.com:44300?sni=cover.example.com"
                    + "&alpn=%5Bh3%5D&congestion_control=bbr#Bracketed ALPN"
            )
        )

        XCTAssertEqual(node.alpn, "h3")
    }

    func testNormalizesInlineAndBlockALPNListsFromClashYAML() throws {
        let yaml = """
        proxies:
          - name: TUIC inline list
            type: tuic
            server: tuic.example.com
            port: 443
            uuid: 3d3ab7b1-4a63-4f2e-9c1d-6b0e5a2f8c47
            password: pass-word-1234
            alpn: [h3]
          - name: AnyTLS quoted list
            type: anytls
            server: anytls.example.com
            port: 443
            password: pass-word-1234
            alpn: ["h2", "http/1.1"]
          - name: Hysteria block list
            type: hysteria2
            server: hysteria.example.com
            port: 443
            password: pass-word-1234
            alpn:
              - h3
              - h2
        """

        let parsed = parser.parse(data: Data(yaml.utf8))

        XCTAssertEqual(parsed.nodes.count, 3)
        XCTAssertEqual(parsed.nodes[0].alpn, "h3")
        XCTAssertEqual(parsed.nodes[1].alpn, "h2,http/1.1")
        XCTAssertEqual(parsed.nodes[2].alpn, "h3,h2")

        let output = ConfigurationGenerator().generate(
            nodes: parsed.nodes,
            preset: RulePreset.builtIns[0],
            target: .shadowrocket
        ).content
        XCTAssertTrue(output.contains("    alpn: [\"h3\"]"), output)
        XCTAssertTrue(output.contains("    alpn: [\"h2\", \"http/1.1\"]"), output)
        XCTAssertFalse(output.contains("[\"[h3]\"]"), output)
    }

    func testRepairsBracketedALPNAlreadyStoredByAnOlderBuild() throws {
        var node = try XCTUnwrap(
            parser.parseURI(
                "tuic://3d3ab7b1-4a63-4f2e-9c1d-6b0e5a2f8c47:pass-word-1234"
                    + "@node.example.com:44300?sni=cover.example.com"
                    + "&alpn=h3&congestion_control=bbr#Stored TUIC"
            )
        )
        node.alpn = "[h3]"

        let output = ConfigurationGenerator().generate(
            nodes: [node],
            preset: RulePreset.builtIns[0],
            target: .shadowrocket
        ).content
        XCTAssertTrue(output.contains("    alpn: [\"h3\"]"), output)
        XCTAssertFalse(output.contains("[\"[h3]\"]"), output)

        let link = ProxyNodeShareLinkGenerator().canonicalLink(for: node)
        let components = try XCTUnwrap(URLComponents(string: link))
        XCTAssertEqual(
            components.queryItems?.first(where: { $0.name == "alpn" })?.value,
            "h3"
        )
    }

    func testHiddifyDoesNotSkipShadowrocketTUICQueryDialect() throws {
        let node = try XCTUnwrap(
            parser.parseURI(
                "tuic://node.example.com:44300"
                    + "?uuid=3d3ab7b1-4a63-4f2e-9c1d-6b0e5a2f8c47"
                    + "&password=pass-word-1234&sni=cover.example.com"
                    + "&alpn[0]=h3&insecure=1#香港 02 TUIC"
            )
        )

        let result = ConfigurationGenerator().generateNodeSubscription(
            nodes: [node],
            target: .hiddify,
            profileName: "Tower"
        )

        XCTAssertEqual(result.supportedNodeCount, 1)
        XCTAssertEqual(result.skippedNodeCount, 0)
        XCTAssertTrue(result.content.hasPrefix("tuic://"), result.content)
    }

    func testRejectsTUICWithoutRequiredCredentials() {
        XCTAssertNil(
            parser.parseURI(
                "tuic://node.example.com:44300?sni=cover.example.com&alpn[0]=h3#Incomplete TUIC"
            )
        )
    }

    func testParsesHysteriaBandwidthAndObfs() throws {
        let node = try XCTUnwrap(parser.parseURI(hysteriaURI))

        XCTAssertEqual(node.kind, .hysteria)
        XCTAssertEqual(node.port, 36712)
        XCTAssertEqual(node.upMbps, 80)
        XCTAssertEqual(node.downMbps, 240)
        // Hysteria 1's obfs is one shared string, not Hysteria 2's method plus
        // password, so it lands in `obfs` with nothing in `obfsParam`.
        XCTAssertEqual(node.obfs, "scramble")
        XCTAssertNil(node.obfsParam)
        XCTAssertEqual(node.protocolName, "udp")
        XCTAssertEqual(node.sni, "cover.example.com")
    }

    /// `hysteria2://` must not be swallowed by the `hysteria` branch: the two
    /// protocols share no wire format at all.
    func testHysteria2StillParsesAsHysteria2() throws {
        let node = try XCTUnwrap(parser.parseURI("hysteria2://pw@a.example.com:443#H2"))

        XCTAssertEqual(node.kind, .hysteria2)
    }

    func testHysteriaBandwidthAcceptsAUnitSuffix() throws {
        let node = try XCTUnwrap(
            parser.parseURI("hysteria://a.example.com:443?auth=pw&upmbps=50%20Mbps&downmbps=200mbps#H")
        )

        XCTAssertEqual(node.upMbps, 50)
        XCTAssertEqual(node.downMbps, 200)
    }

    func testClashYAMLTUICAndHysteriaAreNoLongerRejected() {
        let yaml = """
        proxies:
          - {name: T, type: tuic, server: a.example.com, port: 443, \
        uuid: 3d3ab7b1-4a63-4f2e-9c1d-6b0e5a2f8c47, password: pw, sni: c.example.com}
          - {name: H, type: hysteria, server: b.example.com, port: 443, \
        auth-str: pw, up: 50, down: 200}
          - {name: A, type: anytls, server: c.example.com, port: 443, password: pw}
        """

        let result = parser.parse(data: Data(yaml.utf8))

        XCTAssertEqual(result.nodes.map(\.kind), [.tuic, .hysteria, .anytls])
        XCTAssertEqual(result.nodes[1].password, "pw")
        XCTAssertEqual(result.nodes[1].upMbps, 50)
        XCTAssertEqual(result.rejectedLineCount, 0)
    }

    /// These values change the actual QUIC/Hysteria connection. Two entries
    /// sharing a front door and credentials are not duplicates when any one of
    /// these tuning parameters differs.
    func testCanonicalIdentityIncludesTUICAndHysteriaTuning() {
        let tuic = tuicNode()
        var changed = tuic
        changed.congestionControl = "cubic"
        XCTAssertNotEqual(changed.canonicalKey, tuic.canonicalKey)

        changed = tuic
        changed.udpRelayMode = "quic"
        XCTAssertNotEqual(changed.canonicalKey, tuic.canonicalKey)

        let hysteria = hysteriaNode()
        changed = hysteria
        changed.upMbps = 81
        XCTAssertNotEqual(changed.canonicalKey, hysteria.canonicalKey)

        changed = hysteria
        changed.downMbps = 241
        XCTAssertNotEqual(changed.canonicalKey, hysteria.canonicalKey)
    }

    /// A nested sequence used to end the node it belonged to.
    ///
    /// `http-opts: path: - /` is written by real airports, and the reader
    /// treated that `- /` as the start of a new proxy: it invented a junk
    /// entry *and* truncated the real node there, so everything after it —
    /// including `reality-opts` — was silently dropped. Those nodes imported
    /// looking healthy and could never connect.
    func testNestedSequenceDoesNotSplitTheNode() throws {
        let yaml = """
        proxies:
          - name: A
            type: vless
            server: a.example.com
            port: 443
            uuid: 3d3ab7b1-4a63-4f2e-9c1d-6b0e5a2f8c47
            network: http
            servername: cover.example.com
            tls: true
            http-opts:
              path:
                - /
            reality-opts:
              public-key: dGVzdC1wdWJsaWMta2V5LXZhbHVlLWZvci11bml0LXRlc3Q
              short-id: 0b
            skip-cert-verify: true
          - name: B
            type: trojan
            server: b.example.com
            port: 443
            password: pw
            alpn:
              - h2
              - http/1.1
        """

        let result = parser.parse(data: Data(yaml.utf8))

        XCTAssertEqual(result.nodes.count, 2)
        XCTAssertEqual(result.rejectedLineCount, 0)

        let vless = try XCTUnwrap(result.nodes.first)
        XCTAssertEqual(vless.name, "A")
        // The fields that used to land in the invented entry instead.
        XCTAssertEqual(vless.realityPublicKey, "dGVzdC1wdWJsaWMta2V5LXZhbHVlLWZvci11bml0LXRlc3Q")
        XCTAssertEqual(vless.realityShortID, "0b")
        XCTAssertTrue(vless.skipCertificateVerification)
        XCTAssertEqual(vless.path, "/")

        // A multi-value sequence keeps every element, in the comma-joined form
        // ProxyNode and the generators already use.
        XCTAssertEqual(result.nodes[1].alpn, "h2,http/1.1")
    }

    // MARK: - Client support

    func testTUICSupportMatchesWhatEachClientImplements() {
        let supported: Set<ClientTarget> = [
            .surge, .surgeMac, .shadowrocket, .clash, .clashApple, .clashVerge, .clashMac, .flClash, .mihomoParty, .clashMi, .karing,
            .pharos, .hiddify, .egern, .singBox
        ]
        for target in ClientTarget.allCases {
            XCTAssertEqual(
                target.supports(.tuic),
                supported.contains(target),
                "\(target.name) 的 TUIC 支持判断和客户端实际实现不一致"
            )
        }
    }

    func testHysteria1SupportMatchesWhatEachClientImplements() {
        // Surge, Loon, Quantumult X and Egern all ship Hysteria 2 but never
        // shipped Hysteria 1.
        let supported: Set<ClientTarget> = [
            .shadowrocket, .clash, .clashApple, .clashVerge, .clashMac, .flClash, .mihomoParty, .clashMi, .karing, .pharos, .hiddify, .singBox
        ]
        for target in ClientTarget.allCases {
            XCTAssertEqual(
                target.supports(.hysteria),
                supported.contains(target),
                "\(target.name) 的 Hysteria 1 支持判断和客户端实际实现不一致"
            )
        }
    }

    /// A client that cannot express the protocol must skip the node and count
    /// it, never write it as something else.
    func testUnsupportedTargetsSkipAndCountRatherThanDowngrade() {
        let nodes = [tuicNode(), hysteriaNode()]

        for target in [ClientTarget.loon, .quanx] {
            let result = ConfigurationGenerator().generate(nodes: nodes, preset: RulePreset.builtIns[0], target: target)

            XCTAssertEqual(result.skippedNodeCount, 2, "\(target.name) 应跳过并计数")
            XCTAssertFalse(result.content.contains("node.example.com"), "\(target.name) 不应写出跳过的节点")
        }
    }

    /// Tower supports TUIC v5, whose UUID and password are both mandatory.
    /// A legacy v4 token or a half-filled v5 entry must not be emitted as a
    /// profile line that imports successfully but can never authenticate.
    func testIncompleteOrLegacyTUICIsSkippedByEverySupportingTarget() {
        let missingPassword = ProxyNode(
            kind: .tuic,
            name: "Missing password",
            server: "missing.example.com",
            port: 443,
            uuid: "3d3ab7b1-4a63-4f2e-9c1d-6b0e5a2f8c47",
            tls: true,
            rawURI: "tuic://missing"
        )
        let legacyToken = ProxyNode(
            kind: .tuic,
            name: "Legacy v4 token",
            server: "legacy.example.com",
            port: 443,
            password: "pw",
            uuid: "legacy-token",
            tls: true,
            rawURI: "tuic://legacy"
        )

        for target in [ClientTarget.surge, .surgeMac, .shadowrocket, .clash, .clashMi, .karing, .hiddify, .egern] {
            let result = ConfigurationGenerator().generate(
                nodes: [missingPassword, legacyToken],
                preset: RulePreset.builtIns[0],
                target: target
            )

            XCTAssertEqual(result.supportedNodeCount, 0, target.name)
            XCTAssertEqual(result.skippedNodeCount, 2, target.name)
            XCTAssertFalse(result.content.contains("missing.example.com"), target.name)
            XCTAssertFalse(result.content.contains("legacy.example.com"), target.name)
        }
    }

    // MARK: - Emission

    func testSurgeWritesTUICv5() {
        let line = try! proxyLine(for: tuicNode(), target: .surge)

        XCTAssertTrue(line.contains("tuic-v5, node.example.com, 44300"), line)
        XCTAssertTrue(line.contains("uuid=3d3ab7b1-4a63-4f2e-9c1d-6b0e5a2f8c47"), line)
        XCTAssertTrue(line.contains("password=pass-word-1234"), line)
        XCTAssertTrue(line.contains("sni=cover.example.com"), line)
    }

    func testShadowrocketClashProfileKeepsTUICFields() {
        let content = configuration(for: tuicNode(), target: .shadowrocket)

        XCTAssertTrue(content.contains("type: tuic"), content)
        XCTAssertTrue(content.contains("server: \"node.example.com\""), content)
        XCTAssertTrue(content.contains("port: 44300"), content)
        XCTAssertTrue(content.contains("password: \"pass-word-1234\""), content)
        XCTAssertTrue(content.contains("uuid: \"3d3ab7b1-4a63-4f2e-9c1d-6b0e5a2f8c47\""), content)
        XCTAssertTrue(content.contains("udp: true"), content)
    }

    func testShadowrocketClashProfileKeepsHysteria2UDP() throws {
        let content = configuration(
            for: try XCTUnwrap(parser.parseURI(hysteria2URI + "#Hysteria 2")),
            target: .shadowrocket
        )

        XCTAssertTrue(content.contains("type: hysteria2"), content)
        XCTAssertTrue(content.contains("udp: true"), content)
    }

    func testShadowrocketWritesHysteria1WithAuthAndBandwidth() {
        let content = configuration(for: hysteriaNode(), target: .shadowrocket)

        XCTAssertTrue(content.contains("type: hysteria"), content)
        XCTAssertTrue(content.contains("auth-str: \"pass-word-1234\""), content)
        XCTAssertTrue(content.contains("obfs: \"scramble\""), content)
        XCTAssertTrue(content.contains("protocol: \"udp\""), content)
        XCTAssertTrue(content.contains("up: 80"), content)
        XCTAssertTrue(content.contains("down: 240"), content)
    }

    /// Shadowrocket's manual writes Hysteria 2 as `auth=`, the same key it
    /// gives Hysteria 1 — but the app was checked on device and takes Surge's
    /// `password=`, so both clients keep it. This pins the verified spelling
    /// against a future reader who compares the manual to the code and
    /// "corrects" it; see docs/HANDOFF.md.
    func testHysteria2CertificatePinSurvivesPersistenceAndSurgeExport() throws {
        let compactPin = String(repeating: "AB", count: 32)
        let colonPin = Array(repeating: "AB", count: 32).joined(separator: ":")
        for pin in [compactPin, colonPin] {
            let parsed = try XCTUnwrap(parser.parseURI(hysteria2URI + "&pinSHA256=\(pin)&fp=chrome"))
            let node = try JSONDecoder().decode(ProxyNode.self, from: JSONEncoder().encode(parsed))
            XCTAssertEqual(node.certificateFingerprint, pin)
            XCTAssertEqual(node.fingerprint, "chrome")
            for target: ClientTarget in [.surge, .surgeMac] {
                let line = try proxyLine(for: node, target: target)
                XCTAssertTrue(line.contains("server-cert-fingerprint-sha256=\(compactPin)"), line)
                XCTAssertFalse(line.contains("server-cert-fingerprint-sha256=chrome"), line)
                XCTAssertTrue(line.contains("skip-cert-verify=true"), line)
            }
        }
        let unpinned = try XCTUnwrap(parser.parseURI(hysteria2URI))
        XCTAssertFalse(try proxyLine(for: unpinned, target: .surge).contains("server-cert-fingerprint-sha256"))
    }

    func testHysteria2KeepsThePasswordSpellingVerifiedOnDevice() throws {
        let node = try XCTUnwrap(parser.parseURI(hysteria2URI))

        let surge = try proxyLine(for: node, target: .surge)
        XCTAssertTrue(surge.contains("hysteria2, node.example.com, 443"), surge)
        XCTAssertTrue(surge.contains("password=pass-word-1234"), surge)
        XCTAssertFalse(surge.contains("auth=pass-word-1234"), surge)

        let shadowrocket = configuration(for: node, target: .shadowrocket)
        XCTAssertTrue(shadowrocket.contains("type: hysteria2"), shadowrocket)
        XCTAssertTrue(shadowrocket.contains("password: \"pass-word-1234\""), shadowrocket)
    }

    /// The Salamander password is named in the key by Surge and left unnamed by
    /// Shadowrocket. Dropping it, as both lines used to, produced a node that
    /// imports cleanly and never completes a handshake.
    func testHysteria2SalamanderPasswordSurvivesIntoBothClients() throws {
        let node = try XCTUnwrap(
            parser.parseURI(hysteria2URI + "&obfs=salamander&obfs-password=s3cret")
        )

        let shadowrocket = configuration(for: node, target: .shadowrocket)
        XCTAssertTrue(shadowrocket.contains("obfs: \"salamander\""), shadowrocket)
        XCTAssertTrue(shadowrocket.contains("obfs-password: \"s3cret\""), shadowrocket)

        let surge = try proxyLine(for: node, target: .surge)
        XCTAssertTrue(surge.contains("salamander-password=s3cret"), surge)
        XCTAssertFalse(surge.contains("obfsParam"), surge)
    }

    /// Neither client has a field for the obfuscator's name, so an unknown one
    /// cannot be written without silently claiming it is Salamander.
    func testHysteria2WithAnUnknownObfuscatorIsSkippedAndCounted() throws {
        let node = try XCTUnwrap(
            parser.parseURI(hysteria2URI + "&obfs=scramble&obfs-password=s3cret")
        )

        for target in [ClientTarget.surge, .surgeMac, .shadowrocket] {
            let result = ConfigurationGenerator()
                .generate(nodes: [node], preset: RulePreset.builtIns[0], target: target)

            XCTAssertEqual(result.skippedNodeCount, 1, "\(target.name) 应跳过并计数")
            XCTAssertFalse(result.content.contains("node.example.com"), "\(target.name)")
        }

        // Clash and sing-box carry the obfuscator by name, so they keep it.
        let clash = ConfigurationGenerator()
            .generate(nodes: [node], preset: RulePreset.builtIns[0], target: .clash)
        XCTAssertEqual(clash.skippedNodeCount, 0)
        XCTAssertTrue(clash.content.contains("scramble"), clash.content)
    }

    func testClashWritesTUICAndHysteriaWithMihomoKeys() {
        let content = ConfigurationGenerator()
            .generate(nodes: [tuicNode(), hysteriaNode()], preset: RulePreset.builtIns[0], target: .clashApple)
            .content

        XCTAssertTrue(content.contains("type: tuic"), content)
        XCTAssertTrue(content.contains("congestion-controller: \"bbr\""), content)
        XCTAssertTrue(content.contains("udp-relay-mode: \"native\""), content)
        XCTAssertTrue(content.contains("type: hysteria"), content)
        XCTAssertTrue(content.contains("auth-str: \"pass-word-1234\""), content)
        XCTAssertTrue(content.contains("up: 80"), content)
        XCTAssertTrue(content.contains("down: 240"), content)
        // A comma-joined ALPN written as a scalar is read as one protocol name.
        XCTAssertTrue(content.contains("alpn: [\"h3\"]"), content)
    }

    /// Mihomo's congestion control is rate-based, so a Hysteria 1 node without
    /// a bandwidth budget crawls. An airport that omitted them still gets a
    /// working profile.
    func testClashFillsHysteriaBandwidthDefaults() {
        var node = hysteriaNode()
        node.upMbps = nil
        node.downMbps = nil

        let content = ConfigurationGenerator()
            .generate(nodes: [node], preset: RulePreset.builtIns[0], target: .clashApple)
            .content

        XCTAssertTrue(content.contains("up: 50"), content)
        XCTAssertTrue(content.contains("down: 100"), content)

        // Stash spells the same budget `up-speed` / `down-speed`.
        let stash = ConfigurationGenerator()
            .generate(nodes: [node], preset: RulePreset.builtIns[0], target: .clash)
            .content
        XCTAssertTrue(stash.contains("up-speed: 50"), stash)
        XCTAssertTrue(stash.contains("down-speed: 100"), stash)
    }

    func testEgernWritesTUICWithAnALPNList() {
        let content = ConfigurationGenerator()
            .generate(nodes: [tuicNode()], preset: RulePreset.builtIns[0], target: .egern)
            .content

        XCTAssertTrue(content.contains("tuic:"), content)
        XCTAssertTrue(content.contains("uuid: \"3d3ab7b1-4a63-4f2e-9c1d-6b0e5a2f8c47\""), content)
        XCTAssertTrue(content.contains("alpn: [\"h3\"]"), content)
        XCTAssertEqual(
            content.components(separatedBy: "skip_tls_verify: true").count - 1,
            1,
            "Egern 的 TUIC 映射只能写一次 skip_tls_verify：\(content)"
        )
    }

    func testHiddifyWritesSingBoxOutbounds() throws {
        let content = ConfigurationGenerator()
            .generate(nodes: [tuicNode(), hysteriaNode()], preset: RulePreset.builtIns[0], target: .hiddify)
            .content
        let root = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(content.utf8)) as? [String: Any]
        )
        let outbounds = try XCTUnwrap(root["outbounds"] as? [[String: Any]])

        let tuic = try XCTUnwrap(outbounds.first { $0["type"] as? String == "tuic" })
        XCTAssertEqual(tuic["uuid"] as? String, "3d3ab7b1-4a63-4f2e-9c1d-6b0e5a2f8c47")
        XCTAssertEqual(tuic["password"] as? String, "pass-word-1234")
        XCTAssertEqual(tuic["congestion_control"] as? String, "bbr")
        XCTAssertEqual(tuic["udp_relay_mode"] as? String, "native")
        XCTAssertNotNil(tuic["tls"])

        let hysteria = try XCTUnwrap(outbounds.first { $0["type"] as? String == "hysteria" })
        // sing-box spells it `auth_str`, not `password`.
        XCTAssertEqual(hysteria["auth_str"] as? String, "pass-word-1234")
        XCTAssertEqual(hysteria["up_mbps"] as? Int, 80)
        XCTAssertEqual(hysteria["down_mbps"] as? Int, 240)
    }

    // MARK: - Round trip

    func testShareLinksRoundTripThroughTheParser() throws {
        let service = ProxyNodeShareLinkGenerator()

        for original in [tuicNode(), hysteriaNode()] {
            var node = original
            node.rawURI = ""
            let link = service.link(for: node)
            let parsed = try XCTUnwrap(parser.parseURI(link), link)

            XCTAssertEqual(parsed.kind, node.kind, link)
            XCTAssertEqual(parsed.server, node.server, link)
            XCTAssertEqual(parsed.port, node.port, link)
            XCTAssertEqual(parsed.password, node.password, link)
            XCTAssertEqual(parsed.uuid, node.uuid, link)
            XCTAssertEqual(parsed.upMbps, node.upMbps, link)
            XCTAssertEqual(parsed.downMbps, node.downMbps, link)
            XCTAssertEqual(parsed.congestionControl, node.congestionControl, link)
        }
    }

    /// Feedback on 1.0.34 (84): Hysteria 2 nodes with `alpn=h3,h2,http/1.1`
    /// exported to Surge as a quoted multi-value `alpn` and had to be fixed by
    /// hand. Over QUIC only `h3` can be negotiated, and it is Surge's default.
    func testSurgeQUICNodesDropTCPOnlyALPN() throws {
        let cases: [(String, String?)] = [
            ("h3,h2,http/1.1", nil),
            ("h3", nil),
            ("h2,http/1.1", nil),
            ("h3-29,h2,http/1.1", "alpn=h3-29"),
            ("h3,h3-29", "alpn=\"h3,h3-29\""),
        ]
        let links = [
            "hysteria2://pw@hy2.example.com:443?sni=hy2.example.com&alpn=",
            "tuic://3d3ab7b1-4a63-4f2e-9c1d-6b0e5a2f8c47:pw@tuic.example.com:443?sni=tuic.example.com&congestion_control=bbr&alpn=",
        ]
        for prefix in links {
            for (alpn, expected) in cases {
                let node = try XCTUnwrap(parser.parseURI(prefix + alpn + "#N"))
                XCTAssertEqual(node.alpn, alpn, "import keeps the source list")
                for target in [ClientTarget.surge, .surgeMac] {
                    let line = try proxyLine(for: node, target: target)
                    XCTAssertFalse(line.contains("h2"), "\(target) \(alpn): \(line)")
                    XCTAssertFalse(line.contains("http/1.1"), "\(target) \(alpn): \(line)")
                    if let expected {
                        XCTAssertTrue(line.contains(expected), "\(target) \(alpn): \(line)")
                    } else {
                        XCTAssertFalse(line.contains("alpn"), "\(target) \(alpn): \(line)")
                    }
                }
            }
        }
        // TCP protocols keep the full list.
        var trojan = ProxyNode(kind: .trojan, name: "T", server: "t.example.com", port: 443, password: "pw", rawURI: "")
        trojan.alpn = "h3,h2,http/1.1"
        XCTAssertTrue(try proxyLine(for: trojan, target: .surge).contains("alpn=\"h3,h2,http/1.1\""))
    }

    // MARK: - Helpers

    private func tuicNode() -> ProxyNode {
        parser.parseURI(tuicURI)!
    }

    private func hysteriaNode() -> ProxyNode {
        parser.parseURI(hysteriaURI)!
    }

    private func proxyLine(for node: ProxyNode, target: ClientTarget) throws -> String {
        let content = configuration(for: node, target: target)
        return try XCTUnwrap(
            content.split(separator: "\n").first { $0.contains(node.server) }.map(String.init),
            content
        )
    }

    private func configuration(for node: ProxyNode, target: ClientTarget) -> String {
        ConfigurationGenerator()
            .generate(nodes: [node], preset: RulePreset.builtIns[0], target: target)
            .content
    }
}

/// Two ways a single node took a whole profile down with it.
final class ProfileRejectionTests: XCTestCase {
    private let parser = SubscriptionParser()

    /// Quantumult X refuses the file for a repeated module just as readily as
    /// for a missing one: "配置文件语法错误, duplicated section, [server_remote]".
    func testQuantumultXEmitsEveryModuleExactlyOnce() throws {
        let modules = [
            "general", "dns", "policy",
            "server_remote", "filter_remote", "rewrite_remote",
            "server_local", "filter_local",
            "rewrite_local", "task_local", "http_backend", "mitm"
        ]
        let node = try XCTUnwrap(parser.parseURI("trojan://pw@a.example.com:443?sni=c.example.com#T"))

        for content in try quanXConfigurations(node: node) {
            let headings = content
                .split(separator: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { $0.hasPrefix("[") && $0.hasSuffix("]") }
                .map { String($0.dropFirst().dropLast()) }

            XCTAssertEqual(headings, modules, content)
        }
    }

    /// Mihomo: "proxy 301: hysteria2 obfs: salamander requires obfs-password".
    /// One node written that way rejects every other node in the file.
    func testHysteria2ObfsIsWrittenOnlyWithItsPassword() throws {
        let complete = try XCTUnwrap(
            parser.parseURI("hysteria2://pw@a.example.com:443?obfs=salamander&obfs-password=s3cret#Full")
        )
        let halfWritten = try XCTUnwrap(
            parser.parseURI("hysteria2://pw@b.example.com:443?obfs=salamander#Bare")
        )

        XCTAssertEqual(complete.obfsParam, "s3cret")
        XCTAssertNil(halfWritten.obfsParam)

        for target in [ClientTarget.clash, .hiddify] {
            let content = ConfigurationGenerator()
                .generate(nodes: [complete, halfWritten], preset: RulePreset.builtIns[0], target: target)
                .content

            XCTAssertEqual(occurrences(of: "salamander", in: content), 1, "\(target.name)")
            XCTAssertTrue(content.contains("s3cret"), "\(target.name)")
            // Both nodes still ship; only the unusable obfs layer is dropped.
            XCTAssertTrue(content.contains("a.example.com"), "\(target.name)")
            XCTAssertTrue(content.contains("b.example.com"), "\(target.name)")
        }
    }

    /// `obfs-param` is ShadowsocksR's key; Hysteria 2 uses `obfs-password`.
    /// Reading only the former is how the half-written node above was made.
    func testClashYAMLReadsTheHysteria2ObfsPassword() throws {
        let yaml = """
        proxies:
          - {name: H, type: hysteria2, server: a.example.com, port: 443, \
        password: pw, obfs: salamander, obfs-password: s3cret}
        """

        let node = try XCTUnwrap(parser.parse(data: Data(yaml.utf8)).nodes.first)

        XCTAssertEqual(node.obfs, "salamander")
        XCTAssertEqual(node.obfsParam, "s3cret")
    }

    private func quanXConfigurations(node: ProxyNode) throws -> [String] {
        let generator = ConfigurationGenerator()
        // The imported-scheme path is a separate writer, and it was the one
        // that emitted the remote modules twice.
        let scheme = try RuleSchemeParser().parse(
            text: """
            ruleset=\u{1F41F} 漏网之鱼,[]FINAL
            custom_proxy_group=\u{1F41F} 漏网之鱼`select`[]DIRECT`[]REJECT
            """,
            id: "t",
            name: "t",
            summary: "t"
        )
        return [
            generator.generate(nodes: [node], preset: RulePreset.builtIns[0], target: .quanx).content,
            generator.generate(nodes: [node], scheme: scheme, target: .quanx).content
        ]
    }

    private func occurrences(of needle: String, in haystack: String) -> Int {
        haystack.components(separatedBy: needle).count - 1
    }
}

/// Panels that serialise their YAML rather than write it by hand escape every
/// non-ASCII character. Stripping the quotes without decoding leaves the escape
/// text itself as the node name — in the list, and in every generated file.
final class YAMLScalarEscapeTests: XCTestCase {
    private let parser = SubscriptionParser()

    func testDecodesEscapedNamesInDoubleQuotedScalars() throws {
        let yaml = """
        proxies:
        - name: "\\U0001F1ED\\U0001F1F0 香港 01"
          type: anytls
          server: a.example.com
          port: 27002
          password: pw
        - name: "\\uD83C\\uDDFA\\uD83C\\uDDF8 美国 01"
          type: trojan
          server: b.example.com
          port: 443
          password: pw
        """

        let nodes = parser.parse(data: Data(yaml.utf8)).nodes

        XCTAssertEqual(nodes.count, 2)
        XCTAssertEqual(nodes[0].name, "🇭🇰 香港 01")
        // The same flag written as a UTF-16 surrogate pair.
        XCTAssertEqual(nodes[1].name, "🇺🇸 美国 01")
    }

    /// A single-quoted scalar has no escapes at all: a backslash there is a
    /// backslash, and decoding one would corrupt a name rather than fix it.
    func testSingleQuotedScalarsAreLeftAlone() throws {
        let yaml = """
        proxies:
        - {name: 'a\\Ub', type: trojan, server: a.example.com, port: 443, password: pw}
        """

        let node = try XCTUnwrap(parser.parse(data: Data(yaml.utf8)).nodes.first)

        XCTAssertEqual(node.name, "a\\Ub")
    }

    /// A decoded flag has to reach the region resolver, not just the label:
    /// the name is what decides the country before the offline IP database is
    /// ever consulted.
    func testDecodedFlagDrivesTheRegion() throws {
        let yaml = """
        proxies:
        - name: "\\U0001F1EF\\U0001F1F5 Tokyo"
          type: trojan
          server: a.example.com
          port: 443
          password: pw
        """

        let node = try XCTUnwrap(parser.parse(data: Data(yaml.utf8)).nodes.first)

        XCTAssertEqual(NodeRegionResolver.countryCode(for: node), "JP")
    }
}

/// The manual-add form, which is the only path into Tower that does not start
/// from a link someone else wrote.
final class ManualNodeDraftTests: XCTestCase {
    func testEveryProtocolAtLeastOneClientCanWriteIsOffered() {
        let expressible = ProxyKind.allCases.filter { kind in
            kind != .unknown && ClientTarget.allCases.contains { $0.supports(kind) }
        }

        XCTAssertEqual(
            Set(ManualNodeDraft.supportedKinds),
            Set(expressible),
            "手动添加的协议列表和客户端实际支持的协议不一致"
        )
    }

    func testBuildsTUICWithBothHalvesOfItsCredential() throws {
        var draft = ManualNodeDraft()
        draft.applyDefaults(for: .tuic)
        draft.server = "a.example.com"
        draft.port = "44300"
        draft.secret = "3d3ab7b1-4a63-4f2e-9c1d-6b0e5a2f8c47"
        draft.password = "pw"
        draft.congestionControl = "bbr"
        draft.udpRelayMode = "native"

        let node = try draft.makeNode()

        XCTAssertEqual(node.kind, .tuic)
        XCTAssertEqual(node.uuid, "3d3ab7b1-4a63-4f2e-9c1d-6b0e5a2f8c47")
        XCTAssertEqual(node.password, "pw")
        XCTAssertEqual(node.congestionControl, "bbr")
        XCTAssertEqual(node.udpRelayMode, "native")
        XCTAssertTrue(node.tls)
    }

    /// A UUID with no password authenticates nothing, so the form refuses it
    /// rather than producing a node that looks complete.
    func testTUICWithoutAPasswordIsRejected() {
        var draft = ManualNodeDraft()
        draft.applyDefaults(for: .tuic)
        draft.server = "a.example.com"
        draft.port = "44300"
        draft.secret = "3d3ab7b1-4a63-4f2e-9c1d-6b0e5a2f8c47"

        XCTAssertThrowsError(try draft.makeNode()) { error in
            XCTAssertEqual(error as? ManualNodeValidationError, .missingTUICPassword)
        }
    }

    func testHysteriaRequiresABandwidthBudget() throws {
        var draft = ManualNodeDraft()
        draft.applyDefaults(for: .hysteria)
        draft.server = "a.example.com"
        draft.port = "36712"
        draft.secret = "pw"

        // The defaults are usable, so a node built straight from them works.
        let node = try draft.makeNode()
        XCTAssertEqual(node.upMbps, 50)
        XCTAssertEqual(node.downMbps, 100)
        XCTAssertEqual(node.protocolName, "udp")

        draft.upMbps = "0"
        XCTAssertThrowsError(try draft.makeNode()) { error in
            XCTAssertEqual(error as? ManualNodeValidationError, .invalidBandwidth)
        }
    }

    /// Editing an existing node has to round-trip every field the form shows,
    /// or opening and saving quietly erases what it did not carry.
    func testEditingRoundTripsTheNewFields() throws {
        let parser = SubscriptionParser()
        for uri in [
            "tuic://3d3ab7b1-4a63-4f2e-9c1d-6b0e5a2f8c47:pw@a.example.com:44300"
                + "?congestion_control=bbr&udp_relay_mode=native&sni=c.example.com#T",
            "hysteria://b.example.com:36712?auth=pw&upmbps=80&downmbps=240&protocol=udp#H"
        ] {
            let original = try XCTUnwrap(parser.parseURI(uri), uri)
            let rebuilt = try ManualNodeDraft(node: original).makeNode()

            XCTAssertEqual(rebuilt.kind, original.kind, uri)
            XCTAssertEqual(rebuilt.uuid, original.uuid, uri)
            XCTAssertEqual(rebuilt.password, original.password, uri)
            XCTAssertEqual(rebuilt.congestionControl, original.congestionControl, uri)
            XCTAssertEqual(rebuilt.udpRelayMode, original.udpRelayMode, uri)
            XCTAssertEqual(rebuilt.upMbps, original.upMbps, uri)
            XCTAssertEqual(rebuilt.downMbps, original.downMbps, uri)
        }
    }
}

final class MASQUETests: XCTestCase {
    private let sample = "MASQUE Test = masque, proxy.example.com, 443, username=test, password=secret, sni=tls.example.com, alpn=h3"

    func testBasicMASQUEImportAndClientBoundary() throws {
        let parser = SubscriptionParser()
        let node = try XCTUnwrap(parser.parseURI(sample))
        XCTAssertEqual(node.kind.rawValue, "masque")
        XCTAssertEqual(node.username, "test")
        XCTAssertEqual(node.password, "secret")
        XCTAssertTrue(node.tls)
        XCTAssertEqual(parser.parse(data: Data("[Proxy]\n\(sample)".utf8)).nodes.count, 1)
        XCTAssertEqual(SourceInputDetector().detect(sample), .node(node.kind))
        for target in ClientTarget.allCases {
            let output = ConfigurationGenerator().generate(nodes: [node], preset: RulePreset.builtIns[0], target: target)
            XCTAssertEqual(output.supportedNodeCount, [.surge, .surgeMac].contains(target) ? 1 : 0, target.name)
            let subscription = ConfigurationGenerator().generateNodeSubscription(nodes: [node], target: target)
            XCTAssertEqual(subscription.supportedNodeCount, [.surge, .surgeMac].contains(target) ? 1 : 0, target.name)
            if [.surge, .surgeMac].contains(target) {
                XCTAssertTrue(output.content.contains(" = masque, proxy.example.com, 443"))
                XCTAssertTrue(output.content.contains("username=test"))
            }
        }
        let restored = try JSONDecoder().decode(ProxyNode.self, from: JSONEncoder().encode(node))
        XCTAssertEqual(restored, node)
        let shared = ProxyNodeShareLinkGenerator().canonicalLink(for: node)
        XCTAssertEqual(parser.parseURI(shared)?.password, "secret")
        XCTAssertEqual(try ManualNodeDraft(node: node).makeNode().username, "test")
    }

    func testMASQUECertificatePinAndManualRoundTrip() throws {
        let pin = String(repeating: "ab", count: 32)
        let node = try XCTUnwrap(SubscriptionParser().parseURI(sample + ", server-cert-fingerprint-sha256=" + pin))
        let restored = try ManualNodeDraft(node: node).makeNode()
        let line = ProxyNodeShareLinkGenerator().canonicalLink(for: restored)
        XCTAssertTrue(line.contains("server-cert-fingerprint-sha256=" + pin))
        XCTAssertEqual(SubscriptionParser().parseURI(line)?.certificateFingerprint, pin)
        var invalid = node
        invalid.password = "secret,username=other"
        let output = ConfigurationGenerator().generate(nodes: [invalid], preset: RulePreset.builtIns[0], target: .surge)
        XCTAssertEqual(output.supportedNodeCount, 0)
        XCTAssertEqual(output.skippedNodeCount, 1)
        let yaml = "proxies:\n  - name: WARP\n    type: masque\n    server: proxy.example.com\n    port: 443\n    private-key: not-basic-auth"
        XCTAssertTrue(SubscriptionParser().parse(data: Data(yaml.utf8)).nodes.isEmpty)
    }

    func testMASQUERejectsUnrepresentedOptionsAndInvalidEndpoints() {
        let parser = SubscriptionParser()
        for extra in [", skip-cert-verify=invalid", ", underlying-proxy=other", ", private-key=key", ", port-hopping=443;8443", ", sni=bad%0Ahost"] {
            XCTAssertNil(parser.parseURI(sample + extra))
        }
        XCTAssertNil(parser.parseURI("Bad = masque, bad host, 443"))
        XCTAssertNil(parser.parseURI("Bad = masque, proxy.example.com, 0"))
        XCTAssertNotNil(parser.parseURI("Anonymous = masque, proxy.example.com, 443"))
    }
}

final class MASQUEConnectIPTests: XCTestCase {
    // Disposable fixture keys, unrelated to any deployed account.
    private let yaml = """
    proxies:
      - name: Test-IP
        type: masque
        server: proxy.example.com
        port: 443
        private-key: MHcCAQEEICtwVnkxgqryZvFcQHlFFFrV1d+z78ilgfTIfbvYPZ5EoAoGCCqGSM49AwEHoUQDQgAEX0R39YbIb9BROHrhEEZJUJF1dYKv2c+i0SL8dzCN3mbaR4f38jPczo7uZMQTV4uOWBRGLWzbLXfCpAaqPOUjkQ==
        public-key: MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEX0R39YbIb9BROHrhEEZJUJF1dYKv2c+i0SL8dzCN3mbaR4f38jPczo7uZMQTV4uOWBRGLWzbLXfCpAaqPOUjkQ==
        ip: 10.89.0.2/32
        ipv6: fd00:abcd::2/128
        mtu: 1280
        network: h3
        udp: true
        sni: tls.example.com
        dns: [1.1.1.1, 8.8.8.8]
    """
    private let json = #"{"endpoints":[{"type":"masque-client","tag":"IP","server":"proxy.example.com","server_port":443,"username":"test","password":"secret","version":3,"mtu":1280,"path":"/.well-known/masque/ip/{target}/{ipproto}/","disable_version_fallback":true,"headers":{"X-Test":"value"},"tls":{"enabled":true,"server_name":"tls.example.com","alpn":["h3"]}}]}"#

    func testKeyCONNECTIPRoundTripAndClientMatrix() throws {
        let parser = SubscriptionParser()
        let node = try XCTUnwrap(parser.parse(data: Data(yaml.utf8)).nodes.first)
        XCTAssertFalse(node.usesReality)
        XCTAssertEqual(node.masque?.dns, ["1.1.1.1", "8.8.8.8"])
        let supported: Set<ClientTarget> = [.clashApple, .clashVerge, .clashMac, .flClash, .mihomoParty, .clashMi, .pharos, .shadowrocket]
        for target in ClientTarget.allCases {
            let result = ConfigurationGenerator().generate(nodes: [node], preset: RulePreset.builtIns[0], target: target)
            XCTAssertEqual(result.supportedNodeCount, supported.contains(target) ? 1 : 0, target.name)
            let subscription = ConfigurationGenerator().generateNodeSubscription(nodes: [node], target: target)
            XCTAssertEqual(subscription.supportedNodeCount, supported.contains(target) ? 1 : 0, target.name)
            if supported.contains(target) {
                let roundTrip = try XCTUnwrap(parser.parse(data: Data(subscription.content.utf8)).nodes.first)
                XCTAssertEqual(roundTrip.masque?.privateKey, node.masque?.privateKey)
                XCTAssertEqual(roundTrip.masque?.network, target == .clash ? "h3" : "quic")
                XCTAssertEqual(roundTrip.udpRelayEnabled, true)
            }
        }
        let stored = try JSONDecoder().decode(ProxyNode.self, from: JSONEncoder().encode(node))
        XCTAssertEqual(stored, node)
        let edited = try ManualNodeDraft(node: stored).makeNode()
        XCTAssertEqual(edited.masque, node.masque)
        XCTAssertEqual(edited.udpRelayEnabled, true)
        let share = ProxyNodeShareLinkGenerator().canonicalLink(for: edited)
        XCTAssertEqual(parser.parse(data: Data(share.utf8)).nodes.first?.masque?.privateKey, node.masque?.privateKey)
    }

    func testSingBoxEndpointAndRoundTrip() throws {
        let parser = SubscriptionParser()
        let node = try XCTUnwrap(parser.parse(data: Data(json.utf8)).nodes.first)
        // sing-box MT still runs 1.14, which rejects the whole profile on a
        // `masque-client` endpoint, so no target takes this node by default.
        for target in ClientTarget.allCases {
            let result = ConfigurationGenerator().generate(nodes: [node], preset: RulePreset.builtIns[0], target: target)
            XCTAssertEqual(result.supportedNodeCount, 0, target.name)
            if target == .singBox {
                XCTAssertEqual(result.skippedNodes.first?.reason, String(localized: "当前客户端不支持此协议。"))
                XCTAssertFalse(result.content.contains("masque-client"))
            }
        }
        // The 1.15 endpoint writer stays covered behind an explicit override.
        for target in [ClientTarget.singBox] {
            let result = ConfigurationGenerator().generate(nodes: [node], preset: RulePreset.builtIns[0], target: target, supportedKindsOverride: Set(ProxyKind.allCases))
            XCTAssertEqual(result.supportedNodeCount, 1, target.name)
            do {
                let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.content.utf8)) as? [String: Any])
                let endpoints = try XCTUnwrap(root["endpoints"] as? [[String: Any]])
                XCTAssertEqual(endpoints.count, 1)
                XCTAssertEqual(endpoints[0]["type"] as? String, "masque-client")
                let outbounds = try XCTUnwrap(root["outbounds"] as? [[String: Any]])
                XCTAssertFalse(outbounds.contains { $0["type"] as? String == "masque-client" })
                XCTAssertTrue(outbounds.contains { ($0["outbounds"] as? [String])?.contains("IP") == true })
            }
        }
        let edited = try ManualNodeDraft(node: node).makeNode()
        XCTAssertEqual(edited.masque, node.masque)
        XCTAssertEqual(edited.path, node.path)
        let shared = ProxyNodeShareLinkGenerator().canonicalLink(for: edited)
        let restored = try XCTUnwrap(parser.parse(data: Data(shared.utf8)).nodes.first)
        XCTAssertEqual(restored.masque, node.masque)
        XCTAssertEqual(restored.password, node.password)
        XCTAssertEqual(restored.path, node.path)
        var other = node
        other.masque?.httpVersion = 2
        XCTAssertNotEqual(other.canonicalKey, node.canonicalKey)
    }

    func testImportedSchemeEndpointsAndHTTP2() throws {
        let scheme = try RuleSchemeParser().parse(
            text: "ruleset=Selected,[]FINAL\ncustom_proxy_group=Selected`select`.*",
            id: "masque-test", name: "Test", summary: "Test")
        let parser = SubscriptionParser()
        let basic = try XCTUnwrap(parser.parse(data: Data(json.utf8)).nodes.first)
        let key = try XCTUnwrap(parser.parse(data: Data(yaml.utf8)).nodes.first)
        XCTAssertEqual(ConfigurationGenerator().generate(nodes: [basic, key], scheme: scheme, target: .singBox).supportedNodeCount, 0)
        let output = ConfigurationGenerator().generate(nodes: [basic, key], scheme: scheme, target: .singBox, supportedKindsOverride: Set(ProxyKind.allCases))
        XCTAssertEqual(output.supportedNodeCount, 1)
        XCTAssertEqual(output.skippedNodeCount, 1)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(output.content.utf8)) as? [String: Any])
        XCTAssertEqual((root["endpoints"] as? [[String: Any]])?.first?["type"] as? String, "masque-client")
        var http2 = basic
        http2.masque?.httpVersion = 2
        http2.tls = false
        http2.alpn = nil
        let rebuilt = try ManualNodeDraft(node: http2).makeNode()
        XCTAssertFalse(rebuilt.tls)
        XCTAssertEqual(rebuilt.masque, http2.masque)
        let shared = ProxyNodeShareLinkGenerator().canonicalLink(for: rebuilt)
        XCTAssertEqual(parser.parse(data: Data(shared.utf8)).nodes.first?.masque?.httpVersion, 2)
        let forced = ConfigurationGenerator().generate(nodes: [key], preset: RulePreset.builtIns[0], target: .surge, supportedKindsOverride: [.masque])
        XCTAssertEqual(forced.supportedNodeCount, 0)
    }

    func testMASQUERemoteDNSDefaultsAndExplicitSettings() throws {
        let parser = SubscriptionParser()
        var node = try XCTUnwrap(parser.parse(data: Data(yaml.utf8)).nodes.first)
        node.masque?.dns = nil
        let generator = ConfigurationGenerator()
        for target: ClientTarget in [.clashApple, .clashVerge, .clashMac, .flClash, .mihomoParty, .clashMi] {
            for content in [generator.generate(nodes: [node], preset: RulePreset.builtIns[0], target: target).content,
                            generator.generateNodeSubscription(nodes: [node], target: target).content] {
                let restored = try XCTUnwrap(parser.parse(data: Data(content.utf8)).nodes.first)
                XCTAssertEqual(restored.masque?.remoteDNSResolve, true, target.name)
                XCTAssertEqual(restored.masque?.dns, ["1.1.1.1", "8.8.8.8"], target.name)
                XCTAssertFalse(content.contains("#🚀 节点选择"))
            }
        }
        XCTAssertFalse(ClientTarget.clash.supports(.masque))
        XCTAssertEqual(generator.generateNodeSubscription(nodes: [node], target: .clash).supportedNodeCount, 0)
        XCTAssertFalse(generator.generateNodeSubscription(nodes: [node], target: .shadowrocket).content.contains("remote-dns-resolve"))
        node.masque?.remoteDNSResolve = false
        node.masque?.dns = ["9.9.9.9"]
        let output = generator.generateNodeSubscription(nodes: [node], target: .clashMi)
        let restored = try XCTUnwrap(parser.parse(data: Data(output.content.utf8)).nodes.first)
        XCTAssertEqual(restored.masque?.remoteDNSResolve, false)
        XCTAssertEqual(restored.masque?.dns, ["9.9.9.9"])
        XCTAssertEqual(try JSONDecoder().decode(ProxyNode.self, from: JSONEncoder().encode(restored)), restored)
        XCTAssertEqual(try ManualNodeDraft(node: restored).makeNode().masque, restored.masque)
        XCTAssertTrue(parser.parse(data: Data((yaml + "\n    remote-dns-resolve: invalid").utf8)).nodes.isEmpty)
    }

    func testShadowrocketMixedNodesOnlyUsesYAMLAndPreservesBothNodes() throws {
        let parser = SubscriptionParser()
        let masque = try XCTUnwrap(parser.parse(data: Data(yaml.utf8)).nodes.first)
        let trojan = try XCTUnwrap(parser.parseURI("trojan://secret@proxy.example.com:443#Trojan"))
        let result = ConfigurationGenerator().generateNodeSubscription(nodes: [masque, trojan], target: .shadowrocket)
        XCTAssertEqual(result.supportedNodeCount, 2)
        XCTAssertTrue(result.content.hasPrefix("proxies:"))
        XCTAssertEqual(parser.parse(data: Data(result.content.utf8)).nodes.count, 2)
        let restored = try XCTUnwrap(parser.parse(data: Data(result.content.utf8)).nodes.first { $0.kind == .masque })
        XCTAssertEqual(restored.masque?.privateKey, masque.masque?.privateKey)
        XCTAssertEqual(restored.masque?.publicKey, masque.masque?.publicKey)
        XCTAssertEqual(restored.masque?.ipv4, masque.masque?.ipv4)
        XCTAssertEqual(restored.udpRelayEnabled, true)
    }

    func testUnknownParametersRejectInsteadOfLosingFields() {
        let parser = SubscriptionParser()
        for suffix in ["    connect-uri: https://other.example.com", "    dialer-proxy: Other", "    network: h3-l4proxy", "    private-key: YWJj", "    ip: invalid"] {
            XCTAssertTrue(parser.parse(data: Data((yaml + "\n" + suffix).utf8)).nodes.isEmpty, suffix)
        }
        for extra in [#", "detour":"other""#, #", "system":true"#, #", "advertise_routes":["0.0.0.0/0"]"#] {
            let modified = json.replacingOccurrences(of: #""version":3"#, with: #""version":3"# + extra)
            let parsed = parser.parse(data: Data(modified.utf8))
            XCTAssertTrue(parsed.nodes.isEmpty)
            XCTAssertEqual(parsed.rejectedLineCount, 1)
        }
    }
}
