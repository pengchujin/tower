import XCTest
@testable import Tower

final class AuditFixes20261211Tests: XCTestCase {

    private var defaultPreset: RulePreset {
        RulePreset.builtIns[0]
    }

    private func makeNode(
        name: String,
        kind: ProxyKind,
        server: String = "example.com",
        port: Int = 443,
        cipher: String? = nil,
        password: String? = nil,
        uuid: String? = nil,
        username: String? = nil,
        transport: String? = nil,
        plugin: String? = nil,
        shadowTLS: ShadowTLSOptions? = nil,
        trustTunnel: TrustTunnelOptions? = nil,
        mieru: MieruOptions? = nil,
        tls: Bool = false,
        sni: String? = nil,
        hostHeader: String? = nil,
        path: String? = nil,
        alpn: String? = nil,
        realityPublicKey: String? = nil,
        realityShortID: String? = nil,
        fingerprint: String? = nil,
        flow: String? = nil,
        skipCertificateVerification: Bool = false,
        obfs: String? = nil,
        obfsParam: String? = nil,
        version: Int? = nil,
        udpRelayEnabled: Bool? = nil,
        upMbps: Int? = nil,
        downMbps: Int? = nil
    ) -> ProxyNode {
        ProxyNode(
            kind: kind,
            name: name,
            server: server,
            port: port,
            cipher: cipher,
            password: password,
            uuid: uuid,
            username: username,
            transport: transport,
            plugin: plugin,
            shadowTLS: shadowTLS,
            tls: tls,
            sni: sni,
            hostHeader: hostHeader,
            path: path,
            alpn: alpn,
            realityPublicKey: realityPublicKey,
            realityShortID: realityShortID,
            fingerprint: fingerprint,
            flow: flow,
            skipCertificateVerification: skipCertificateVerification,
            obfs: obfs,
            obfsParam: obfsParam,
            version: version,
            udpRelayEnabled: udpRelayEnabled,
            upMbps: upMbps,
            downMbps: downMbps,
            rawURI: "",
            trustTunnel: trustTunnel,
            mieru: mieru
        )
    }

    // MARK: - LocalNodeImport (P0 Edit Round-Trip Regressions)

    func testEditingShadowsocksWithShadowTLSPreservesExportability() throws {
        let original = makeNode(
            name: "SS ShadowTLS",
            kind: .shadowsocks,
            server: "ss.example.com",
            port: 443,
            cipher: "aes-256-gcm",
            password: "ss-password",
            plugin: "shadow-tls",
            shadowTLS: ShadowTLSOptions(
                version: 3,
                host: "gateway.icloud.com",
                password: "stls-password"
            )
        )

        var draft = ManualNodeDraft(node: original)
        draft.name = "SS ShadowTLS Renamed"
        let edited = try draft.makeNode()

        XCTAssertEqual(edited.name, "SS ShadowTLS Renamed")
        XCTAssertEqual(edited.shadowTLS, original.shadowTLS)
        XCTAssertNil(edited.obfs, "Editing SS+ShadowTLS must not inject obfs=\"none\"")
        XCTAssertNil(edited.obfsParam)
        XCTAssertFalse(edited.tls)

        let generator = ConfigurationGenerator()
        for target: ClientTarget in [.surge, .clashMi, .singBox, .loon, .egern] {
            let generated = generator.generate(nodes: [edited], preset: defaultPreset, target: target)
            XCTAssertEqual(
                generated.supportedNodeCount, 1,
                "Edited SS+ShadowTLS node must remain exportable to \(target)"
            )
        }
    }

    func testEditingVLESSRealityWithXHTTPSucceedsAndPreservesTransport() throws {
        let original = makeNode(
            name: "VLESS XHTTP Reality",
            kind: .vless,
            server: "vless.example.com",
            port: 443,
            uuid: "11111111-1111-1111-1111-111111111111",
            transport: "xhttp",
            tls: true,
            sni: "www.apple.com",
            hostHeader: "cdn.example.com",
            path: "/xhttp",
            realityPublicKey: "abc1234567890",
            realityShortID: "01ab",
            fingerprint: "chrome"
        )

        var draft = ManualNodeDraft(node: original)
        draft.name = "VLESS XHTTP Reality Renamed"
        let edited = try draft.makeNode()

        XCTAssertEqual(edited.name, "VLESS XHTTP Reality Renamed")
        XCTAssertEqual(edited.transport, "xhttp")
        XCTAssertEqual(edited.realityPublicKey, "abc1234567890")
        XCTAssertEqual(edited.path, "/xhttp")
    }

