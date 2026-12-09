import Network
import UIKit
import XCTest
@testable import Tower

final class LANSubscriptionServerTests: XCTestCase {
    @MainActor
    func testAggregatedURLKeepsNodeModeAndReflectsSourceChanges() async throws {
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("tower-node-sub-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let store = PersistenceStore(fileURL: fileURL)
        let first = SubscriptionSource(name: "One", urlString: "https://one.example/sub")
        let second = SubscriptionSource(name: "Two", urlString: "https://two.example/sub")
        let nodes = [first, second].map { source in
            ProxyNode(sourceID: source.id, kind: .shadowsocks, name: source.name,
                server: "\(source.name.lowercased()).example", port: 8388,
                cipher: "aes-128-gcm", password: "test", rawURI: "ss://test")
        }
        try store.save(AppSnapshot(subscriptions: [first, second], nodes: nodes,
            selectedPresetID: AppModel.defaultRuleSchemeID, selectedTarget: .surge))
        let model = AppModel(persistence: store, arguments: [])
        let targets = ClientTarget.allCases.filter { $0.copiesAggregatedSubscription(mode: .nodesOnly) }
        for target in targets { model.setExportContentMode(.nodesOnly, for: target) }
        let reloaded = AppModel(persistence: store, arguments: [])
        for target in targets { XCTAssertEqual(reloaded.exportContentMode(for: target), .nodesOnly) }
        await model.startLANSharing(listenerEnvironment: .loopback)
        defer { model.stopLANSharing() }
        for target in targets {
            let url = try XCTUnwrap(model.lanSubscriptionURL(target: target, contentMode: .nodesOnly))
            let session = URLSession(configuration: .ephemeral)
            defer { session.invalidateAndCancel() }
            let (initial, response) = try await session.data(from: url)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
            let text = String(decoding: initial, as: UTF8.self)
            XCTAssertTrue(text.contains("one.example"))
            XCTAssertTrue(text.contains("two.example"))
            XCTAssertFalse(text.contains("[Rule]"))
            model.setExportContentMode(.fullConfiguration, for: target)
            model.selectedTarget = .clash
            model.setEmbedRemoteSubscriptionLinks(true)
            model.setSubscriptions([second], enabled: false)
            let (updated, _) = try await session.data(from: url)
            let updatedText = String(decoding: updated, as: UTF8.self)
            XCTAssertTrue(updatedText.contains("one.example"))
            XCTAssertFalse(updatedText.contains("two.example"))
            XCTAssertFalse(updatedText.contains("[Rule]"))
            XCTAssertFalse(updatedText.contains("policy-path="))
            XCTAssertEqual(model.lanSubscriptionURL(target: target, contentMode: .nodesOnly), url)
            let fullURL = try XCTUnwrap(model.lanSubscriptionURL(target: target))
            let (full, _) = try await session.data(from: fullURL)
            XCTAssertTrue(String(decoding: full, as: UTF8.self).contains(target.usesClashFormat ? "rules:" : "[Rule]"))
            model.setNode(nodes[0], included: false)
            let (empty, _) = try await session.data(from: url)
            XCTAssertEqual(String(decoding: empty, as: UTF8.self), target.usesClashFormat ? "proxies:\n  []\n" : "")
            model.setNode(nodes[0], included: true)
            model.setExcluded(true, kind: .shadowsocks, for: target)
            let (filtered, _) = try await session.data(from: url)
            XCTAssertEqual(String(decoding: filtered, as: UTF8.self), target.usesClashFormat ? "proxies:\n  []\n" : "")
            model.setExcluded(false, kind: .shadowsocks, for: target)
            model.setSubscriptions([second], enabled: true)
        }
    }

    func testNodeRouteValidatesModeTargetAndTokenBeforeGenerating() {
        for query in ["target=sing-box&content=nodesOnly", "target=surge&content=typo", "target=surge&content=",
                      "target=surge&content=nodesOnly&content=fullConfiguration"] {
            let response = LANSubscriptionHTTPRouter.response(
                request: "GET /sub/test?\(query) HTTP/1.1\r\n\r\n", token: "test",
                nodeConfiguration: { _ in XCTFail("Invalid request"); return self.configuration(for: .surge) },
                formatConfiguration: { _ in XCTFail("Invalid mode must not serve a full profile"); return self.configuration(for: .surge) })
            XCTAssertEqual(response.statusCode, 400)
        }
        for target in [ClientTarget.surge, .surgeMac] {
            let url = try! LANSubscriptionURLBuilder.make(host: "127.0.0.1", port: 1234,
                token: "test", target: target.rawValue, contentMode: .nodesOnly)
            for method in ["GET", "HEAD"] {
                let response = LANSubscriptionHTTPRouter.response(
                    request: "\(method) \(url.path)?\(url.query!) HTTP/1.1\r\n\r\n", token: "test",
                    nodeConfiguration: { client in
                        XCTAssertEqual(client, target)
                        return GeneratedConfiguration(target: client, content: "Node = ss, example.com, 443", supportedNodeCount: 1,
                            skippedNodeCount: 0, ruleCount: 0, contentMode: .nodesOnly, fileExtensionOverride: "txt")
                    }, formatConfiguration: { _ in XCTFail("Node URL cannot return full configuration"); return self.configuration(for: .surge) })
                XCTAssertEqual(response.statusCode, 200)
                XCTAssertTrue(response.headers["Content-Disposition"]?.contains(".txt") == true)
                XCTAssertEqual(response.body.isEmpty, method == "HEAD")
            }
            let denied = LANSubscriptionHTTPRouter.response(
                request: "GET /sub/wrong?target=\(target.rawValue)&content=nodesOnly HTTP/1.1\r\n\r\n", token: "test",
                nodeConfiguration: { _ in XCTFail("Wrong token"); return self.configuration(for: .surge) },
                formatConfiguration: { _ in XCTFail("Wrong token"); return self.configuration(for: .surge) })
            XCTAssertEqual(denied.statusCode, 404)
        }
    }

    func testCopiedMacSubscriptionsKeepExactClientInsteadOfGenericDialect() {
        for target in [ClientTarget.surgeMac, .clashMac] {
            var calledTarget: ClientTarget?
            let response = LANSubscriptionHTTPRouter.response(
                request: "GET /sub/test-token?target=\(target.rawValue) HTTP/1.1\r\n\r\n",
                token: "test-token",
                exactClientConfiguration: { client in
                    calledTarget = client
                    return GeneratedConfiguration(target: client, content: "exact-client", supportedNodeCount: 1, skippedNodeCount: 0, ruleCount: 0)
                },
                formatConfiguration: { format in
                    XCTFail("Copied Mac subscriptions must retain client filters")
                    return GeneratedConfiguration(target: format.generationTarget, content: "wrong", supportedNodeCount: 0, skippedNodeCount: 0, ruleCount: 0)
                }
            )
            XCTAssertEqual(response.statusCode, 200)
            XCTAssertEqual(calledTarget, target)
            XCTAssertEqual(String(decoding: response.body, as: UTF8.self), "exact-client")
        }
    }

    func testProductionLANSharingKeepsAStablePort() {
        XCTAssertEqual(LANSubscriptionListenerEnvironment.fixedWiFiPort, 65_171)
    }

    /// On a phone the pin is what keeps the listener off cellular, where
    /// "local network" would mean the carrier's network rather than the room.
    func testDesktopClientAliases() throws {
        for alias in ["clash-verge", "clashverge", "clashmac"] {
            XCTAssertEqual(try LANSubscriptionTargetResolver.resolveFormat(explicitTarget: alias, userAgent: nil), .clash)
        }
        for agent in ["ClashMac/27", "Clash-Verge/2.5"] {
            XCTAssertEqual(try LANSubscriptionTargetResolver.resolveFormat(explicitTarget: nil, userAgent: agent), .clash)
        }
    }

    func testPhoneListenerStaysPinnedToWiFi() {
        let parameters = LANSubscriptionListenerEnvironment
            .networkListening(pinnedToWiFi: true)
            .parameters()
        XCTAssertEqual(parameters.requiredInterfaceType, .wifi)
    }

    /// The same binary runs on an Apple silicon Mac, which is usually on
    /// Ethernet. Pinning to Wi-Fi there matches no interface, so the listener
    /// hands out an address that nothing on the LAN can open.
    func testMacListenerAcceptsAnyLANInterface() {
        let parameters = LANSubscriptionListenerEnvironment
            .networkListening(pinnedToWiFi: false)
            .parameters()
        XCTAssertNotEqual(parameters.requiredInterfaceType, .wifi)
        XCTAssertEqual(
            parameters.requiredLocalEndpoint,
            .hostPort(
                host: NWEndpoint.Host("0.0.0.0"),
                port: NWEndpoint.Port(rawValue: LANSubscriptionListenerEnvironment.fixedWiFiPort)!
            ),
            "dropping the interface pin must not also drop the fixed LAN port"
        )
    }

    func testExplicitTargetsAndDesktopAliasesResolve() throws {
        let expected: [String: ClientTarget] = [
            "clash": .clashMi,
            "clash-mi": .clashMi,
            "clashmi": .clashMi,
            "karing": .clashMi,
            "openclash": .clashMi,
            "nikki": .clashMi,
            "mihomo": .clashMi,
            "stash": .clash,
            "surge": .surge,
            "surfboard": .surge,
            "shadowrocket": .shadowrocket,
            "loon": .loon,
            "quanx": .quanx,
            "quantumult-x": .quanx,
            "sing-box": .singBox,
            "hiddify": .hiddify,
            "egern": .egern,
            "v2ray": .v2box,
            "v2rayng": .v2box,
            "v2rayn": .v2box,
            "v2box": .v2box
        ]

        for (value, target) in expected {
            XCTAssertEqual(
                try LANSubscriptionTargetResolver.resolve(explicitTarget: value, userAgent: nil),
                target,
                value
            )
        }
    }

    func testSurfboardIsAFirstClassLANFormatUsingItsSurgeCompatibleDialect() throws {
        XCTAssertEqual(
            try LANSubscriptionTargetResolver.resolveFormat(
                explicitTarget: "surfboard",
                userAgent: nil
            ),
            .surfboard
        )
        XCTAssertEqual(LANSubscriptionFormat.surfboard.generationTarget, .surge)
        XCTAssertEqual(LANSubscriptionFormat.surfboard.displayName, "Surfboard")
        XCTAssertTrue(LANSubscriptionFormat.allCases.contains(.surfboard))
    }

    func testSingBoxIsAFirstClassLANFormatSeparateFromHiddify() throws {
        XCTAssertEqual(
            try LANSubscriptionTargetResolver.resolveFormat(
                explicitTarget: "sing-box",
                userAgent: nil
            ),
            .singBox
        )
        XCTAssertEqual(
            try LANSubscriptionTargetResolver.resolveFormat(
                explicitTarget: "hiddify",
                userAgent: nil
            ),
            .hiddify
        )
        XCTAssertEqual(LANSubscriptionFormat.singBox.generationTarget, .singBox)
        XCTAssertTrue(LANSubscriptionFormat.allCases.contains(.singBox))
    }

    func testAutoTargetUsesClientUserAgent() throws {
        let expected: [(String, ClientTarget)] = [
            ("clash.meta", .clashMi),
            ("Stash/3.0", .clash),
            ("OpenClash/v0.46.014", .clashMi),
            ("Nikki/1.6.3", .clashMi),
            ("Clash-Verge/2.3", .clashMi),
            ("Clash Mi/1.0", .clashMi),
            ("Karing/1.2", .clashMi),
            ("Surge iOS/5.14", .surge),
            ("Surfboard/2.33.0", .surge),
            ("Shadowrocket/1997 CFNetwork", .shadowrocket),
            ("Loon/925 CFNetwork", .loon),
            ("Quantumult%20X/1.5", .quanx),
            ("HiddifyNext/2.5 sing-box", .hiddify),
            ("Egern/1.22", .egern),
            ("v2rayNG/2.3.15", .v2box),
            ("v2rayN/7.13.8", .v2box),
            ("V2Box/2.6", .v2box),
            ("NekoBox/Android/1.4.2 (Prefer ClashMeta Format)", .clashMi)
        ]

        for (userAgent, target) in expected {
            XCTAssertEqual(
                try LANSubscriptionTargetResolver.resolve(explicitTarget: "auto", userAgent: userAgent),
                target,
                userAgent
            )
        }
    }

    func testAutomaticRouteKeepsSurfboardDistinctFromSurge() throws {
        XCTAssertEqual(
            try LANSubscriptionTargetResolver.resolveFormat(
                explicitTarget: "auto",
                userAgent: "Surfboard/2.33.0"
            ),
            .surfboard
        )
    }

    func testEveryLANClientUsesBundledOfficialArtwork() {
        for format in LANSubscriptionFormat.allCases {
            XCTAssertNotNil(
                UIImage(named: format.appIconAssetName),
                "\(format.displayName) 缺少官方客户端图标"
            )
        }
    }

    func testClashLANFormatNamesItsCompatibleClientsInUserFacingOrder() {
        XCTAssertEqual(
            LANSubscriptionFormat.clash.displayName,
            "Clash / Clash Verge / ClashMac / Clash Mi / Karing / OpenClash / Nikki"
        )
    }

    func testAutomaticRouteRecognizesOfficialSingBoxUserAgent() throws {
        XCTAssertEqual(
            try LANSubscriptionTargetResolver.resolveFormat(
                explicitTarget: "auto",
                userAgent: "sing-box/1.13.19"
            ),
            .singBox
        )
        XCTAssertEqual(
            try LANSubscriptionTargetResolver.resolveFormat(
                explicitTarget: "auto",
                userAgent: "HiddifyNext/2.5 sing-box"
            ),
            .hiddify,
            "Hiddify must remain distinguishable even though its UA names the sing-box core"
        )
    }

    func testUnknownAutomaticClientIsRejectedInsteadOfReceivingWrongFormat() {
        XCTAssertThrowsError(
            try LANSubscriptionTargetResolver.resolve(
                explicitTarget: "auto",
                userAgent: "Mozilla/5.0"
            )
        ) { error in
            XCTAssertEqual(error as? LANSubscriptionRoutingError, .unknownUserAgent)
        }
    }

    func testRouterRequiresExactPrivateToken() {
        let response = LANSubscriptionHTTPRouter.response(
            request: "GET /sub/wrong?target=clash HTTP/1.1\r\nHost: 192.168.1.2\r\n\r\n",
            token: "private-token",
            formatConfiguration: configuration
        )

        XCTAssertEqual(response.statusCode, 404)
        XCTAssertTrue(response.body.isEmpty)
    }

    func testRouterServesClashConfigurationAndDownloadAlias() {
        for path in [
            "/sub/private-token?target=clash",
            "/download/private-token?target=openclash"
        ] {
            let response = LANSubscriptionHTTPRouter.response(
                request: "GET \(path) HTTP/1.1\r\nHost: 192.168.1.2\r\nUser-Agent: curl/8\r\n\r\n",
                token: "private-token",
                formatConfiguration: configuration
            )

            XCTAssertEqual(response.statusCode, 200, path)
            XCTAssertEqual(String(decoding: response.body, as: UTF8.self), "# clash", path)
            XCTAssertEqual(response.headers["Content-Type"], "application/yaml; charset=utf-8")
            XCTAssertEqual(response.headers["Cache-Control"], "no-store")
            XCTAssertEqual(response.headers["Profile-Update-Interval"], "24")
            XCTAssertEqual(
                response.headers["Content-Disposition"],
                ExportFilePresentation.contentDisposition(
                    fileName: configuration(for: .clash).fileName
                ),
                path
            )
        }
    }

    func testRouterServesSingBoxJSONAsItsOwnLANClient() throws {
        var receivedFormat: LANSubscriptionFormat?
        let response = LANSubscriptionHTTPRouter.response(
            request: "GET /sub/private-token?target=sing-box HTTP/1.1\r\nHost: tower.local\r\n\r\n",
            token: "private-token",
            formatConfiguration: { format in
                receivedFormat = format
                return GeneratedConfiguration(
                    target: format.generationTarget,
                    content: #"{"outbounds":[]}"#,
                    supportedNodeCount: 0,
                    skippedNodeCount: 0,
                    ruleCount: 0
                )
            }
        )

        XCTAssertEqual(response.statusCode, 200)
        XCTAssertEqual(receivedFormat, .singBox)
        XCTAssertEqual(response.headers["X-Tower-Target"], "sing-box")
        XCTAssertEqual(response.headers["Content-Type"], "application/json; charset=utf-8")
        XCTAssertNoThrow(try JSONSerialization.jsonObject(with: response.body))
    }

    /// v2rayNG 2.3.15 imported zero nodes from a Clash profile and every
    /// node from a Base64 share-link list (device test, 2026-11-16).
    @MainActor
    func testV2RayNGGetsShareLinkListInsteadOfBadRequest() async throws {
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("tower-v2ray-sub-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let store = PersistenceStore(fileURL: fileURL)
        let source = SubscriptionSource(name: "One", urlString: "https://one.example/sub")
        let nodes = [
            ProxyNode(sourceID: source.id, kind: .shadowsocks, name: "SS", server: "ss.example", port: 8388,
                      cipher: "aes-128-gcm", password: "test", rawURI: "ss://test"),
            ProxyNode(sourceID: source.id, kind: .trojan, name: "Trojan", server: "trojan.example", port: 443,
                      password: "test", rawURI: "trojan://test@trojan.example:443"),
            ProxyNode(sourceID: source.id, kind: .snell, name: "Snell", server: "snell.example", port: 443,
                      password: "test", rawURI: "")
        ]
        try store.save(AppSnapshot(subscriptions: [source], nodes: nodes,
            selectedPresetID: AppModel.defaultRuleSchemeID, selectedTarget: .surge))
        let model = AppModel(persistence: store, arguments: [])
        await model.startLANSharing(listenerEnvironment: .loopback)
        defer { model.stopLANSharing() }

        let automaticURL = try XCTUnwrap(model.lanSubscriptionURL(format: nil))
        XCTAssertEqual(model.lanSubscriptionURL(format: .v2ray)?.query, "target=v2ray")
        for (url, userAgent) in [(automaticURL, "v2rayNG/2.3.15"),
                                 (try XCTUnwrap(model.lanSubscriptionURL(format: .v2ray)), "Mozilla/5.0")] {
            var request = URLRequest(url: url)
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            let http = try XCTUnwrap(response as? HTTPURLResponse)
            XCTAssertEqual(http.statusCode, 200, userAgent)
            XCTAssertEqual(http.value(forHTTPHeaderField: "X-Tower-Target"), "v2ray")
            XCTAssertEqual(http.value(forHTTPHeaderField: "Content-Type"), "text/plain; charset=utf-8")
            let decoded = try XCTUnwrap(Data(base64Encoded: data).map { String(decoding: $0, as: UTF8.self) })
            let links = decoded.split(separator: "\n").map(String.init)
            XCTAssertEqual(links.count, 2, decoded)
            XCTAssertTrue(links.contains { $0.hasPrefix("ss://") && $0.contains("ss.example") })
            XCTAssertTrue(links.contains { $0.hasPrefix("trojan://") && $0.contains("trojan.example") })
            XCTAssertFalse(decoded.contains("snell"), "V2Box / Xray cannot express Snell")
            XCTAssertFalse(decoded.contains("proxies:"))
        }
    }

    func testV2RayLANFormatMapsToTheV2BoxShareLinkExport() {
        XCTAssertEqual(LANSubscriptionFormat.v2ray.generationTarget, .v2box)
        XCTAssertEqual(LANSubscriptionFormat.v2ray.generationContentMode, .nodesOnly)
        XCTAssertEqual(LANSubscriptionFormat(target: .v2box), .v2ray)
        XCTAssertNil(LANSubscriptionFormat(target: .anywhere))
        for format in LANSubscriptionFormat.allCases where format != .v2ray {
            XCTAssertEqual(format.generationContentMode, .fullConfiguration, format.rawValue)
        }
    }

    /// The LAN sing-box format uses the sing-box target's own table: Snell in,
    /// SSR out, and nothing the generator cannot write an outbound for.
    func testOfficialSingBoxCapabilitiesExcludeSSRButIncludeSnell() {
        XCTAssertNil(LANSubscriptionFormat.singBox.supportedKindsOverride)
        XCTAssertNil(LANSubscriptionFormat.hiddify.supportedKindsOverride)
        XCTAssertTrue(ClientTarget.singBox.supports(.snell))
        XCTAssertFalse(ClientTarget.singBox.supports(.shadowsocksR))
        XCTAssertFalse(ClientTarget.singBox.supports(.trustTunnel))
        XCTAssertEqual(ClientTarget.singBox.supports(.masque), ClientTarget.singBoxSupportsMASQUE)
    }

    /// Audit 三.2: TrustTunnel used to pass the LAN override, land in every
    /// selector's `outbounds` and leave a dangling tag (sing-box: "outbound
    /// not found"); MASQUE reached a 1.14 core that rejects the profile.
    func testLANSingBoxProfileHasNoDanglingTrustTunnelOrMASQUETags() throws {
        let tt = ProxyNode(kind: .trustTunnel, name: "TT", server: "tt.example.com", port: 443, password: "p",
                           username: "u", tls: true, sni: "tt.example.com", rawURI: "",
                           trustTunnel: TrustTunnelOptions(quic: true))
        let masque = try XCTUnwrap(SubscriptionParser().parseURI(
            "MQ = masque, mq.example.com, 443, username=test, password=secret, sni=tls.example.com, alpn=h3"))
        let ss = ProxyNode(kind: .shadowsocks, name: "SS", server: "ss.example.com", port: 8388,
                           cipher: "aes-128-gcm", password: "test", rawURI: "ss://test")
        XCTAssertEqual(masque.kind, .masque)
        let generated = ConfigurationGenerator().generate(
            nodes: [ss, tt, masque],
            preset: RulePreset.builtIns[0],
            target: LANSubscriptionFormat.singBox.generationTarget,
            supportedKindsOverride: LANSubscriptionFormat.singBox.supportedKindsOverride
        )
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(generated.content.utf8)) as? [String: Any])
        let outbounds = object["outbounds"] as? [[String: Any]] ?? []
        let endpoints = object["endpoints"] as? [[String: Any]] ?? []
        let tags = Set((outbounds + endpoints).compactMap { $0["tag"] as? String })
        for outbound in outbounds {
            for member in outbound["outbounds"] as? [String] ?? [] {
                XCTAssertTrue(tags.contains(member), "dangling \(member) in \(outbound["tag"] ?? "")")
            }
        }
        let members = Set(outbounds.flatMap { $0["outbounds"] as? [String] ?? [] })
        XCTAssertFalse(members.contains("TT"))
        XCTAssertFalse(members.contains("MQ"))
        XCTAssertFalse((outbounds + endpoints).contains { ($0["type"] as? String)?.contains("masque") == true })
        XCTAssertTrue(tags.contains("SS"))
    }

