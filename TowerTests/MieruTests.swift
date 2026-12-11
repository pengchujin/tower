import XCTest
@testable import Tower

/// mieru is read from mihomo / Stash `type: mieru` and from the simple
/// `mierus://` link, and written to the mihomo family, Stash and Loon (TCP
/// only). Clients without a documented mieru outbound skip it.
final class MieruTests: XCTestCase {
    private let parser = SubscriptionParser()

    private let link = "mierus://alice:s3cret@m.example.com?profile=default"
        + "&port=2012-2022&protocol=UDP&port=8964&protocol=TCP"
        + "&multiplexing=MULTIPLEXING_LOW&handshake-mode=HANDSHAKE_NO_WAIT#日本 mieru"

    // MARK: - Parsing

    func testLinkPrefersTheTCPBinding() throws {
        let node = try XCTUnwrap(parser.parseURI(link))
        XCTAssertEqual(node.kind, .mieru)
        XCTAssertEqual(node.name, "日本 mieru")
        XCTAssertEqual(node.server, "m.example.com")
        XCTAssertEqual(node.port, 8964)
        XCTAssertEqual(node.username, "alice")
        XCTAssertEqual(node.password, "s3cret")
        XCTAssertEqual(node.mieru, MieruOptions(
            transport: "TCP", portRange: nil,
            multiplexing: "MULTIPLEXING_LOW", handshakeMode: "HANDSHAKE_NO_WAIT"
        ))
    }

    func testLinkPortRangeUsesItsFirstPort() throws {
        let node = try XCTUnwrap(parser.parseURI("mierus://a:b@1.2.3.4?profile=p&port=2012-2022&protocol=UDP"))
        XCTAssertEqual(node.port, 2012)
        XCTAssertEqual(node.mieru?.portRange, "2012-2022")
        XCTAssertEqual(node.mieru?.transport, "UDP")
        XCTAssertEqual(node.name, "p")
    }

    func testMalformedLinksAreRejected() {
        for raw in [
            "mierus://a:b@h.example.com?profile=p",                                // no binding
            "mierus://a:b@h.example.com?port=1&protocol=TCP&port=2",               // unpaired
            "mierus://a:b@h.example.com?port=1&protocol=QUIC",                     // unknown transport
            "mierus://a:b@h.example.com?port=2022-2012&protocol=TCP",              // reversed range
            "mierus://a:b@h.example.com?port=70000&protocol=TCP",
            "mierus://a@h.example.com?port=1&protocol=TCP",                        // no password
            "mierus://a:b@h.example.com?port=1&protocol=TCP&multiplexing=MAX",
            "mierus://a:b@h.example.com?port=1&protocol=TCP&mtu=9000",
        ] {
            XCTAssertNil(parser.parseURI(raw), raw)
        }
    }

    func testParsesClashProxies() throws {
        let yaml = """
        proxies:
          - name: "M1"
            type: mieru
            server: 1.2.3.4
            port-range: 2090-2099
            transport: TCP
            username: u
            password: p
            multiplexing: MULTIPLEXING_DEFAULT
            udp: false
          - name: "M2"
            type: mieru
            server: 1.2.3.4
            port: 2999
            port-range: 2090-2099
            username: u
            password: p
          - name: "M3"
            type: mieru
            server: 1.2.3.4
            port: 2999
            transport: KCP
            username: u
            password: p
        """
        let result = parser.parse(data: Data(yaml.utf8))
        XCTAssertEqual(result.nodes.map(\.name), ["M1"])
        let node = try XCTUnwrap(result.nodes.first)
        XCTAssertEqual(node.port, 2090)
        XCTAssertEqual(node.mieru?.portRange, "2090-2099")
        XCTAssertNil(node.mieru?.multiplexing)
        XCTAssertEqual(node.udpRelayEnabled, false)
    }

    // MARK: - Export

    private func node(_ options: MieruOptions = MieruOptions(), port: Int = 8964) -> ProxyNode {
        ProxyNode(kind: .mieru, name: "M", server: "m.example.com", port: port,
                  password: "s3cret", username: "alice", rawURI: "", mieru: options)
    }

    func testMihomoAndStashWriteThePortRange() {
        let options = MieruOptions(transport: "TCP", portRange: "2012-2022",
                                   multiplexing: "MULTIPLEXING_HIGH", handshakeMode: nil, trafficPattern: nil)
        for target in [ClientTarget.clash, .clashMi] {
            let content = ConfigurationGenerator()
                .generate(nodes: [node(options, port: 2012)], preset: RulePreset.builtIns[0], target: target).content
            XCTAssertTrue(content.contains("type: mieru"), target.name)
            XCTAssertTrue(content.contains("port-range: \"2012-2022\"") || content.contains("port-range: 2012-2022"), content)
            XCTAssertFalse(content.contains("port: 2012\n"), target.name)
            XCTAssertTrue(content.contains("transport: TCP"), target.name)
            XCTAssertTrue(content.contains("multiplexing: MULTIPLEXING_HIGH"), target.name)
        }
    }