    func testEditingHysteria1DoesNotInjectSSRDefaults() throws {
        let original = makeNode(
            name: "Hysteria 1",
            kind: .hysteria,
            server: "hy1.example.com",
            port: 443,
            password: "auth-password",
            tls: true,
            sni: "hy1.example.com",
            upMbps: 50,
            downMbps: 200
        )

        var draft = ManualNodeDraft(node: original)
        draft.name = "Hysteria 1 Renamed"
        let edited = try draft.makeNode()

        XCTAssertNil(edited.protocolName, "Editing Hysteria 1 must not inject SSR protocolName=\"origin\"")
        XCTAssertNil(edited.obfs, "Editing Hysteria 1 must not inject obfs=\"none\"")
    }

    func testEditingTLSNodeCanDisableTLSAndSwitchingKindClearsStaleFields() throws {
        let original = makeNode(
            name: "VLESS TLS",
            kind: .vless,
            server: "vless.example.com",
            port: 443,
            uuid: "11111111-1111-1111-1111-111111111111",
            tls: true,
            flow: "xtls-rprx-vision"
        )

        var draft = ManualNodeDraft(node: original)
        draft.security = "none"
        let disabledTLS = try draft.makeNode()
        XCTAssertFalse(disabledTLS.tls, "Setting security to none must actually turn off TLS")

        draft.applyDefaults(for: .vmess)
        XCTAssertEqual(draft.flow, "", "Switching from VLESS to VMess must clear flow")
        draft.secret = "11111111-1111-1111-1111-111111111111"
        let switched = try draft.makeNode()
        XCTAssertNil(switched.flow, "Non-VLESS nodes must not carry VLESS flow")

        var ssDraft = ManualNodeDraft(node: original)
        ssDraft.applyDefaults(for: .shadowsocks)
        XCTAssertEqual(ssDraft.security, "none")
        XCTAssertFalse(ssDraft.tls)
    }

    // MARK: - RuleSchemeSourceSanitizer & RuleSchemeParser & RuleSchemeRepository

    func testSanitizerStripsSensitiveSectionsAndResistsBracketKeyValuesAndComments() throws {
        let surgeConfig = """
        #!MANAGED-CONFIG https://airport.example.com/sub?token=secret interval=86400
        [General]
        dns-server = 223.5.5.5
        http-api = secret-pass@127.0.0.1:6171
        [Proxy] # inline comment
        [HK] Node = ss, 1.2.3.4, 443, encrypt-method=aes-256-gcm, password=[abc]
        [Tailscale home]
        auth-key = tskey-auth-secret
        [WireGuard\tvpn]
        private-key = secret-wg-key
        [MITM]
        ca-passphrase = secret-ca
        ca-p12 = MIIK...
        [Proxy Group]
        Proxy = select, DIRECT
        [Rule]
        FINAL,Proxy
        """

        let sanitized = try XCTUnwrap(RuleSchemeSourceSanitizer.persistableText(surgeConfig))
        XCTAssertFalse(sanitized.contains("#!MANAGED-CONFIG"))
        XCTAssertFalse(sanitized.contains("http-api"))
        XCTAssertFalse(sanitized.contains("secret-pass"))
        XCTAssertFalse(sanitized.contains("[HK] Node"))
        XCTAssertFalse(sanitized.contains("password=[abc]"))
        XCTAssertFalse(sanitized.contains("tskey-auth-secret"))
        XCTAssertFalse(sanitized.contains("secret-wg-key"))
        XCTAssertFalse(sanitized.contains("secret-ca"))
        XCTAssertTrue(sanitized.contains("dns-server = 223.5.5.5"))
        XCTAssertTrue(sanitized.contains("[Proxy Group]"))
        XCTAssertTrue(sanitized.contains("FINAL,Proxy"))
    }

