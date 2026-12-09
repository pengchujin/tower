import XCTest
@testable import Tower

final class SubscriptionParserTests: XCTestCase {
    func testParsesBase64EncodedURIList() throws {
        let auth = Data("chacha20-ietf-poly1305:secret".utf8).base64EncodedString()
        let ss = "ss://\(auth)@hk.example.com:8388#Hong%20Kong"
        let vmessJSON: [String: Any] = [
            "v": "2",
            "ps": "Tokyo",
            "add": "jp.example.com",
            "port": "443",
            "id": "5d1c3d8f-77b7-45c7-98c7-6fa54d37766e",
            "aid": "0",
            "net": "ws",
            "tls": "tls",
            "host": "jp.example.com",
            "path": "/gateway"
        ]
        let vmessData = try JSONSerialization.data(withJSONObject: vmessJSON)
        let vmess = "vmess://\(vmessData.base64EncodedString())"
        let subscription = Data("\(ss)\n\(vmess)".utf8).base64EncodedString()
        let sourceID = UUID()

        let result = SubscriptionParser().parse(data: Data(subscription.utf8), sourceID: sourceID)

        XCTAssertEqual(result.nodes.count, 2)
        XCTAssertEqual(result.nodes.map(\.kind), [.shadowsocks, .vmess])
        XCTAssertEqual(result.nodes[0].name, "Hong Kong")
        XCTAssertEqual(result.nodes[1].transport, "ws")
        XCTAssertTrue(result.nodes.allSatisfy { $0.sourceID == sourceID })
    }

    func testParsesClashInlineAndBlockNodes() {
        let yaml = """
        proxies:
          - { name: "HK SS", type: ss, server: hk.example.com, port: 8388, cipher: aes-256-gcm, password: secret }
          - name: Tokyo Trojan
            type: trojan
            server: jp.example.com
            port: 443
            password: secret
            sni: jp.example.com
        proxy-groups:
          - name: Proxy
        """

        let result = SubscriptionParser().parse(data: Data(yaml.utf8))

        XCTAssertEqual(result.nodes.count, 2)
        XCTAssertEqual(result.nodes[0].name, "HK SS")
        XCTAssertEqual(result.nodes[0].cipher, "aes-256-gcm")
        XCTAssertEqual(result.nodes[1].kind, .trojan)
        XCTAssertEqual(result.nodes[1].sni, "jp.example.com")
    }

    func testParsesShadowrocketProxySectionWithoutTreatingConfigurationURLsAsNodes() throws {
        let configuration = """
        [General]
        encrypted-dns-server = https://resolver.example/dns-query

        [Proxy]
        Hong Kong = ss, hk.example.com, 8388, encrypt-method=aes-128-gcm, password=first-secret, obfs=http, obfs-host=cover.example.com, udp-relay=true
        Japan = ss, jp.example.com, 8389, encrypt-method=aes-128-gcm, password=second-secret, obfs=http, obfs-host=cover.example.com, udp-relay=true

        [URL Rewrite]
        ^https://old.example/path https://new.example/path 302
        """

        let result = SubscriptionParser().parse(data: Data(configuration.utf8))

        XCTAssertEqual(result.nodes.count, 2)
        XCTAssertEqual(result.rejectedLineCount, 0)
        XCTAssertEqual(result.nodes.map(\.kind), [.shadowsocks, .shadowsocks])
        XCTAssertEqual(result.nodes.map(\.name), ["Hong Kong", "Japan"])
        let first = try XCTUnwrap(result.nodes.first)
        XCTAssertEqual(first.server, "hk.example.com")
        XCTAssertEqual(first.port, 8388)
        XCTAssertEqual(first.cipher, "aes-128-gcm")
        XCTAssertEqual(first.password, "first-secret")
        XCTAssertEqual(first.obfs, "http")
        XCTAssertEqual(first.obfsParam, "cover.example.com")
        XCTAssertFalse(result.nodes.contains { $0.kind == .http })
    }

