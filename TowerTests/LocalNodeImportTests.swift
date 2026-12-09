import XCTest
@testable import Tower

final class LocalNodeImportTests: XCTestCase {
    func testManualEditingPreservesCertificatePin() throws {
        let pin = String(repeating: "AB", count: 32)
        let original = ProxyNode(kind: .trojan, name: "Pin", server: "pin.example.com", port: 443,
                                 password: "test-password", tls: true, certificateFingerprint: pin, rawURI: "")
        let saved = try ManualNodeDraft(node: original).makeNode()
        XCTAssertEqual(saved.certificateFingerprint, pin)
    }

    func testManualCertificatePinValidationAndTLSMode() throws {
        var draft = ManualNodeDraft(kind: .vmess, server: "pin.example.com", port: "443", secret: "test-uuid", security: "tls")
        draft.certificateFingerprint = Array(repeating: "ab", count: 32).joined(separator: ":")
        XCTAssertEqual(try draft.makeNode().certificateFingerprint, String(repeating: "ab", count: 32))
        for invalid in ["chrome", "abc", String(repeating: "GG", count: 32)] {
            draft.certificateFingerprint = invalid
            XCTAssertThrowsError(try draft.makeNode())
        }
        draft.security = "none"
        XCTAssertNil(try draft.makeNode().certificateFingerprint)
        draft.certificateFingerprint = ""
        draft.security = "tls"
        XCTAssertNil(try draft.makeNode().certificateFingerprint)
    }

    func testBatchImportPreservesEveryNodeName() throws {
        let auth = Data("aes-256-gcm:secret".utf8).base64EncodedString()
        let content = """
        ss://\(auth)@hk.example.com:8388#Hong%20Kong
        trojan://secret@jp.example.com:443#Japan
        """

        let result = try LocalNodeImporter().parse(content, preferredName: "Ignored for batch")

        XCTAssertEqual(result.nodes.map(\.name), ["Hong Kong", "Japan"])
        XCTAssertTrue(result.nodes.allSatisfy(\.isLocal))
    }

    func testSingleImportUsesPreferredName() throws {
        let result = try LocalNodeImporter().parse(
            "http://user:password@proxy.example.com:8080#Old",
            preferredName: "Office Proxy"
        )

        XCTAssertEqual(result.nodes.count, 1)
        XCTAssertEqual(result.nodes[0].name, "Office Proxy")
        XCTAssertEqual(result.nodes[0].kind, .http)
    }

    func testManualHTTPNodeSupportsTLSAndCredentials() throws {
        let draft = ManualNodeDraft(
            kind: .http,
            name: "Office HTTPS",
            server: "proxy.example.com",
            port: "8443",
            username: "alice",
            secret: "password",
            tls: true
        )

        let node = try draft.makeNode()

        XCTAssertEqual(node.kind, .http)
        XCTAssertEqual(node.server, "proxy.example.com")
        XCTAssertEqual(node.port, 8443)
        XCTAssertEqual(node.username, "alice")
        XCTAssertEqual(node.password, "password")
        XCTAssertTrue(node.tls)
        XCTAssertTrue(node.rawURI.hasPrefix("https://"))
    }

    func testManualNodeRejectsInvalidPort() {
        let draft = ManualNodeDraft(
            kind: .trojan,
            name: "Broken",
            server: "example.com",
            port: "70000",
            secret: "password"
        )

        XCTAssertThrowsError(try draft.makeNode()) { error in
            XCTAssertEqual(error as? ManualNodeValidationError, .invalidPort)
        }
    }

    func testManualHTTPNodeRejectsAFullURLInTheServerField() {
        let draft = ManualNodeDraft(
            kind: .http,
            server: "https://proxy.example.com",
            port: "443",
            tls: true
        )

        XCTAssertThrowsError(try draft.makeNode()) { error in
            XCTAssertEqual(error as? ManualNodeValidationError, .invalidServer)
        }
    }

    func testManualVLESSRealityPreservesRequiredTransportFields() throws {
        let draft = ManualNodeDraft(
            kind: .vless,
            name: "VLESS Reality",
            server: "edge.example.com",
            port: "443",
            secret: "de305d54-75b4-431b-adb2-eb6b9e546014",
            transport: "grpc",
            tls: true,
            sni: "www.example.com",
            hostHeader: "cdn.example.com",
            path: "tower.Service",
            alpn: "h2",
            realityPublicKey: "server-public-key",
            realityShortID: "0123456789abcdef",
            fingerprint: "chrome",
            flow: "xtls-rprx-vision",
            skipCertificateVerification: true,
            security: "reality"
        )

        let node = try draft.makeNode()

        XCTAssertEqual(node.transport, "grpc")
        XCTAssertEqual(node.sni, "www.example.com")
        XCTAssertEqual(node.hostHeader, "cdn.example.com")
        XCTAssertEqual(node.path, "tower.Service")
        XCTAssertEqual(node.alpn, "h2")
        XCTAssertEqual(node.realityPublicKey, "server-public-key")
        XCTAssertEqual(node.realityShortID, "0123456789abcdef")
        XCTAssertEqual(node.fingerprint, "chrome")
        XCTAssertEqual(node.flow, "xtls-rprx-vision")
        XCTAssertTrue(node.skipCertificateVerification)
        XCTAssertTrue(node.rawURI.contains("security=reality"))
    }