    func testSurgeParserStripsPolicyPathFromGroupMetadataAndHandlesUTF8BOM() throws {
        let surgeConfig = """
        [General]
        dns-server = 223.5.5.5
        doh-server = https://dns.alidns.com/dns-query
        doq-server = quic://dns.alidns.com
        [Proxy Group]
        Proxy = select, policy-path=https://airport.example.com/sub?token=supersecret, update-interval=86400
        [Rule]
        DOMAIN-SUFFIX,example.com,Proxy
        FINAL,Proxy
        """
        var bomData = Data([0xEF, 0xBB, 0xBF])
        bomData.append(Data(surgeConfig.utf8))

        let parser = RuleSchemeParser()
        let scheme = try parser.parse(data: bomData, id: "airport", name: "Airport", summary: "Imported")

        XCTAssertEqual(scheme.groups.count, 1)
        XCTAssertNil(scheme.groups[0].parameters?["policy-path"])
        XCTAssertEqual(scheme.groups[0].parameters?["update-interval"], "86400")
        XCTAssertEqual(
            scheme.networkSettings?.encryptedDNSServers,
            ["https://dns.alidns.com/dns-query", "quic://dns.alidns.com"]
        )
        XCTAssertFalse(scheme.rawConfigurationText?.contains("supersecret") ?? false)

        let generator = ConfigurationGenerator()
        let exported = generator.generate(
            nodes: [makeNode(name: "HK 01", kind: .shadowsocks, server: "1.1.1.1", port: 443, cipher: "aes-256-gcm", password: "p")],
            scheme: scheme,
            target: .surge
        )
        XCTAssertFalse(exported.content.contains("supersecret"))
    }

    func testRuleSchemeParserHandlesSequenceItemBlockScalarAndDNSComment() throws {
        let yaml = """
        dns: # inline comment
          nameserver:
            - 223.5.5.5
        proxy-groups:
          - name: Proxy
            note: |
              line one
              line two
            type: select
            proxies:
              - DIRECT
        rules:
          - MATCH,Proxy
        """
        let parser = RuleSchemeParser()
        let scheme = try parser.parse(data: Data(yaml.utf8), id: "block-scalar", name: "BlockScalar", summary: "Test")

        XCTAssertEqual(scheme.groups.first?.name, "Proxy")
        XCTAssertEqual(scheme.groups.first?.kind, .select)
        XCTAssertEqual(scheme.networkSettings?.dnsServers, ["223.5.5.5"])
    }

    func testRuleSchemeRepositoryStripsTrailingCommentWithApostropheInFallbackPayload() {
        // Unquoted colon in a later line forces the fallback `clashPayloadLines` path.
        let yaml = """
        payload:
          - 'DOMAIN-SUFFIX,example.com' # don't block this
          - "DOMAIN,api.example.com" # user's rule
          - invalid: [unclosed
        """
        let lines = RuleSchemeRepository.sanitizedLines(from: yaml)
        XCTAssertTrue(lines.contains("DOMAIN-SUFFIX,example.com"))
        XCTAssertTrue(lines.contains("DOMAIN,api.example.com"))
    }

    // MARK: - SubscriptionParser & SourceInputDetector & DomainModels

    func testSubscriptionParserDoesNotSplitCommentOrRemarkURLsIntoBogusNodes() {
        let content = """
        # visit https://panel.example.com and https://docs.example.com
        vless://11111111-1111-1111-1111-111111111111@1.1.1.1:443?security=tls#visit https://panel.example.com
        """
        let parsed = SubscriptionParser().parse(data: Data(content.utf8))
        XCTAssertEqual(parsed.nodes.count, 1)
        XCTAssertEqual(parsed.nodes.first?.kind, .vless)
    }

    func testSubscriptionParserSupportsHysteriaShortSchemeAndUTF8BOM() {
        let hyLink = "\u{FEFF}hy://1.2.3.4:443?auth=secret&upmbps=50&downmbps=100#HY1"
        let parser = SubscriptionParser()
        let direct = parser.parseURI(hyLink)
        XCTAssertEqual(direct?.kind, .hysteria)

        let base64 = Data("hy://1.2.3.4:443?auth=secret&upmbps=50&downmbps=100#HY1".utf8).base64EncodedString()
        let fromBase64 = parser.parse(data: Data(base64.utf8))
        XCTAssertEqual(fromBase64.nodes.count, 1)
        XCTAssertEqual(fromBase64.nodes.first?.kind, .hysteria)

        let detector = SourceInputDetector()
        XCTAssertEqual(detector.detect(hyLink), .node(.hysteria))
    }