    func testImportsAllNinetyShadowsocksNodesFromShadowrocketProfile() {
        let proxyLines = (1...90).map { index in
            "Node \(index) = ss, node-\(index).example.com, \(8_000 + index), encrypt-method=aes-128-gcm, password=secret-\(index), obfs=http, obfs-host=cover.example.com, udp-relay=true"
        }.joined(separator: "\n")
        let configuration = """
        [General]
        encrypted-dns-server = https://resolver.example/dns-query

        [Proxy]
        \(proxyLines)

        [URL Rewrite]
        ^https://old.example/path https://new.example/path 302
        """

        let result = SubscriptionParser().parse(data: Data(configuration.utf8))

        XCTAssertEqual(result.nodes.count, 90)
        XCTAssertEqual(result.rejectedLineCount, 0)
        XCTAssertTrue(result.nodes.allSatisfy { $0.kind == .shadowsocks })
        XCTAssertFalse(result.nodes.contains { $0.kind == .http })
    }

    func testClashTrojanDefaultsToTLSWhenTheFieldIsOmitted() throws {
        let yaml = """
        proxies:
          - name: Tokyo Trojan
            type: trojan
            server: jp.example.com
            port: 443
            password: secret
            sni: edge.example.com
            skip-cert-verify: false
        """

        let node = try XCTUnwrap(SubscriptionParser().parse(data: Data(yaml.utf8)).nodes.first)

        XCTAssertEqual(node.kind, .trojan)
        XCTAssertTrue(node.tls)
    }