    func testRouterSupportsHeadWithoutReturningConfigurationBody() {
        let response = LANSubscriptionHTTPRouter.response(
            request: "HEAD /sub/private-token?target=surge HTTP/1.1\r\nHost: tower.local\r\n\r\n",
            token: "private-token",
            formatConfiguration: configuration
        )

        XCTAssertEqual(response.statusCode, 200)
        XCTAssertTrue(response.body.isEmpty)
        XCTAssertEqual(response.headers["Content-Length"], String("# surge".utf8.count))
    }

    func testAutomaticRouteReadsUserAgentCaseInsensitively() {
        let response = LANSubscriptionHTTPRouter.response(
            request: "GET /sub/private-token?target=auto HTTP/1.1\r\nHost: tower.local\r\nuSeR-aGeNt: clash.meta\r\n\r\n",
            token: "private-token",
            formatConfiguration: configuration
        )

        XCTAssertEqual(response.statusCode, 200)
        XCTAssertEqual(String(decoding: response.body, as: UTF8.self), "# clash")
    }

    func testLANClashPayloadDropsUnsupportedURLRegexRules() {
        let scheme = RuleScheme(
            id: "lan-clash-url-regex",
            name: "LAN Clash",
            summary: "Compatibility regression",
            groups: [
                RuleSchemeGroup(name: "节点选择", kind: .select, members: [.reference("DIRECT")])
            ],
            rulesets: [
                RuleSchemeRuleset(
                    groupName: "节点选择",
                    resource: .inline(#"URL-REGEX,^https?:\/\/www\.amazon\.com\/video\/"#)
                ),
                RuleSchemeRuleset(groupName: "节点选择", resource: .inline("FINAL"))
            ]
        )
        let response = LANSubscriptionHTTPRouter.response(
            request: "GET /sub/private-token?target=auto HTTP/1.1\r\nHost: tower.local\r\nUser-Agent: Clash Mi/1.0\r\n\r\n",
            token: "private-token"
        ) { target in
            ConfigurationGenerator().generate(nodes: [], scheme: scheme, target: target)
        }
        let content = String(decoding: response.body, as: UTF8.self)

        XCTAssertEqual(response.statusCode, 200)
        XCTAssertEqual(response.headers["X-Tower-Target"], ClientTarget.clash.rawValue)
        XCTAssertFalse(content.contains("URL-REGEX"), content)
    }

    func testUnknownUserAgentReturnsActionableBadRequest() {
        let response = LANSubscriptionHTTPRouter.response(
            request: "GET /sub/private-token?target=auto HTTP/1.1\r\nHost: tower.local\r\nUser-Agent: curl/8\r\n\r\n",
            token: "private-token",
            formatConfiguration: configuration
        )

        XCTAssertEqual(response.statusCode, 400)
        XCTAssertTrue(String(decoding: response.body, as: UTF8.self).contains("target="))
    }

    func testSharedURLContainsOnlyLocalEndpointAndAccessToken() throws {
        let sourceURL = "https://airport.example/api/subscribe?token=secret-provider-token"
        let url = try LANSubscriptionURLBuilder.make(
            host: "192.168.1.88",
            port: 25500,
            token: "random-access-token",
            target: nil
        )

        XCTAssertEqual(
            url.absoluteString,
            "http://192.168.1.88:25500/sub/random-access-token?target=auto"
        )
        XCTAssertFalse(url.absoluteString.contains(sourceURL))
        XCTAssertFalse(url.absoluteString.contains("secret-provider-token"))
    }

    func testSingBoxSharedURLUsesStableExplicitTarget() throws {
        let url = try LANSubscriptionURLBuilder.make(
            host: "192.168.1.88",
            port: 65_171,
            token: "random-access-token",
            target: LANSubscriptionFormat.singBox.rawValue
        )

        XCTAssertEqual(
            url.absoluteString,
            "http://192.168.1.88:65171/sub/random-access-token?target=sing-box"
        )
    }

    func testAccessTokenPersistsUntilUserRotatesIt() throws {
        let suiteName = "LANSubscriptionServerTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let first = LANSubscriptionAccessTokenStore.loadOrCreate(defaults: defaults)
        XCTAssertEqual(LANSubscriptionAccessTokenStore.loadOrCreate(defaults: defaults), first)
        XCTAssertGreaterThanOrEqual(first.count, 24)

        let rotated = LANSubscriptionAccessTokenStore.rotate(defaults: defaults)
        XCTAssertNotEqual(rotated, first)
        XCTAssertEqual(LANSubscriptionAccessTokenStore.loadOrCreate(defaults: defaults), rotated)
    }

    func testLoopbackListenerServesGeneratedConfigurationEndToEnd() async throws {
        let server = LANSubscriptionServer(
            token: "private-token",
            listenerEnvironment: .loopback,
            configurationProvider: configuration
        )
        let automaticURL = try await server.start()
        defer { server.stop() }

        var request = URLRequest(url: automaticURL)
        request.setValue("OpenClash/runtime-test", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)

        let http = try XCTUnwrap(response as? HTTPURLResponse)
        XCTAssertEqual(http.statusCode, 200)
        XCTAssertEqual(http.value(forHTTPHeaderField: "X-Tower-Target"), ClientTarget.clash.rawValue)
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "# clash")
    }