    func testSourceInputDetectorHandlesMixedSubscriptionAndNodePaste() {
        let detector = SourceInputDetector()
        let mixed = """
        https://sub.example.com/api/v1/client/subscribe?token=abc123
        ss://YWVzLTI1Ni1nY206cGFzc3dvcmQ=@1.2.3.4:8388#HK01
        """
        XCTAssertEqual(detector.subscriptionURLs(mixed), ["https://sub.example.com/api/v1/client/subscribe?token=abc123"])
        XCTAssertEqual(detector.detect(mixed), .node(.shadowsocks))
        XCTAssertFalse(detector.nonSubscriptionContent(mixed).contains("sub.example.com"))

        let labeledSubscription = """
        我的主力订阅
        https://sub.example.com/api/v1/client/subscribe?token=abc123
        """
        XCTAssertEqual(detector.detect(labeledSubscription), .subscription)

        let basicAuthSubscription = "https://user:pass@sub.example.com/?token=abc123"
        XCTAssertEqual(detector.detect(basicAuthSubscription), .subscription)
    }

    func testSubscriptionParserClashBlockXHTTPOptsHeadersAndRejection() {
        let expressibleYAML = """
        proxies:
          - name: VLESS XHTTP Host
            type: vless
            server: example.com
            port: 443
            uuid: 11111111-1111-1111-1111-111111111111
            tls: true
            network: xhttp
            xhttp-opts:
              path: /x
              headers:
                Host: cdn.example.com
        """
        let parsedExpressible = SubscriptionParser().parse(data: Data(expressibleYAML.utf8))
        XCTAssertEqual(parsedExpressible.nodes.count, 1)
        XCTAssertEqual(parsedExpressible.nodes.first?.hostHeader, "cdn.example.com")

        let customHeaderYAML = """
        proxies:
          - name: VLESS XHTTP Custom
            type: vless
            server: example.com
            port: 443
            uuid: 11111111-1111-1111-1111-111111111111
            tls: true
            network: xhttp
            xhttp-opts:
              path: /x
              headers:
                X-Custom: secret
        """
        let parsedCustom = SubscriptionParser().parse(data: Data(customHeaderYAML.utf8))
        XCTAssertEqual(parsedCustom.nodes.count, 0, "Block xhttp-opts custom headers must be rejected")
        XCTAssertEqual(parsedCustom.rejectedLineCount, 1)
    }

    func testSubscriptionParserMieruEmptyPortRangeAndZeroPortWithRange() {
        let yaml = """
        proxies:
          - name: Mieru Empty Range
            type: mieru
            server: m1.example.com
            port: 2012
            port-range: ""
            transport: TCP
            username: alice
            password: secret
          - name: Mieru Zero Port With Range
            type: mieru
            server: m2.example.com
            port: 0
            port-range: 2012-2022
            transport: TCP
            username: alice
            password: secret
        """
        let parsed = SubscriptionParser().parse(data: Data(yaml.utf8))
        XCTAssertEqual(parsed.nodes.count, 2)
        XCTAssertEqual(parsed.nodes[0].port, 2012)
        XCTAssertNil(parsed.nodes[0].mieru?.portRange)
        XCTAssertEqual(parsed.nodes[1].port, 2012)
        XCTAssertEqual(parsed.nodes[1].mieru?.portRange, "2012-2022")
    }

    func testSubscriptionParserAllowsCaseInsensitiveAllowInsecureAndFourDigitBase64Reserved() {
        let uri = "trojan://secret@example.com:443?allowInsecure=TRUE#TR"
        let node = SubscriptionParser().parseURI(uri)
        XCTAssertEqual(node?.skipCertificateVerification, true)

        // Base64 "1234" decodes to 3 valid bytes [215, 109, 248]
        let wgYAML = """
        proxies:
          - name: WG Base64 Digits
            type: wireguard
            server: wg.example.com
            port: 51820
            ip: 10.0.0.2/32
            private-key: AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=
            public-key: BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=
            reserved: "1234"
        """
        let parsed = SubscriptionParser().parse(data: Data(wgYAML.utf8))
        XCTAssertEqual(parsed.nodes.first?.wireGuardReserved, "215,109,248")
    }