    func testParsesSubStoreShadowrocketJSONLines() {
        let yaml = #"""
        proxies:
          - {"type":"ss","name":"HK, \"Premium\"","server":"hk.example.com","port":8388,"cipher":"aes-256-gcm","password":"secret","udp":true}
          - {"type":"trojan","name":"JP Trojan","server":"jp.example.com","port":443,"password":"secret","sni":"jp.example.com","udp":true}
          - {"type":"vless","name":"US VLESS","server":"us.example.com","port":443,"uuid":"11111111-1111-4111-8111-111111111111","tls":true,"servername":"us.example.com","network":"ws","ws-opts":{"path":"/gateway","headers":{"Host":"cdn.example.com"}},"udp":true}
        """#

        let result = SubscriptionParser().parse(data: Data(yaml.utf8))

        XCTAssertEqual(result.rejectedLineCount, 0)
        XCTAssertEqual(result.nodes.map(\.kind), [.shadowsocks, .trojan, .vless])
        XCTAssertEqual(result.nodes.map(\.name), ["HK, \"Premium\"", "JP Trojan", "US VLESS"])
        XCTAssertEqual(result.nodes[2].transport, "ws")
        XCTAssertEqual(result.nodes[2].path, "/gateway")
        XCTAssertEqual(result.nodes[2].hostHeader, "cdn.example.com")
    }

    func testRejectsUnknownNodeScheme() {
        let result = SubscriptionParser().parse(data: Data("unknown://example.com:443".utf8))
        XCTAssertTrue(result.nodes.isEmpty)
        XCTAssertEqual(result.rejectedLineCount, 1)
    }

    func testParsesBase64SubscriptionContainingOnlyHTTPAndSocksNodes() {
        let links = """
        https://user:password@secure.example.com:443#HTTPS
        socks://user:password@socks.example.com:1080#SOCKS
        """
        let subscription = Data(links.utf8).base64EncodedString()

        let result = SubscriptionParser().parse(data: Data(subscription.utf8))

        XCTAssertEqual(result.nodes.map(\.kind), [.http, .socks5])
        XCTAssertTrue(result.nodes[0].tls)
        XCTAssertEqual(result.nodes[1].username, "user")
    }

    func testParsesHTTPAndHTTPSProxyDefaultPorts() throws {
        let parser = SubscriptionParser()

        let http = try XCTUnwrap(parser.parseURI("http://alice:secret@plain.example.com#HTTP"))
        let https = try XCTUnwrap(parser.parseURI("https://alice:secret@secure.example.com#HTTPS"))

        XCTAssertEqual(http.port, 80)
        XCTAssertFalse(http.tls)
        XCTAssertEqual(https.port, 443)
        XCTAssertTrue(https.tls)
    }

    func testParsesShadowrocketBase64HTTPAndHTTPSLinks() throws {
        let parser = SubscriptionParser()
        let httpAuthority = Data("alice:plain-secret@plain.example.com:8080".utf8)
            .base64EncodedString()
        let httpsAuthority = Data("bob:tls-secret@secure.example.com:8443".utf8)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")

        let http = try XCTUnwrap(
            parser.parseURI("http://\(httpAuthority)?remarks=Office%20HTTP")
        )
        let https = try XCTUnwrap(
            parser.parseURI("https://\(httpsAuthority)?remarks=Office%20HTTPS")
        )

        XCTAssertEqual(http.name, "Office HTTP")
        XCTAssertEqual(http.server, "plain.example.com")
        XCTAssertEqual(http.port, 8080)
        XCTAssertEqual(http.username, "alice")
        XCTAssertEqual(http.password, "plain-secret")
        XCTAssertFalse(http.tls)
        XCTAssertEqual(https.name, "Office HTTPS")
        XCTAssertEqual(https.server, "secure.example.com")
        XCTAssertEqual(https.port, 8443)
        XCTAssertEqual(https.username, "bob")
        XCTAssertEqual(https.password, "tls-secret")
        XCTAssertTrue(https.tls)
    }

    func testDecodesNamesFromPureBase64HTTPSSubscriptionDialects() throws {
        func urlSafeBase64(_ value: String) -> String {
            Data(value.utf8).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
        }

        let queryAuthority = urlSafeBase64("alice:secret@uk.example.com:443")
        let queryName = urlSafeBase64("🇬🇧 London HTTPS")
        let embeddedAuthority = urlSafeBase64(
            "bob:secret@jp.example.com:443#🇯🇵 Tokyo HTTPS"
        )
        let links = [
            "https://\(queryAuthority)?remarks=\(queryName)",
            "https://\(embeddedAuthority)",
            "socks5://carol:secret@sg.example.com:1080#Singapore%20SOCKS",
            "anytls://secret@hk.example.com:443#Hong%20Kong%20AnyTLS"
        ].joined(separator: "\n")
        let subscription = Data(links.utf8).base64EncodedString()

        let result = SubscriptionParser().parse(data: Data(subscription.utf8))

        XCTAssertEqual(result.nodes.count, 4)
        XCTAssertEqual(
            result.nodes.map(\.name),
            ["🇬🇧 London HTTPS", "🇯🇵 Tokyo HTTPS", "Singapore SOCKS", "Hong Kong AnyTLS"]
        )
    }

    func testParsesNestedClashWebSocketOptionsCaseInsensitively() {
        let yaml = """
        proxies:
          - name: Tokyo VMess
            type: vmess
            server: jp.example.com
            port: 443
            uuid: 5d1c3d8f-77b7-45c7-98c7-6fa54d37766e
            alterId: 0
            network: ws
            tls: true
            ws-opts:
              path: /gateway
              headers:
                Host: cdn.example.com
        proxy-groups:
          - name: Proxy
        """

        let result = SubscriptionParser().parse(data: Data(yaml.utf8))

        XCTAssertEqual(result.nodes.count, 1)
        XCTAssertEqual(result.nodes[0].transport, "ws")
        XCTAssertEqual(result.nodes[0].path, "/gateway")
        XCTAssertEqual(result.nodes[0].hostHeader, "cdn.example.com")
        XCTAssertEqual(result.nodes[0].alterID, 0)
    }

    func testKeepsNamedNodesThatShareEndpointAndCredential() {
        let list = """
        trojan://shared-secret@edge.example.com:443?sni=origin.example.com#Hong%20Kong
        trojan://shared-secret@edge.example.com:443?sni=origin.example.com#Tokyo
        """

        let result = SubscriptionParser().parse(data: Data(list.utf8))

        XCTAssertEqual(result.nodes.map(\.name), ["Hong Kong", "Tokyo"])
    }

    func testKeepsNodesThatDifferByRoutingParameters() {
        let list = """
        trojan://shared-secret@edge.example.com:443?sni=hk.example.com#Premium
        trojan://shared-secret@edge.example.com:443?sni=jp.example.com#Premium
        """

        let result = SubscriptionParser().parse(data: Data(list.utf8))

        XCTAssertEqual(result.nodes.map(\.sni), ["hk.example.com", "jp.example.com"])
    }

    func testStillDeduplicatesAnExactlyRepeatedNode() {
        let node = "trojan://shared-secret@edge.example.com:443?sni=origin.example.com#Hong%20Kong"
        let list = [node, node].joined(separator: "\n")

        let result = SubscriptionParser().parse(data: Data(list.utf8))

        XCTAssertEqual(result.nodes.count, 1)
    }

    func testRestoresDistinctRegionalNamesWhenProviderReturnsOnlyTheSameFlag() {
        let list = """
        anytls://secret@edge.hk2.example.com:443#🇭🇰
        anytls://secret@edge.hk3.example.com:443#🇭🇰
        """

        let result = SubscriptionParser().parse(data: Data(list.utf8))

        XCTAssertEqual(result.nodes.map(\.name), ["🇭🇰 香港02", "🇭🇰 香港03"])
    }
}

extension SubscriptionParserTests {
    func testShadowrocketFullProfilePreservesStructuredClashConnectionFields() throws {
        let yaml = """
        proxies:
          - name: VLESS TLS
            type: vless
            server: vless.example.com
            port: 443
            uuid: 11111111-2222-3333-4444-555555555555
            tls: true
            servername: cover.example.com
            fingerprint: aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
            client-fingerprint: chrome
            network: ws
            ws-opts:
              path: /vless
              headers:
                Host: cdn.example.com
          - name: Hysteria2 Hop
            type: hysteria2
            server: hy2.example.com
            port: 443
            ports: 20000-30000
            password: hy2-secret
            sni: cover.example.com
            alpn: [h3]
            fingerprint: bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
          - name: TUIC QUIC
            type: tuic
            server: tuic.example.com
            port: 443
            uuid: 66666666-7777-8888-9999-aaaaaaaaaaaa
            password: tuic-secret
            sni: cover.example.com
            alpn: [h3]
            client-fingerprint: chrome
            congestion-controller: bbr
            udp-relay-mode: native
          - name: AnyTLS TLS
            type: anytls
            server: anytls.example.com
            port: 443
            password: anytls-secret
            sni: cover.example.com
            alpn: [h2, http/1.1]
            client-fingerprint: chrome
        """

        let parsed = SubscriptionParser().parse(data: Data(yaml.utf8))
        XCTAssertEqual(parsed.nodes.count, 4)

        let result = ConfigurationGenerator().generate(
            nodes: parsed.nodes,
            preset: RulePreset.builtIns[0],
            target: .shadowrocket
        )

        // Shadowrocket accepts Clash YAML directly. Keeping the structured
        // representation prevents a lossy conversion into one-line fields.
        XCTAssertTrue(result.content.contains("proxies:"), result.content)
        XCTAssertFalse(result.content.contains("[Proxy]"), result.content)
        XCTAssertTrue(result.content.contains("ports: \"20000-30000\""), result.content)
        XCTAssertEqual(result.content.components(separatedBy: "client-fingerprint: \"chrome\"").count - 1, 3, result.content)
        XCTAssertTrue(result.content.contains("fingerprint: \"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\""), result.content)
        XCTAssertTrue(result.content.contains("fingerprint: \"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\""), result.content)
        XCTAssertTrue(result.content.contains("congestion-controller: \"bbr\""), result.content)
        XCTAssertTrue(result.content.contains("udp-relay-mode: \"native\""), result.content)
        XCTAssertTrue(result.content.contains("ws-opts:"), result.content)
    }

    func testClashYAMLPreservesRealityAndNestedTransportOptions() throws {
        let yaml = """
        proxies:
          - name: "🇯🇵 日本高速 01"
            type: vless
            server: jp.example.com
            port: 443
            uuid: 11111111-1111-1111-1111-111111111111
            tls: true
            network: ws
            servername: jp-sni.example.com
            ws-opts:
              path: /liangxin/jp1
              headers:
                Host: jp-sni.example.com
          - name: "🇭🇰 香港高速 01"
            type: vless
            server: hk.example.com
            port: 36458
            uuid: 22222222-2222-2222-2222-222222222222
            tls: true
            servername: iosapps.itunes.apple.com
            client-fingerprint: chrome
            flow: xtls-rprx-vision
            reality-opts:
              public-key: TestPublicKeyAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
              short-id: 0123456789abcdef
        """

        let parsed = SubscriptionParser().parse(data: Data(yaml.utf8))
        XCTAssertEqual(parsed.nodes.count, 2)

        let websocket = try XCTUnwrap(parsed.nodes.first)
        XCTAssertEqual(websocket.transport, "ws")
        XCTAssertEqual(websocket.exportablePath, "/liangxin/jp1")
        XCTAssertEqual(websocket.hostHeader, "jp-sni.example.com")

        let reality = try XCTUnwrap(parsed.nodes.last)
        XCTAssertTrue(reality.usesReality)
        XCTAssertEqual(reality.realityPublicKey, "TestPublicKeyAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA")
        XCTAssertEqual(reality.realityShortID, "0123456789abcdef")
        XCTAssertEqual(reality.fingerprint, "chrome")
        XCTAssertEqual(reality.flow, "xtls-rprx-vision")

        let stash = ConfigurationGenerator().generate(
            nodes: parsed.nodes,
            preset: RulePreset.builtIns[0],
            target: .clash
        ).content
        XCTAssertTrue(stash.contains("    reality-opts:"), stash)
        XCTAssertTrue(stash.contains("      public-key: \"TestPublicKeyAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA\""), stash)
        XCTAssertTrue(stash.contains("      short-id: \"0123456789abcdef\""), stash)
        XCTAssertTrue(stash.contains("    client-fingerprint: \"chrome\""), stash)
        XCTAssertTrue(stash.contains("    flow: \"xtls-rprx-vision\""), stash)
    }

    func testInlineClashYAMLPreservesRealityAndNestedTransportOptions() throws {
        let yaml = """
        proxies:
          - {name: "Reality inline", type: vless, server: reality.example.com, port: 443, uuid: 11111111-1111-1111-1111-111111111111, tls: true, flow: xtls-rprx-vision, client-fingerprint: chrome, servername: cover.example.com, reality-opts: {public-key: TestPublicKeyAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA, short-id: 0123456789abcdef}}
          - {name: "WebSocket inline", type: vless, server: ws.example.com, port: 443, uuid: 22222222-2222-2222-2222-222222222222, tls: true, network: ws, ws-opts: {path: /liangxin/ws1, headers: {Host: ws-cover.example.com}}}
        """

        let parsed = SubscriptionParser().parse(data: Data(yaml.utf8))
        XCTAssertEqual(parsed.nodes.count, 2)

        let reality = parsed.nodes[0]
        XCTAssertTrue(reality.usesReality)
        XCTAssertEqual(reality.realityPublicKey, "TestPublicKeyAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA")
        XCTAssertEqual(reality.realityShortID, "0123456789abcdef")
        XCTAssertEqual(reality.flow, "xtls-rprx-vision")

        let websocket = parsed.nodes[1]
        XCTAssertEqual(websocket.transport, "ws")
        XCTAssertEqual(websocket.exportablePath, "/liangxin/ws1")
        XCTAssertEqual(websocket.hostHeader, "ws-cover.example.com")
    }
}

// MARK: - 审计回归（订阅/节点导入）

extension SubscriptionParserTests {
    private func ssLine(_ name: String = "SS") -> String {
        let auth = Data("aes-256-gcm:secret".utf8).base64EncodedString()
        return "ss://\(auth)@ss.example.com:8388#\(name)"
    }

    func testUnencodedRemarkWithSpacesIsKeptWhole() {
        let link = "vless://5d1c3d8f-77b7-45c7-98c7-6fa54d37766e@hk.example.com:443?security=tls&type=tcp#🇭🇰 香港 01"
        let result = SubscriptionParser().parse(data: Data(link.utf8))
        XCTAssertEqual(result.nodes.map(\.name), ["🇭🇰 香港 01"])
        XCTAssertEqual(result.rejectedLineCount, 0)
    }

    func testStandaloneSnellAndMASQUELinesWithColonsAreNotDropped() {
        let pin = (0..<32).map { _ in "AB" }.joined(separator: ":")
        let text = """
        IPv6 Snell = snell, 2001:db8::1, 443, psk=secret, version=4
        Edge = masque, masque.example.com, 443, username=alice, password=secret, server-cert-fingerprint-sha256=\(pin)
        """
        let result = SubscriptionParser().parse(data: Data(text.utf8))
        XCTAssertEqual(Set(result.nodes.map(\.kind)), [.snell, .masque])
        XCTAssertEqual(result.nodes.first { $0.kind == .snell }?.server, "2001:db8::1")
        XCTAssertEqual(result.rejectedLineCount, 0)
    }

    func testStatusLineWithSpacesIsReadAsQuota() {
        let text = "STATUS=🚀 ↑:20GB, ↓:97GB, TOT:220GB 💡EXPIRES:2026-08-09\n\(ssLine())"
        let result = SubscriptionParser().parse(data: Data(text.utf8))
        XCTAssertEqual(result.nodes.count, 1)
        XCTAssertEqual(result.status?.totalBytes, 220 * 1_073_741_824)
        XCTAssertEqual(result.rejectedLineCount, 0)
    }

    func testLineWithSeveralLinksIsStillSplit() {
        let text = "\(ssLine("A")) trojan://secret@jp.example.com:443#B"
        let result = SubscriptionParser().parse(data: Data(text.utf8))
        XCTAssertEqual(result.nodes.map(\.name), ["A", "B"])
    }

    func testRemarkMentioningProxiesIsNotReadAsClashYAML() {
        let text = "\(ssLine("A"))\ntrojan://secret@jp.example.com:443#proxies:JP"
        let result = SubscriptionParser().parse(data: Data(text.utf8))
        XCTAssertEqual(result.nodes.count, 2)
    }

    func testByteOrderMarkDoesNotBreakAnyFormat() {
        let yaml = "\u{FEFF}proxies:\n  - { name: HK, type: trojan, server: hk.example.com, port: 443, password: secret }\n"
        let surge = "\u{FEFF}[Proxy]\nHK = ss, hk.example.com, 8388, encrypt-method=aes-256-gcm, password=secret\n"
        let list = "\u{FEFF}\(ssLine())"
        for text in [yaml, surge, list] {
            let result = SubscriptionParser().parse(data: Data(text.utf8))
            XCTAssertEqual(result.nodes.count, 1, text)
            XCTAssertEqual(result.rejectedLineCount, 0, text)
        }
    }

    func testInlineYAMLCommentDoesNotDisableTLS() throws {
        let yaml = """
        proxies:
          - name: "HK # 1"
            type: vmess
            server: hk.example.com
            port: 443 # 端口
            uuid: 5d1c3d8f-77b7-45c7-98c7-6fa54d37766e
            cipher: auto
            tls: true # 开启 TLS
            servername: 'cdn.example.com' # SNI
        """
        let node = try XCTUnwrap(SubscriptionParser().parse(data: Data(yaml.utf8)).nodes.first)
        XCTAssertTrue(node.tls)
        XCTAssertEqual(node.port, 443)
        XCTAssertEqual(node.sni, "cdn.example.com")
        XCTAssertEqual(node.name, "HK # 1")
    }

    func testPlusSignSurvivesInYAMLAndEncodedURINames() {
        let yaml = """
        proxies:
          - { name: Disney+ 10G+, type: trojan, server: hk.example.com, port: 443, password: secret }
        """
        XCTAssertEqual(SubscriptionParser().parse(data: Data(yaml.utf8)).nodes.first?.name, "Disney+ 10G+")
        let parser = SubscriptionParser()
        XCTAssertEqual(parser.parseURI("trojan://secret@hk.example.com:443#Disney%2B")?.name, "Disney+")
        XCTAssertEqual(parser.parseURI("trojan://secret@hk.example.com:443#🇭🇰+HongKong+01")?.name, "🇭🇰 HongKong 01")
        let auth = Data("aes-256-gcm:secret".utf8).base64EncodedString()
        XCTAssertEqual(parser.parseURI("ss://\(auth)@ss.example.com:8388#Netflix%2B")?.name, "Netflix+")
    }

    func testClashHTTPSAndQUICProtocolsDefaultToTLS() {
        let yaml = """
        proxies:
          - { name: H, type: https, server: h.example.com, port: 443, username: u, password: p }
          - { name: Y, type: hysteria2, server: y.example.com, port: 443, password: p }
          - { name: T, type: tuic, server: t.example.com, port: 443, uuid: 5d1c3d8f-77b7-45c7-98c7-6fa54d37766e, password: p }
          - { name: A, type: anytls, server: a.example.com, port: 443, password: p, idle-session-check-interval: 15, idle-session-timeout: 45, min-idle-session: 2 }
          - { name: P, type: http, server: p.example.com, port: 8080 }
        """
        let nodes = SubscriptionParser().parse(data: Data(yaml.utf8)).nodes
        XCTAssertEqual(nodes.map(\.tls), [true, true, true, true, false])
        let anytls = nodes.first { $0.kind == .anytls }
        XCTAssertEqual(anytls?.idleSessionCheckInterval, 15)
        XCTAssertEqual(anytls?.idleSessionTimeout, 45)
        XCTAssertEqual(anytls?.minIdleSession, 2)
    }

    func testClashTrustTunnelKeepsClientRandomAuthKey() {
        let yaml = """
        proxies:
          - name: TT
            type: trusttunnel
            server: tt.example.com
            port: 443
            username: u
            password: p
            client-random-auth-key: 0a1b2c3d
        """
        let node = SubscriptionParser().parse(data: Data(yaml.utf8)).nodes.first
        XCTAssertEqual(node?.trustTunnel?.clientRandomAuthKey, "0a1b2c3d")
    }

    func testClashH2HostListKeepsOneHost() {
        let yaml = """
        proxies:
          - { name: H2, type: vmess, server: h.example.com, port: 443, uuid: 5d1c3d8f-77b7-45c7-98c7-6fa54d37766e, cipher: auto, tls: true, network: h2, h2-opts: {host: ["a.example.com"], path: /h2} }
        """
        let node = SubscriptionParser().parse(data: Data(yaml.utf8)).nodes.first
        XCTAssertEqual(node?.hostHeader, "a.example.com")
        XCTAssertEqual(node?.path, "/h2")
    }

    func testWireGuardPeersBeforeTypeAreStillCounted() {
        let yaml = """
        proxies:
          - name: WG
            peers:
              - server: a.example.com
                port: 51820
                public-key: PUB1
              - server: b.example.com
                port: 51820
                public-key: PUB2
            type: wireguard
            server: a.example.com
            port: 51820
            private-key: PRIV
            ip: 172.16.0.2
        """
        let result = SubscriptionParser().parse(data: Data(yaml.utf8))
        XCTAssertTrue(result.nodes.isEmpty)
        XCTAssertEqual(result.rejectedLineCount, 1)
    }

    func testCredentialContainingColonIsKeptWhole() {
        let parser = SubscriptionParser()
        XCTAssertEqual(parser.parseURI("hy2://user:pass@h.example.com:443?sni=h.example.com#H")?.password, "user:pass")
        XCTAssertEqual(parser.parseURI("hysteria2://user:pass@h.example.com:443#H")?.password, "user:pass")
        XCTAssertEqual(parser.parseURI("trojan://a:b@t.example.com:443#T")?.password, "a:b")
        XCTAssertEqual(parser.parseURI("anytls://a:b@a.example.com:443#A")?.password, "a:b")
        XCTAssertEqual(parser.parseURI("trojan://plain@t.example.com:443#T")?.password, "plain")
    }

    func testShadowsocksTrailingSlashAndCapitalisedPlugin() throws {
        let parser = SubscriptionParser()
        let whole = Data("aes-256-gcm:secret@ss.example.com:8388".utf8).base64EncodedString()
            .replacingOccurrences(of: "=", with: "")
        let node = try XCTUnwrap(parser.parseURI("ss://\(whole)/#Slash"))
        XCTAssertEqual(node.server, "ss.example.com")
        XCTAssertEqual(node.password, "secret")

        let auth = Data("aes-256-gcm:secret".utf8).base64EncodedString()
        let obfs = try XCTUnwrap(parser.parseURI(
            "ss://\(auth)@ss.example.com:8388/?Plugin=obfs-local%3Bobfs%3Dhttp%3Bobfs-host%3Dcover.example.com#Obfs"
        ))
        XCTAssertEqual(obfs.obfs, "http")
        XCTAssertEqual(obfs.obfsParam, "cover.example.com")
        // Unknown plugins must still be rejected whatever the key's case.
        XCTAssertNil(parser.parseURI("ss://\(auth)@ss.example.com:8388/?PLUGIN=kcptun#K"))
    }

    func testShadowsocksRTrailingSlash() throws {
        let password = Data("secret".utf8).base64EncodedString()
        let body = "ssr.example.com:8388:origin:aes-256-cfb:plain:\(password)"
        let encoded = Data(body.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "")
        let node = try XCTUnwrap(SubscriptionParser().parseURI("ssr://\(encoded)/"))
        XCTAssertEqual(node.server, "ssr.example.com")
        XCTAssertEqual(node.password, "secret")
    }

    func testWireGuardBase64ReservedBecomesBytes() {
        let parser = SubscriptionParser()
        let uri = "wireguard://PRIV@162.159.192.1:2408?publickey=PUB&address=172.16.0.2/32&reserved=B/r/#WARP"
        XCTAssertEqual(parser.parseURI(uri)?.wireGuardReserved, "7,250,255")
        XCTAssertEqual(
            parser.parseURI("wireguard://PRIV@162.159.192.1:2408?publickey=PUB&address=172.16.0.2/32&reserved=1,2,3#W")?.wireGuardReserved,
            "1,2,3"
        )
        let yaml = """
        proxies:
          - { name: WARP, type: wireguard, server: 162.159.192.1, port: 2408, private-key: PRIV, public-key: PUB, ip: 172.16.0.2, reserved: "AAEC" }
        """
        XCTAssertEqual(parser.parse(data: Data(yaml.utf8)).nodes.first?.wireGuardReserved, "0,1,2")
    }

    func testV2RayNVMessJSONNormalisesFields() throws {
        let json: [String: Any] = [
            "v": "2", "ps": "V6", "add": "[2001:db8::1]", "port": "443",
            "id": "5d1c3d8f-77b7-45c7-98c7-6fa54d37766e", "aid": "0", "net": "ws",
            "tls": "tls", "sni": "", "host": "", "path": "", "fp": "chrome", "alpn": "h2, http/1.1"
        ]
        let data = try JSONSerialization.data(withJSONObject: json)
        let node = try XCTUnwrap(SubscriptionParser().parseURI("vmess://\(data.base64EncodedString())"))
        XCTAssertEqual(node.server, "2001:db8::1")
        XCTAssertEqual(node.fingerprint, "chrome")
        XCTAssertEqual(node.alpn, "h2,http/1.1")
        XCTAssertNil(node.sni)
        XCTAssertNil(node.hostHeader)
        XCTAssertNil(node.path)
    }

    func testVLESSEncryptionIsDecodedOnce() {
        let node = SubscriptionParser().parseURI(
            "vless://5d1c3d8f-77b7-45c7-98c7-6fa54d37766e@v.example.com:443?security=tls&encryption=mlkem768x25519plus.native.0rtt.ab%2541#V"
        )
        XCTAssertEqual(node?.vlessEncryption, "mlkem768x25519plus.native.0rtt.ab%41")
    }
}