    func testManualShadowsocksRAndSnellExposeProtocolSpecificFields() throws {
        let ssr = try ManualNodeDraft(
            kind: .shadowsocksR,
            server: "ssr.example.com",
            port: "8388",
            secret: "password",
            cipher: "aes-256-cfb",
            protocolName: "auth_aes128_md5",
            protocolParam: "42:user",
            obfs: "tls1.2_ticket_auth",
            obfsParam: "cdn.example.com"
        ).makeNode()
        XCTAssertEqual(ssr.protocolName, "auth_aes128_md5")
        XCTAssertEqual(ssr.protocolParam, "42:user")
        XCTAssertEqual(ssr.obfs, "tls1.2_ticket_auth")
        XCTAssertEqual(ssr.obfsParam, "cdn.example.com")

        let snell = try ManualNodeDraft(
            kind: .snell,
            server: "snell.example.com",
            port: "443",
            secret: "psk",
            obfs: "tls",
            obfsParam: "cdn.example.com",
            version: "4"
        ).makeNode()
        XCTAssertEqual(snell.password, "psk")
        XCTAssertEqual(snell.version, 4)
        XCTAssertEqual(snell.obfs, "tls")
        XCTAssertEqual(snell.obfsParam, "cdn.example.com")
        XCTAssertEqual(try LocalNodeImporter().parse(snell.rawURI).nodes.first?.kind, .snell)
    }

    func testManualHysteria2PreservesOfficialObfuscationFields() throws {
        let node = try ManualNodeDraft(
            kind: .hysteria2,
            server: "hy2.example.com",
            port: "443",
            secret: "authentication-password",
            obfs: "salamander",
            obfsParam: "obfuscation-password"
        ).makeNode()

        XCTAssertEqual(node.obfs, "salamander")
        XCTAssertEqual(node.obfsParam, "obfuscation-password")
        XCTAssertTrue(node.rawURI.contains("obfs=salamander"), node.rawURI)
        XCTAssertTrue(node.rawURI.contains("obfs-password=obfuscation-password"), node.rawURI)
    }

    func testManualAnyTLSPreservesSessionTuning() throws {
        let node = try ManualNodeDraft(
            kind: .anytls,
            server: "anytls.example.com",
            port: "443",
            secret: "password",
            idleSessionCheckInterval: "20",
            idleSessionTimeout: "45",
            minIdleSession: "3"
        ).makeNode()

        XCTAssertEqual(node.idleSessionCheckInterval, 20)
        XCTAssertEqual(node.idleSessionTimeout, 45)
        XCTAssertEqual(node.minIdleSession, 3)
    }

    func testManualRealityRejectsAnIncompatibleTransport() {
        let draft = ManualNodeDraft(
            kind: .vless,
            server: "reality.example.com",
            port: "443",
            secret: "de305d54-75b4-431b-adb2-eb6b9e546014",
            transport: "ws",
            realityPublicKey: "public-key",
            security: "reality"
        )

        XCTAssertThrowsError(try draft.makeNode()) { error in
            XCTAssertEqual(error as? ManualNodeValidationError, .incompatibleRealityTransport)
        }
    }
}

// MARK: - 编辑本地节点不丢表单没有的字段

extension LocalNodeImportTests {
    private func roundTrip(_ node: ProxyNode, rename: String = "改名") throws -> ProxyNode {
        var draft = ManualNodeDraft(node: node)
        draft.name = rename
        return try draft.makeNode(id: node.id)
    }

    func testEditingKeepsPortHoppingAndVLESSEncryption() throws {
        var hy2 = ProxyNode(kind: .hysteria2, name: "H", server: "h.example.com", port: 443,
                            password: "p", tls: true, rawURI: "")
        hy2.portHopping = "443,5000-6000"
        XCTAssertEqual(try roundTrip(hy2).portHopping, "443,5000-6000")

        var vless = ProxyNode(kind: .vless, name: "V", server: "v.example.com", port: 443,
                              uuid: "5d1c3d8f-77b7-45c7-98c7-6fa54d37766e",
                              transport: "xhttp", transportMode: "packet-up", tls: true,
                              path: "/x", fingerprint: "firefox", rawURI: "")
        vless.vlessEncryption = "mlkem768x25519plus.native.0rtt.key"
        let saved = try roundTrip(vless)
        XCTAssertEqual(saved.vlessEncryption, "mlkem768x25519plus.native.0rtt.key")
        XCTAssertEqual(saved.transport, "xhttp")
        XCTAssertEqual(saved.transportMode, "packet-up")
        XCTAssertEqual(saved.fingerprint, "firefox")
        XCTAssertEqual(saved.name, "改名")
    }