    func testSubscriptionUsageRejectsInfiniteExpire() {
        let usage = SubscriptionUsage.parse(header: "upload=10; download=20; total=100; expire=inf")
        XCTAssertNotNil(usage)
        XCTAssertNil(usage?.expiresAt)
    }

    func testExportFilePresentationSanitizesLeadingDotsAndTailnetLineSeparators() {
        let profile = ExportFilePresentation.profileName("...hidden.profile")
        XCTAssertFalse(profile.hasPrefix("."))
        XCTAssertEqual(profile, "hidden.profile")

        let tailnet = TailnetConnection(name: "Home\u{2028}Lab\u{2029}Net")
        XCTAssertFalse(tailnet.policyName.contains("\u{2028}"))
        XCTAssertFalse(tailnet.policyName.contains("\u{2029}"))
    }

    // MARK: - ConfigurationGenerator, SingBoxDNSPolicy & RoutingRuleSyntax

    func testRealityWithTLSFalseEmitsTLSInClashAndSingBox() throws {
        let node = makeNode(
            name: "VLESS Reality",
            kind: .vless,
            server: "reality.example.com",
            port: 443,
            uuid: "11111111-1111-1111-1111-111111111111",
            tls: false,
            sni: "www.apple.com",
            realityPublicKey: "pubkey123",
            realityShortID: "abcd",
            fingerprint: "Chrome"
        )
        let generator = ConfigurationGenerator()

        let clash = generator.generate(nodes: [node], preset: defaultPreset, target: .clashMi).content
        XCTAssertTrue(clash.contains("tls: true"))
        XCTAssertTrue(clash.contains("public-key: \"pubkey123\""))

        let singBoxContent = generator.generate(nodes: [node], preset: defaultPreset, target: .singBox).content
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(singBoxContent.utf8)) as? [String: Any])
        let outbounds = try XCTUnwrap(json["outbounds"] as? [[String: Any]])
        let vless = try XCTUnwrap(outbounds.first { ($0["tag"] as? String) == "VLESS Reality" })
        let tls = try XCTUnwrap(vless["tls"] as? [String: Any])
        XCTAssertEqual(tls["enabled"] as? Bool, true)
        let utls = try XCTUnwrap(tls["utls"] as? [String: Any])
        XCTAssertEqual(utls["fingerprint"] as? String, "chrome", "Uppercase fingerprint must be normalized to lowercase")
    }

    func testSingBoxNormalizesInvalidUTLSFingerprintForRealityAndShadowTLS() throws {
        let realityNode = makeNode(
            name: "Reality Weird FP",
            kind: .vless,
            server: "r.example.com",
            port: 443,
            uuid: "11111111-1111-1111-1111-111111111111",
            tls: true,
            sni: "www.apple.com",
            realityPublicKey: "pubkey123",
            fingerprint: "custom-invalid-fp"
        )
        let shadowTLSNode = makeNode(
            name: "SS STLS Weird FP",
            kind: .shadowsocks,
            server: "s.example.com",
            port: 443,
            cipher: "aes-256-gcm",
            password: "pass",
            plugin: "shadow-tls",
            shadowTLS: ShadowTLSOptions(version: 3, host: "www.apple.com", password: "stls"),
            fingerprint: "custom-invalid-fp"
        )
        let generator = ConfigurationGenerator()
        let content = generator.generate(nodes: [realityNode, shadowTLSNode], preset: defaultPreset, target: .singBox).content
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(content.utf8)) as? [String: Any])
        let outbounds = try XCTUnwrap(json["outbounds"] as? [[String: Any]])

        let realityOut = try XCTUnwrap(outbounds.first { ($0["tag"] as? String) == "Reality Weird FP" })
        let realityTLS = try XCTUnwrap(realityOut["tls"] as? [String: Any])
        let realityUTLS = try XCTUnwrap(realityTLS["utls"] as? [String: Any])
        XCTAssertEqual(realityUTLS["fingerprint"] as? String, "chrome")

        let stlsOut = try XCTUnwrap(outbounds.first { ($0["type"] as? String) == "shadowtls" })
        let stlsTLS = try XCTUnwrap(stlsOut["tls"] as? [String: Any])
        XCTAssertNil(stlsTLS["utls"], "Invalid uTLS fingerprint on ShadowTLS must be omitted")
    }

    func testSingBoxDNSPolicyPlacesGlobalModeBeforeResolveAndProjectsRegexAndWildcard() throws {
        let scheme = RuleScheme(
            id: "regex-dns",
            name: "RegexDNS",
            summary: "Test",
            groups: [
                RuleSchemeGroup(name: "Proxy", kind: .select, members: [.nodePattern(".*")]),
                RuleSchemeGroup(name: "DirectFirst", kind: .select, members: [.reference("DIRECT"), .reference("Proxy")])
            ],
            rulesets: [
                RuleSchemeRuleset(groupName: "DIRECT", resource: .inline("DOMAIN-WILDCARD,*.corp.example")),
                RuleSchemeRuleset(groupName: "DIRECT", resource: .inline("DOMAIN-REGEX,^internal-[0-9]+\\.example\\.com$")),
                RuleSchemeRuleset(groupName: "DirectFirst", resource: .inline("FINAL"))
            ]
        )
        let node = makeNode(name: "HK 01", kind: .shadowsocks, server: "1.2.3.4", port: 443, cipher: "aes-256-gcm", password: "p")
        let generator = ConfigurationGenerator()
        let content = generator.generate(
            nodes: [node],
            scheme: scheme,
            target: .singBox
        ).content
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(content.utf8)) as? [String: Any])
        let route = try XCTUnwrap(json["route"] as? [String: Any])
        let routeRules = try XCTUnwrap(route["rules"] as? [[String: Any]])
        let globalIndex = try XCTUnwrap(routeRules.firstIndex { ($0["clash_mode"] as? String) == "全局代理" })
        let resolveIndex = try XCTUnwrap(routeRules.firstIndex { ($0["action"] as? String) == "resolve" })
        XCTAssertLessThan(globalIndex, resolveIndex, "Global mode route must precede resolve action")

        let dns = try XCTUnwrap(json["dns"] as? [String: Any])
        let dnsRules = try XCTUnwrap(dns["rules"] as? [[String: Any]])
        let regexValues = dnsRules.flatMap { ($0["domain_regex"] as? [String]) ?? [] }
        XCTAssertTrue(regexValues.contains { $0.contains("corp\\.example") })
        XCTAssertTrue(regexValues.contains { $0.contains("internal-[0-9]+") })
    }

    func testEgernNetworkSectionProtocolGatingSnellObfsAndSnellV6Skip() {
        let snellV5 = makeNode(
            name: "Snell V5",
            kind: .snell,
            server: "snell.example.com",
            port: 443,
            password: "psk",
            obfs: "http",
            obfsParam: "bing.com",
            version: 5
        )
        let snellV6 = makeNode(
            name: "Snell V6",
            kind: .snell,
            server: "snell6.example.com",
            port: 443,
            password: "psk",
            version: 6
        )
        let httpTLS = makeNode(
            name: "HTTPS Proxy",
            kind: .http,
            server: "http.example.com",
            port: 443,
            tls: true,
            skipCertificateVerification: true
        )
        let generator = ConfigurationGenerator()
        let generated = generator.generate(nodes: [snellV5, snellV6, httpTLS], preset: defaultPreset, target: .egern)
        // Egern 2.22.0 added Snell v6 (see Egern222ExportTests).
        XCTAssertEqual(generated.supportedNodeCount, 3)
        XCTAssertEqual(generated.skippedNodeCount, 0)
        XCTAssertTrue(generated.content.contains("ipv6: true"))
        XCTAssertTrue(generated.content.contains("dns:\n"))
        XCTAssertTrue(generated.content.contains("obfs: \"http\""))
        XCTAssertTrue(generated.content.contains("obfs_host: \"bing.com\""))
        XCTAssertTrue(generated.content.contains("Snell V6"))
    }

    func testLoonAndQuanXEncryptedDNSAndQuanXValidation() {
        let scheme = RuleScheme(
            id: "custom-dns",
            name: "CustomDNS",
            summary: "Test",
            groups: [RuleSchemeGroup(name: "Proxy", kind: .select, members: [.nodePattern(".*")])],
            rulesets: [
                RuleSchemeRuleset(groupName: "Proxy", resource: .inline("FINAL"))
            ],
            networkSettings: RuleSchemeNetworkSettings(
                ipv6Enabled: false,
                dnsServers: ["223.5.5.5"],
                encryptedDNSServers: ["https://dns.alidns.com/dns-query", "quic://dns.alidns.com"]
            )
        )
        let vmessALPN = makeNode(
            name: "VMess ALPN",
            kind: .vmess,
            server: "vmess.example.com",
            port: 443,
            uuid: "11111111-1111-1111-1111-111111111111",
            tls: true,
            alpn: "h2,http/1.1"
        )
        let badMieru = makeNode(
            name: "Mieru Comma",
            kind: .mieru,
            server: "m.example.com",
            port: 2012,
            password: "a,b=c",
            username: "user",
            mieru: MieruOptions(transport: "TCP")
        )
        let generator = ConfigurationGenerator()

        let loon = generator.generate(nodes: [vmessALPN], scheme: scheme, target: .loon).content
        XCTAssertTrue(loon.contains("doh-server = https://dns.alidns.com/dns-query"))
        XCTAssertTrue(loon.contains("doq-server = quic://dns.alidns.com"))
        XCTAssertTrue(loon.contains("alpn=\"h2,http/1.1\""))

        let quanx = generator.generate(nodes: [vmessALPN, badMieru], scheme: scheme, target: .quanx)
        XCTAssertEqual(quanx.supportedNodeCount, 1, "QuanX mieru must reject bare delimiter in password")
        XCTAssertEqual(quanx.skippedNodeCount, 1)
        XCTAssertTrue(quanx.content.contains("no-ipv6"))
        XCTAssertTrue(quanx.content.contains("doh-server = https://dns.alidns.com/dns-query"))
        XCTAssertTrue(quanx.content.contains("doq-server = quic://dns.alidns.com"))
    }

    func testSurfboardStrictModeOmitsSurgeOnlyKeysAndCaseInsensitiveRuleOptions() {
        let node = makeNode(name: "SS 01", kind: .shadowsocks, server: "1.2.3.4", port: 443, cipher: "aes-256-gcm", password: "p")
        let generator = ConfigurationGenerator()
        let surfboard = generator.generate(
            nodes: [node],
            preset: defaultPreset,
            target: .surge,
            surgeDialect: .surfboard
        ).content
        XCTAssertFalse(surfboard.contains("hijack-dns ="))
        XCTAssertFalse(surfboard.contains("encrypted-dns-follow-outbound-mode"))

        let rendered = RoutingRuleCapabilities.render(
            "IP-CIDR,1.2.3.0/24,NO-RESOLVE",
            policy: "Proxy",
            target: .surge,
            surfboard: true
        )
        XCTAssertEqual(rendered, "IP-CIDR,1.2.3.0/24,Proxy,NO-RESOLVE")
        XCTAssertNil(
            RoutingRuleCapabilities.render("IP-CIDR,1.2.3.0/24,dns-failed", policy: "Proxy", target: .surge, surfboard: true),
            "Surfboard does not support dns-failed option"
        )
    }

    // MARK: - Transport, Storage, Latency & Cloud Sync

    func testLANSubscriptionTargetResolverDoesNotPercentDecodeRawUserAgent() throws {
        let format = try LANSubscriptionTargetResolver.resolveFormat(
            explicitTarget: nil,
            userAgent: "Clash%20Meta/1.19 (100%25)"
        )
        XCTAssertEqual(format, .clash)
    }

    func testExportFileServicePurgeRemovesDotfiles() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("AuditPurge-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let dotfile = tempDir.appendingPathComponent(".hidden.yaml")
        try Data("secret".utf8).write(to: dotfile)

        let service = ExportFileService(fileManager: fm)
        service.purge(in: tempDir, olderThan: 0, now: Date().addingTimeInterval(5))
        XCTAssertFalse(fm.fileExists(atPath: dotfile.path))
    }

    func testNodeLatencyServiceMarksUDPOnlyProtocolsInapplicableForTCP() async throws {
        let service = NodeLatencyService(
            icmpProbe: { _, _ in 10 },
            tcpProbe: { _, _, _ in 15 }
        )
        let udpNodes = [
            makeNode(name: "MASQUE", kind: .masque, server: "1.1.1.1", port: 443),
            makeNode(name: "Mieru UDP", kind: .mieru, server: "1.1.1.1", port: 443, mieru: MieruOptions(transport: "UDP")),
            makeNode(name: "TrustTunnel QUIC", kind: .trustTunnel, server: "1.1.1.1", port: 443, trustTunnel: TrustTunnelOptions(quic: true))
        ]
        for node in udpNodes {
            let result = try await service.measure(node, mode: .tcp)
            XCTAssertFalse(result.isApplicable, "\(node.name) should not be TCP-probeable")
        }
    }

    func testCloudSnapshotJournalCompactionMergesExistingCompactedIDs() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("AuditJournal-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let preExistingID = UUID().uuidString
        try Data((preExistingID + "\n").utf8).write(to: dir.appendingPathComponent("compacted.txt"))

        let journal = CloudSnapshotJournal(directory: dir)
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let snapshot = AppSnapshot(
            subscriptions: [],
            nodes: [],
            selectedPresetID: defaultPreset.id,
            selectedTarget: .clashMi
        )

        var parentIDs: [String] = []
        let totalCommits = CloudSnapshotJournal.compactionThreshold + 5
        for index in 0..<totalCommits {
            let id = UUID().uuidString
            let isRetained = index >= totalCommits - 1
            let commit = CloudSnapshotJournal.Commit(
                id: id,
                parents: parentIDs,
                snapshot: isRetained ? snapshot : nil
            )
            let ext = isRetained ? "json" : "pruned"
            let data = try encoder.encode(commit)
            try data.write(to: dir.appendingPathComponent("\(id).\(ext)"))
            parentIDs = [id]
        }

        try journal.compact()

        let rawCompacted = try String(contentsOf: dir.appendingPathComponent("compacted.txt"), encoding: .utf8)
        let lines = Set(rawCompacted.split(whereSeparator: \.isNewline).map(String.init))
        XCTAssertTrue(lines.contains(preExistingID), "Compaction must preserve pre-existing compacted IDs")
        XCTAssertGreaterThan(lines.count, 1, "Compaction should also record newly compacted commit IDs")
    }

    /// Several links on one line whose remarks contain spaces: each node keeps
    /// its own remark instead of swallowing the next link (credentials and all).
    func testLineWithSeveralLinksAndSpacedRemarksSplitsPerLink() {
        let credentials = Data("aes-128-gcm:fixture".utf8).base64EncodedString()
        let line = "ss://\(credentials)@a.example.com:8388#HK 01 ss://\(credentials)@b.example.com:8388#JP 02"
        let result = SubscriptionParser().parse(data: Data(line.utf8))
        XCTAssertEqual(result.nodes.map(\.name), ["HK 01", "JP 02"])
        XCTAssertEqual(result.nodes.map(\.server), ["a.example.com", "b.example.com"])
        XCTAssertFalse(result.nodes.contains { $0.name.contains("ss://") })
    }

    /// Egern DNS values go through `yaml()` like every other value.
    func testEgernDNSValuesAreQuoted() {
        let node = makeNode(name: "SS", kind: .shadowsocks, cipher: "aes-128-gcm", password: "pw")
        let content = ConfigurationGenerator().generate(nodes: [node], preset: defaultPreset, target: .egern).content
        let dns = content.components(separatedBy: "\ndns:\n").last ?? ""
        let values = dns.split(separator: "\n").prefix { !$0.hasPrefix("  forward:") }.filter { $0.hasPrefix("    - ") || $0.hasPrefix("      - ") }
        XCTAssertFalse(values.isEmpty, content)
        for value in values { XCTAssertTrue(value.contains("- \""), String(value)) }
    }
}