    func testListenerWaitsForFragmentedHTTPHeaders() async throws {
        let server = LANSubscriptionServer(token: "fragment-token", listenerEnvironment: .loopback,
                                           configurationProvider: configuration)
        let url = try await server.start()
        defer { server.stop() }
        let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: UInt16(url.port!))!, using: .tcp)
        defer { connection.cancel() }
        let received = expectation(description: "Complete response after second header fragment")
        let queue = DispatchQueue(label: "tower.test.fragmented-http")
        connection.start(queue: queue)
        connection.send(content: Data("GET \(url.path) HTTP/1.1\r\nHost: localhost\r\n".utf8), completion: .contentProcessed { _ in
            queue.asyncAfter(deadline: .now() + 0.1) {
                connection.send(content: Data("User-Agent: ClashMac/27\r\n\r\n".utf8), completion: .contentProcessed { _ in })
            }
        })
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, error in
            XCTAssertNil(error)
            XCTAssertTrue(String(decoding: data ?? Data(), as: UTF8.self).hasPrefix("HTTP/1.1 200 OK"))
            received.fulfill()
        }
        await fulfillment(of: [received], timeout: 5)
    }

    // MARK: - Audit 四.3 / 五.1: timeouts, limits and shutdown

    /// The 10-second header timer used to keep running after the head was
    /// read, so a generation slower than it cut off the response mid-flight.
    func testHeaderTimeoutDoesNotCutOffASlowConfiguration() async throws {
        let server = LANSubscriptionServer(token: "slow-token", listenerEnvironment: .loopback, headerTimeout: 0.3) { format in
            try? await Task.sleep(for: .milliseconds(900))
            return GeneratedConfiguration(target: format.generationTarget, content: "# slow \(format.rawValue)",
                                          supportedNodeCount: 1, skippedNodeCount: 0, ruleCount: 0)
        }
        let url = try await server.start()
        defer { server.stop() }
        var request = URLRequest(url: url)
        request.setValue("OpenClash/runtime-test", forHTTPHeaderField: "User-Agent")
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "# slow clash")
    }

    /// A client that never finishes its request head is still closed by the timer.
    func testIdleConnectionIsClosedAfterTheHeaderTimeout() async throws {
        let server = LANSubscriptionServer(token: "idle-token", listenerEnvironment: .loopback, headerTimeout: 0.3,
                                           configurationProvider: configuration)
        let url = try await server.start()
        defer { server.stop() }
        let client = RawHTTPClient(port: UInt16(url.port!))
        defer { client.cancel() }
        try await client.send(Data("GET \(url.path) HTTP/1.1\r\n".utf8))
        try await waitUntil { server.openConnectionCount == 1 }
        let reply = try await client.readToEnd(timeout: 5)
        XCTAssertTrue(reply.data.isEmpty)
        try await waitUntil { server.openConnectionCount == 0 }
    }

    func testConnectionsBeyondTheLimitAreRefused() async throws {
        let server = LANSubscriptionServer(token: "limit-token", listenerEnvironment: .loopback, connectionLimit: 1,
                                           headerTimeout: 30, configurationProvider: configuration)
        let url = try await server.start()
        defer { server.stop() }
        let holder = RawHTTPClient(port: UInt16(url.port!))
        defer { holder.cancel() }
        try await holder.send(Data("GET \(url.path) HTTP/1.1\r\n".utf8))
        try await waitUntil { server.openConnectionCount == 1 }

        let second = RawHTTPClient(port: UInt16(url.port!))
        defer { second.cancel() }
        try? await second.send(Data("GET \(url.path)?target=clash HTTP/1.1\r\nHost: x\r\n\r\n".utf8))
        let refused = try await second.readToEnd(timeout: 5)
        XCTAssertTrue(refused.data.isEmpty, "the connection over the limit must not be served")
        XCTAssertEqual(server.openConnectionCount, 1)
    }

    /// Stopping sharing must not leave a request that is still being served.
    func testStopClosesConnectionsStillBeingServed() async throws {
        let server = LANSubscriptionServer(token: "stop-token", listenerEnvironment: .loopback) { format in
            try? await Task.sleep(for: .seconds(8))
            return GeneratedConfiguration(target: format.generationTarget, content: "# late",
                                          supportedNodeCount: 1, skippedNodeCount: 0, ruleCount: 0)
        }
        let url = try await server.start()
        let client = RawHTTPClient(port: UInt16(url.port!))
        defer { client.cancel() }
        try await client.send(Data("GET \(url.path)?target=clash HTTP/1.1\r\nHost: x\r\n\r\n".utf8))
        try await waitUntil { server.openConnectionCount == 1 }
        let started = Date()
        server.stop()
        let reply = try await client.readToEnd(timeout: 5)
        XCTAssertTrue(reply.data.isEmpty)
        XCTAssertLessThan(Date().timeIntervalSince(started), 4)
        try await waitUntil { server.openConnectionCount == 0 }
    }

    // MARK: - Audit 四.2: graceful close

    /// The response ends with a clean close after the whole body, even when
    /// the client sent bytes the server never reads; closing over unread
    /// input is what turns a close into a reset.
    func testLargeResponseArrivesCompleteWithACleanClose() async throws {
        let body = String(repeating: "DOMAIN-SUFFIX,example.com,Proxy\n", count: 60_000)
        let server = LANSubscriptionServer(token: "large-token", listenerEnvironment: .loopback) { format in
            GeneratedConfiguration(target: format.generationTarget, content: body,
                                   supportedNodeCount: 1, skippedNodeCount: 0, ruleCount: 0)
        }
        let url = try await server.start()
        defer { server.stop() }
        let client = RawHTTPClient(port: UInt16(url.port!))
        defer { client.cancel() }
        var request = Data("GET \(url.path)?target=clash HTTP/1.1\r\nHost: x\r\n\r\n".utf8)
        request.append(Data(repeating: 0x41, count: 200_000))
        try await client.send(request)
        let reply = try await client.readToEnd(timeout: 10)
        XCTAssertNil(reply.error)
        XCTAssertTrue(reply.closedCleanly)
        let text = String(decoding: reply.data, as: UTF8.self)
        XCTAssertTrue(text.hasPrefix("HTTP/1.1 200 OK"))
        XCTAssertTrue(text.hasSuffix(body))
    }

    // MARK: - Audit 四.4: address choice

    func testAddressChoiceIsATotalOrderWithTwoEn0Addresses() {
        let candidates = [
            LANIPv4Address.Candidate(name: "en0", address: "192.168.1.20"),
            LANIPv4Address.Candidate(name: "en0", address: "192.168.1.10"),
            LANIPv4Address.Candidate(name: "bridge100", address: "172.20.10.1"),
            LANIPv4Address.Candidate(name: "en5", address: "10.0.0.3")
        ]
        for permutation in [candidates, candidates.reversed(), [candidates[2], candidates[0], candidates[3], candidates[1]]] {
            XCTAssertEqual(LANIPv4Address.preferredAddress(among: permutation, includesBridges: true), "192.168.1.10")
        }
    }

    /// The Wi-Fi-pinned iPhone listener is unreachable through Personal
    /// Hotspot's bridge, so its address must not be handed out there.
    func testHotspotBridgeIsAdvertisedOnlyWhenTheListenerIsNotPinnedToWiFi() {
        let hotspot = [LANIPv4Address.Candidate(name: "bridge100", address: "172.20.10.1")]
        XCTAssertNil(LANIPv4Address.preferredAddress(among: hotspot, includesBridges: false))
        XCTAssertEqual(LANIPv4Address.preferredAddress(among: hotspot, includesBridges: true), "172.20.10.1")
        // On a Mac, Ethernet on en5 is the LAN; a VM bridge only comes after it.
        let mac = hotspot + [LANIPv4Address.Candidate(name: "en5", address: "192.168.50.2")]
        XCTAssertEqual(LANIPv4Address.preferredAddress(among: mac, includesBridges: true), "192.168.50.2")
        // Public addresses are never handed out.
        XCTAssertNil(LANIPv4Address.preferredAddress(
            among: [LANIPv4Address.Candidate(name: "en0", address: "8.8.8.8")], includesBridges: true))
    }

    // MARK: - Audit 四 中优先级: User-Agent and target

    func testEmbeddedCoreNamesDoNotHideTheApp() throws {
        XCTAssertEqual(try LANSubscriptionTargetResolver.resolveFormat(
            explicitTarget: nil, userAgent: "karing/1.2.3 (sing-box 1.11.0)"), .clash)
        XCTAssertEqual(try LANSubscriptionTargetResolver.resolveFormat(
            explicitTarget: nil, userAgent: "SFI/1.11.4 (Build 1; iOS 18.0)"), .singBox)
        XCTAssertEqual(try LANSubscriptionTargetResolver.resolveFormat(
            explicitTarget: nil, userAgent: "SFA/1.11.4 (Android 15)"), .singBox)
        XCTAssertEqual(try LANSubscriptionTargetResolver.resolveFormat(
            explicitTarget: nil, userAgent: "clash-party/1.8.0"), .clash)
        XCTAssertEqual(try LANSubscriptionTargetResolver.resolveFormat(
            explicitTarget: nil, userAgent: "v2rayTun/2.0"), .v2ray)
        XCTAssertEqual(try LANSubscriptionTargetResolver.resolveFormat(
            explicitTarget: nil, userAgent: "V2RayU/4.2"), .v2ray)
        XCTAssertEqual(try LANSubscriptionTargetResolver.resolveFormat(
            explicitTarget: nil, userAgent: "NekoBox/Android/1.3.9"), .v2ray)
        XCTAssertEqual(try LANSubscriptionTargetResolver.resolveFormat(
            explicitTarget: nil, userAgent: "NekoBox/Android/1.3.9 (Prefer ClashMeta Format)"), .clash)
        XCTAssertEqual(try LANSubscriptionTargetResolver.resolveFormat(
            explicitTarget: nil, userAgent: "Stash/2.4.0 Clash/1.9.0"), .stash)
    }

    func testExactMacClientTargetIsCaseInsensitive() {
        let response = LANSubscriptionHTTPRouter.response(
            request: "GET /sub/private-token?target=Surge-Mac HTTP/1.1\r\nHost: tower.local\r\n\r\n",
            token: "private-token",
            exactClientConfiguration: { target in
                GeneratedConfiguration(target: target, content: "# exact \(target.rawValue)",
                                       supportedNodeCount: 1, skippedNodeCount: 0, ruleCount: 0)
            },
            formatConfiguration: configuration
        )
        XCTAssertEqual(response.statusCode, 200)
        XCTAssertEqual(String(decoding: response.body, as: UTF8.self), "# exact surge-mac")
    }

    /// Shadowrocket's LAN body is YAML under a `.yaml` name; the type said text.
    func testContentTypeFollowsTheServedFileExtension() {
        let response = LANSubscriptionHTTPRouter.response(
            request: "GET /sub/private-token?target=shadowrocket HTTP/1.1\r\nHost: tower.local\r\n\r\n",
            token: "private-token",
            formatConfiguration: { format in
                GeneratedConfiguration(target: format.generationTarget, content: "proxies: []",
                                       supportedNodeCount: 1, skippedNodeCount: 0, ruleCount: 0,
                                       fileExtensionOverride: "yaml")
            }
        )
        XCTAssertEqual(response.headers["Content-Type"], "application/yaml; charset=utf-8")
        XCTAssertTrue(response.headers["Content-Disposition"]?.contains(".yaml") == true)
    }

    // MARK: - Audit 四.6: header injection

    func testProfileNameCannotInjectAResponseHeader() {
        let response = LANSubscriptionHTTPRouter.response(
            request: "GET /sub/private-token?target=surge HTTP/1.1\r\nHost: tower.local\r\n\r\n",
            token: "private-token",
            formatConfiguration: { format in
                GeneratedConfiguration(target: format.generationTarget, content: "# x",
                                       supportedNodeCount: 1, skippedNodeCount: 0, ruleCount: 0,
                                       profileName: "Evil\r\nSet-Cookie: stolen=1\u{7}")
            }
        )
        let disposition = response.headers["Content-Disposition"] ?? ""
        XCTAssertFalse(disposition.contains("\r"))
        XCTAssertFalse(disposition.contains("\n"))
        let head = String(decoding: response.serialized(), as: UTF8.self).components(separatedBy: "\r\n\r\n")[0]
        XCTAssertFalse(head.components(separatedBy: "\r\n").contains { $0.hasPrefix("Set-Cookie") })
        XCTAssertEqual(ExportFilePresentation.profileName("A\nB\tC\u{0}D"), "A B C D")
        XCTAssertEqual(
            ExportFilePresentation.contentDisposition(fileName: "a\r\nb.conf"),
            "attachment; filename=\"a  b.conf\"; filename*=UTF-8''a%0D%0Ab.conf"
        )
    }

    private func waitUntil(timeout: TimeInterval = 3, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else {
                XCTFail("condition not met within \(timeout)s")
                return
            }
            try await Task.sleep(for: .milliseconds(25))
        }
    }

    private func configuration(for format: LANSubscriptionFormat) -> GeneratedConfiguration {
        GeneratedConfiguration(
            target: format.generationTarget,
            content: "# \(format.rawValue)",
            supportedNodeCount: 1,
            skippedNodeCount: 0,
            ruleCount: 0
        )
    }
}