    func testEditingKeepsShadowsocksV2RayPluginAndUDP() throws {
        let auth = Data("aes-256-gcm:secret".utf8).base64EncodedString()
        let node = try XCTUnwrap(SubscriptionParser().parseURI(
            "ss://\(auth)@ss.example.com:443?plugin=v2ray-plugin%3Bmode%3Dwebsocket%3Bhost%3Dcdn.example.com%3Bpath%3D%2Fws%3Btls%3Bmux%3D0&udp=1#V2"
        ))
        XCTAssertEqual(node.plugin, "v2ray-plugin")
        let saved = try roundTrip(node)
        XCTAssertEqual(saved.plugin, "v2ray-plugin")
        XCTAssertEqual(saved.pluginMux, false)
        XCTAssertEqual(saved.transport, "ws")
        XCTAssertTrue(saved.tls)
        XCTAssertEqual(saved.hostHeader, "cdn.example.com")
        XCTAssertEqual(saved.path, "/ws")
        XCTAssertEqual(saved.udpRelayEnabled, true)
    }

    func testEditingKeepsSSHAndTrustTunnelExtras() throws {
        var ssh = ProxyNode(kind: .ssh, name: "S", server: "ssh.example.com", port: 22,
                            username: "root", rawURI: "")
        ssh.ssh = SSHOptions(
            privateKey: "-----BEGIN OPENSSH PRIVATE KEY-----\nabc\n-----END OPENSSH PRIVATE KEY-----\n",
            privateKeyPassphrase: "phrase",
            hostKeys: ["ssh-ed25519 AAAA1", "ssh-rsa AAAA2"],
            hostKeyAlgorithms: ["ssh-ed25519"]
        )
        let savedSSH = try roundTrip(ssh)
        XCTAssertEqual(savedSSH.ssh?.privateKeyPassphrase, "phrase")
        XCTAssertEqual(savedSSH.ssh?.hostKeys, ["ssh-ed25519 AAAA1", "ssh-rsa AAAA2"])
        XCTAssertEqual(savedSSH.ssh?.hostKeyAlgorithms, ["ssh-ed25519"])

        var trust = ProxyNode(kind: .trustTunnel, name: "T", server: "tt.example.com", port: 443,
                              password: "p", username: "u", tls: true, udpRelayEnabled: true, rawURI: "")
        trust.trustTunnel = TrustTunnelOptions(quic: true)
        XCTAssertEqual(try roundTrip(trust).udpRelayEnabled, true)
    }

    func testEditedFieldsStillWinOverPreservedOnes() throws {
        var ssh = ProxyNode(kind: .ssh, name: "S", server: "ssh.example.com", port: 22,
                            password: "pw", username: "root", rawURI: "")
        ssh.ssh = SSHOptions(hostKeys: ["ssh-ed25519 OLD1", "ssh-rsa OLD2"])
        var draft = ManualNodeDraft(node: ssh)
        draft.sshHostKey = "ssh-ed25519 NEW"
        XCTAssertEqual(try draft.makeNode().ssh?.hostKeys, ["ssh-ed25519 NEW"])

        // Switching protocol must not drag the old protocol's hidden fields along.
        var hy2 = ProxyNode(kind: .hysteria2, name: "H", server: "h.example.com", port: 443,
                            password: "p", tls: true, rawURI: "")
        hy2.portHopping = "443,5000-6000"
        var switched = ManualNodeDraft(node: hy2)
        switched.applyDefaults(for: .trojan)
        XCTAssertNil(try switched.makeNode().portHopping)

        // A non-REALITY fingerprint is kept, but choosing REALITY uses the form's.
        let vless = ProxyNode(kind: .vless, name: "V", server: "v.example.com", port: 443,
                              uuid: "5d1c3d8f-77b7-45c7-98c7-6fa54d37766e", tls: true,
                              fingerprint: "firefox", rawURI: "")
        var reality = ManualNodeDraft(node: vless)
        reality.security = "reality"
        reality.realityPublicKey = "PBK"
        reality.fingerprint = "safari"
        XCTAssertEqual(try reality.makeNode().fingerprint, "safari")
    }
}