    func testLoonWritesTCPAndSkipsUDP() {
        let loon = ConfigurationGenerator().generate(nodes: [node()], preset: RulePreset.builtIns[0], target: .loon)
        XCTAssertTrue(loon.content.contains("M = mieru,m.example.com,8964,\"alice\",\"s3cret\""), loon.content)
        XCTAssertEqual(loon.skippedNodeCount, 0)

        var udp = MieruOptions()
        udp.transport = "UDP"
        let skipped = ConfigurationGenerator().generate(nodes: [node(udp)], preset: RulePreset.builtIns[0], target: .loon)
        XCTAssertFalse(skipped.content.contains("= mieru,"))
        XCTAssertEqual(skipped.skippedNodeCount, 1)
    }

    func testClientsWithoutMieruSkipIt() {
        for target in [ClientTarget.surge, .shadowrocket, .singBox, .hiddify, .egern, .karing] {
            XCTAssertFalse(target.supports(.mieru), target.name)
        }
        for target in [ClientTarget.clash, .clashMi, .clashVerge, .loon, .quanx] {
            XCTAssertTrue(target.supports(.mieru), target.name)
        }
    }

    /// Quantumult X sample.conf: TCP only, UDP relay over mieru's own
    /// UDP-over-TCP, no traffic-pattern key.
    func testQuantumultXWritesPlainTCP() {
        let quanx = ConfigurationGenerator().generate(nodes: [node()], preset: RulePreset.builtIns[0], target: .quanx)
        XCTAssertTrue(quanx.content.contains(
            "mieru=m.example.com:8964, username=alice, password=s3cret, udp-relay=true, udp-over-tcp=true, tag=M"
        ), quanx.content)
        XCTAssertEqual(quanx.skippedNodeCount, 0)

        var noUDP = node()
        noUDP.udpRelayEnabled = false
        let tcpOnly = ConfigurationGenerator().generate(nodes: [noUDP], preset: RulePreset.builtIns[0], target: .quanx)
        XCTAssertTrue(tcpOnly.content.contains("password=s3cret, udp-relay=false, tag=M"), tcpOnly.content)

        var udp = MieruOptions(); udp.transport = "UDP"
        var pattern = MieruOptions(); pattern.trafficPattern = "CAESAhgB"
        for options in [udp, pattern] {
            let skipped = ConfigurationGenerator().generate(nodes: [node(options)], preset: RulePreset.builtIns[0], target: .quanx)
            XCTAssertFalse(skipped.content.contains("mieru="), skipped.content)
            XCTAssertEqual(skipped.skippedNodeCount, 1)
        }
    }

    // MARK: - Sharing

    func testShareLinkRoundTrips() throws {
        let original = try XCTUnwrap(parser.parseURI(link))
        let shared = ProxyNodeShareLinkGenerator().link(for: original)
        XCTAssertTrue(shared.hasPrefix("mierus://"), shared)
        let reparsed = try XCTUnwrap(parser.parseURI(shared))
        XCTAssertEqual(reparsed.name, original.name)
        XCTAssertEqual(reparsed.port, original.port)
        XCTAssertEqual(reparsed.username, original.username)
        XCTAssertEqual(reparsed.password, original.password)
        XCTAssertEqual(reparsed.mieru, original.mieru)
    }
}

/// The manual form carries the username, password and transport; editing an
/// imported node keeps what the form cannot show.
final class MieruManualDraftTests: XCTestCase {
    func testManualNodeRoundTrips() throws {
        var draft = ManualNodeDraft()
        draft.applyDefaults(for: .mieru)
        draft.name = "M"
        draft.server = "m.example.com"
        draft.port = "8964"
        draft.username = "alice"
        draft.secret = "s3cret"
        draft.mieruTransport = "UDP"
        let node = try draft.makeNode()
        XCTAssertEqual(node.username, "alice")
        XCTAssertEqual(node.password, "s3cret")
        XCTAssertEqual(node.mieru?.transport, "UDP")
        XCTAssertTrue(node.rawURI.hasPrefix("mierus://"), node.rawURI)

        draft.username = ""
        XCTAssertThrowsError(try draft.makeNode())
    }

    func testEditingKeepsImportedOptions() throws {
        let imported = try XCTUnwrap(SubscriptionParser().parseURI(
            "mierus://a:b@h.example.com?profile=p&port=2012-2022&protocol=TCP&multiplexing=MULTIPLEXING_HIGH"
        ))
        var draft = ManualNodeDraft(node: imported)
        draft.name = "Renamed"
        let kept = try draft.makeNode()
        XCTAssertEqual(kept.mieru?.portRange, "2012-2022")
        XCTAssertEqual(kept.mieru?.multiplexing, "MULTIPLEXING_HIGH")

        draft.port = "3000"
        XCTAssertNil(try draft.makeNode().mieru?.portRange)
    }
}