/// A bare TCP client: sends exact bytes and reads until the server closes.
final class RawHTTPClient: @unchecked Sendable {
    struct Reply {
        var data = Data()
        var closedCleanly = false
        var error: NWError?
    }

    private let connection: NWConnection
    private let queue = DispatchQueue(label: "tower.test.raw-http")

    init(port: UInt16) {
        connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        connection.start(queue: queue)
    }

    func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            })
        }
    }

    /// Everything until the peer closes, resets, or `timeout` passes.
    /// Touched only on `queue`.
    private final class ReadState: @unchecked Sendable {
        var reply = Reply()
        var finished = false
    }

    func readToEnd(timeout: TimeInterval) async throws -> Reply {
        let connection = connection
        let queue = queue
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Reply, Error>) in
            let state = ReadState()
            @Sendable func finish() {
                guard !state.finished else { return }
                state.finished = true
                continuation.resume(returning: state.reply)
            }
            queue.asyncAfter(deadline: .now() + timeout) {
                guard !state.finished else { return }
                state.finished = true
                continuation.resume(throwing: URLError(.timedOut))
            }
            @Sendable func receive() {
                connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, isComplete, error in
                    if let data { state.reply.data.append(data) }
                    if let error {
                        state.reply.error = error
                        finish()
                    } else if isComplete {
                        state.reply.closedCleanly = true
                        finish()
                    } else {
                        receive()
                    }
                }
            }
            receive()
        }
    }

    func cancel() { connection.cancel() }
}
