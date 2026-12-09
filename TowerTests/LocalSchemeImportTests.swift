import XCTest
@testable import Tower

final class LocalSchemeImportTests: XCTestCase {
    private let clash = """
    proxies:
      - {name: 'JP Fixture', type: trojan, server: node.example.com, port: 443, password: DO_NOT_STORE_PROXY_SECRET}
    proxy-groups:
      - {name: OpenAI, type: select, proxies: ['JP Fixture', DIRECT]}
    rules:
      - 'AND,((NETWORK,UDP),(DST-PORT,443),(DOMAIN-SUFFIX,openai.com)),REJECT'
      - DOMAIN-SUFFIX,openai.com,OpenAI
      - MATCH,OpenAI
    """
    private let surge = """
    [Proxy]
    JP Fixture = trojan, node.example.com, 443, password=DO_NOT_STORE_PROXY_SECRET
    [Proxy Group]
    OpenAI = select, JP Fixture, DIRECT
    [Rule]
    AND,((PROTOCOL,UDP),(DEST-PORT,443),(DOMAIN-SUFFIX,openai.com)),REJECT
    DOMAIN-SUFFIX,openai.com,OpenAI
    FINAL,OpenAI
    [MITM]
    ca-p12 = DO_NOT_STORE_MITM_SECRET
    [Script]
    script = type=http-request,script-path=DO_NOT_STORE_SCRIPT
    """

    func testFullClashAndSurgeTextKeepRulesAndDropEmbeddedSecrets() async throws {
        let fixture = makeFixture()
        defer { fixture.session.invalidateAndCancel(); try? FileManager.default.removeItem(at: fixture.folder) }
        for text in [clash, surge] {
            let result = try await fixture.service.importScheme(text: text, name: "Rules")
            XCTAssertNil(result.scheme.sourceURLString)
            XCTAssertEqual(result.scheme.name, "Rules")
            XCTAssertEqual(result.scheme.groups.count, 1)
            XCTAssertEqual(result.scheme.rulesets.count, 3)
            XCTAssertEqual(result.scheme.groups[0].members, [.nodePattern("^JP Fixture$"), .reference("DIRECT")])
            let encoded = String(decoding: try JSONEncoder().encode(result.scheme), as: UTF8.self)
            for secret in ["DO_NOT_STORE_PROXY_SECRET", "DO_NOT_STORE_MITM_SECRET", "DO_NOT_STORE_SCRIPT", "node.example.com"] {
                XCTAssertFalse(encoded.contains(secret), secret)
            }
            let restored = try RuleSchemeParser().parse(text: XCTUnwrap(result.scheme.rawConfigurationText), id: "reparsed", name: "Rules", summary: "")
            XCTAssertEqual(restored.groups, result.scheme.groups)
            XCTAssertEqual(restored.rulesets, result.scheme.rulesets)
            let node = ProxyNode(kind: .trojan, name: "JP Fixture", server: "local.example.com", port: 443, password: "fixture", rawURI: "")
            for target in [ClientTarget.clashMi, .surge, .singBox] {
                let output = ConfigurationGenerator().generate(nodes: [node], scheme: result.scheme, target: target)
                XCTAssertFalse(output.hasInvalidPolicyReferences, output.diagnostics.joined())
                XCTAssertTrue(output.content.contains("openai.com"))
                XCTAssertTrue(output.content.contains("JP Fixture"))
            }
        }
    }

    func testFileInputUTF8AndUTF16UsesOnlyFilename() async throws {
        let fixture = makeFixture()
        defer { fixture.session.invalidateAndCancel(); try? FileManager.default.removeItem(at: fixture.folder) }
        try FileManager.default.createDirectory(at: fixture.folder, withIntermediateDirectories: true)
        for encoding in [String.Encoding.utf8, .utf16] {
            let file = fixture.folder.appendingPathComponent("规则.conf")
            try XCTUnwrap(surge.data(using: encoding)).write(to: file)
            let content = try RuleSchemeImportService.readConfigurationFile(at: file)
            let result = try await fixture.service.importScheme(text: content, name: "", fileName: file.lastPathComponent)
            XCTAssertEqual(result.scheme.name, "规则.conf")
            XCTAssertNil(result.scheme.sourceURLString)
            XCTAssertEqual(result.scheme.rulesets.count, 3)
            XCTAssertFalse(String(decoding: try JSONEncoder().encode(result.scheme), as: UTF8.self).contains(fixture.folder.path))
        }
    }

    func testLocalRemoteRuleReferencesAreCachedThroughExistingPipeline() async throws {
        let fixture = makeFixture()
        defer { fixture.session.invalidateAndCancel(); try? FileManager.default.removeItem(at: fixture.folder) }
        let input = "[custom]\ncustom_proxy_group=Proxy`select`.*\nruleset=Proxy,https://example.invalid/rules.list\nruleset=Proxy,[]FINAL"
        let result = try await fixture.service.importScheme(text: input, name: "")
        XCTAssertEqual(result.failedRulesetCount, 0)
        XCTAssertEqual(result.scheme.remoteRulesetURLs.count, 1)
        XCTAssertEqual(fixture.store.lines(for: URL(string: "https://example.invalid/rules.list")!), ["DOMAIN,fixture.example"])
    }

    @MainActor
    func testTextImportPersistsSchemeWithoutAddingNodesOrSubscriptions() async throws {
        let fixture = makeFixture()
        defer { fixture.session.invalidateAndCancel(); try? FileManager.default.removeItem(at: fixture.folder) }
        let persistence = PersistenceStore(fileURL: fixture.folder.appendingPathComponent("state.json"))
        let model = AppModel(persistence: persistence, schemeImportService: fixture.service, downloadStore: fixture.store, arguments: [])
        let previousNodeIDs = model.nodes.map(\.id)
        let previousSources = model.subscriptions.map(\.id)
        try await model.importScheme(name: "Local", text: clash)
        XCTAssertEqual(model.nodes.map(\.id), previousNodeIDs)
        XCTAssertEqual(model.subscriptions.map(\.id), previousSources)
        XCTAssertEqual(model.importedSchemes.count, 1)
        let restored = AppModel(persistence: persistence, arguments: [])
        XCTAssertEqual(restored.importedSchemes.first?.name, "Local")
        XCTAssertEqual(restored.selectedPresetID, model.importedSchemes.first?.id)
        // New imports fill in recognised emoji; it survives a relaunch.
        let imported = try XCTUnwrap(model.importedSchemes.first)
        XCTAssertTrue(model.ruleGroupEmojiAutofillEnabled(for: imported))
        XCTAssertTrue(restored.ruleGroupEmojiAutofillEnabled(for: imported))
    }

    func testInvalidBinaryEmptyAndOversizedInputAreRejected() async throws {
        let fixture = makeFixture()
        defer { fixture.session.invalidateAndCancel(); try? FileManager.default.removeItem(at: fixture.folder) }
        for text in ["", "<html>not a config</html>", "not a configuration", String(repeating: "a", count: RuleSchemeImportService.maximumLocalBytes + 1)] {
            do { _ = try await fixture.service.importScheme(text: text, name: ""); XCTFail("Invalid input accepted") }
            catch { }
        }
        try FileManager.default.createDirectory(at: fixture.folder, withIntermediateDirectories: true)
        let file = fixture.folder.appendingPathComponent("binary.conf")
        try Data([0, 1, 2, 3]).write(to: file)
        XCTAssertThrowsError(try RuleSchemeImportService.readConfigurationFile(at: file))
        try Data(repeating: 97, count: RuleSchemeImportService.maximumLocalBytes + 1).write(to: file)
        XCTAssertThrowsError(try RuleSchemeImportService.readConfigurationFile(at: file)) { XCTAssertEqual($0 as? RuleImportError, .fileTooLarge) }
    }

    func testRuleImportSeparatesSubscriptionProvidersGroupsAndRoutingRules() async throws {
        let fixture = makeFixture()
        defer { fixture.session.invalidateAndCancel(); try? FileManager.default.removeItem(at: fixture.folder) }
        // CNIX occurs in all three namespaces; the URL hosts deliberately differ.
        let input = """
        proxy-providers:
          CNIX: {type: http, url: "请替换为订阅链接"}
          UnusedSubscription: {type: http, url: https://subscription.invalid/secret}
        proxy-groups:
          - {name: PROXY, type: select, proxies: [CNIX, DIRECT]}
          - {name: CNIX, type: select, use: [CNIX], filter: JP, exclude-filter: drop}
        rule-providers:
          CNIX: {type: http, behavior: classical, url: https://example.invalid/cnix.list}
          reject: {type: http, behavior: classical, url: https://example.invalid/reject.list}
          unused: {type: http, behavior: classical, url: https://example.invalid/unused.list}
        rules:
          - RULE-SET,reject,REJECT
          - DOMAIN,local.example,DIRECT
          - RULE-SET,CNIX,PROXY
          - MATCH,PROXY
        """
        let result = try await fixture.service.importScheme(text: input, name: "Provider template")
        let scheme = result.scheme
        XCTAssertEqual(scheme.groups.map(\.name), ["PROXY", "CNIX"])
        XCTAssertEqual(scheme.groups[0].members, [.reference("CNIX"), .reference("DIRECT")])
        XCTAssertEqual(scheme.groups[1].members, [.nodePattern("JP")])
        XCTAssertNil(scheme.groups[1].parameters?["use"])
        XCTAssertNil(scheme.groups[1].parameters?["tower-source-bindings"])
        XCTAssertEqual(scheme.rulesets.map(\.groupName), ["REJECT", "DIRECT", "PROXY", "PROXY"])
        XCTAssertEqual(scheme.remoteRulesetURLs.count, 2)
        XCTAssertNil(fixture.store.lines(for: URL(string: "https://example.invalid/unused.list")!))
        let reopened = try RuleSchemeTextEditorService().validatedScheme(
            from: XCTUnwrap(scheme.rawConfigurationText), replacing: scheme)
        XCTAssertEqual(reopened.groups, scheme.groups)
        XCTAssertEqual(reopened.rulesets, scheme.rulesets)
        let nodes = ["JP keep", "JP drop", "HK other"].map {
            ProxyNode(kind: .trojan, name: $0, server: "local.example.com", port: 443, password: "fixture", rawURI: "")
        }
        let output = ConfigurationGenerator().generate(nodes: nodes, scheme: reopened, target: .clashMi,
            schemes: RuleSchemeRepository(downloadStore: fixture.store), preferRuleSets: true)
        var reader = SchemeYAMLReader(output.content)
        let root = try XCTUnwrap(try reader.read() as? [String: Any])
        let groups = try XCTUnwrap(root["proxy-groups"] as? [[String: Any]])
        let cnix = try XCTUnwrap(groups.first { $0["name"] as? String == "CNIX" })
        XCTAssertEqual(cnix["proxies"] as? [String], ["JP keep"])
        XCTAssertFalse(output.hasInvalidPolicyReferences, output.diagnostics.joined())
        XCTAssertFalse(output.content.contains("subscription.invalid"))
        XCTAssertFalse(output.content.contains("请替换"))
        for target in ClientTarget.allCases where target.supportsFullConfigurationExport {
            let generated = ConfigurationGenerator().generate(nodes: nodes, scheme: reopened, target: target,
                schemes: RuleSchemeRepository(downloadStore: fixture.store), preferRuleSets: false)
            XCTAssertFalse(generated.content.isEmpty, "\(target): \(generated.diagnostics)")
            XCTAssertFalse(generated.hasInvalidPolicyReferences, "\(target): \(generated.diagnostics)")
            XCTAssertTrue(generated.content.contains("local.example"), target.rawValue)
            if target == .surge || target == .surgeMac {
                let policy = try XCTUnwrap(generated.content.components(separatedBy: .newlines).first { $0.hasPrefix("CNIX =") })
                XCTAssertTrue(policy.contains("JP keep"), policy)
                XCTAssertFalse(policy.contains("JP drop"), policy)
                XCTAssertFalse(policy.contains("HK other"), policy)
            }
            if target == .singBox {
                let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(generated.content.utf8)) as? [String: Any])
                let outbounds = try XCTUnwrap(json["outbounds"] as? [[String: Any]])
                XCTAssertEqual(outbounds.first { $0["tag"] as? String == "CNIX" }?["outbounds"] as? [String], ["JP keep"])
            }
            if [.surgeMac, .singBox].contains(target) {
                let audit = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                    .appendingPathComponent(".artifacts/provider-import-redo")
                // Best effort: a sandboxed test host (Mac Catalyst) cannot write it.
                if FileManager.default.fileExists(atPath: audit.path) {
                    try? generated.content.write(to: audit.appendingPathComponent("small-\(target.rawValue).conf"), atomically: true, encoding: .utf8)
                }
            }
        }

    }

    func testURLImportUsesSameRuleTemplateAsText() async throws {
        let fixture = makeFixture()
        defer { fixture.session.invalidateAndCancel(); try? FileManager.default.removeItem(at: fixture.folder) }
        let result = try await fixture.service.importScheme(from: "https://example.invalid/config.yaml", name: "URL")
        XCTAssertEqual(result.scheme.groups.map(\.name), ["PROXY", "CNIX"])
        XCTAssertNil(result.scheme.groups[1].parameters?["use"])
        let reopened = try RuleSchemeTextEditorService().validatedScheme(
            from: XCTUnwrap(result.scheme.rawConfigurationText), replacing: result.scheme)
        XCTAssertEqual(reopened.groups, result.scheme.groups)
        XCTAssertEqual(result.scheme.sourceURLString, "https://example.invalid/config.yaml")
    }

    func testRuleTemplateRejectsUnknownSubscriptionProvider() {
        let input = "proxy-groups:\n  - {name: PROXY, type: select, use: [typo]}\nrules: ['MATCH,PROXY']"
        XCTAssertThrowsError(try RuleSchemeParser().parse(text: input, id: "bad", name: "", summary: "", useSelectedNodes: true))
    }

    func testPublicLoyalsoldierConfigurationUsesSelectedNodes() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let sourceFolder = root.appendingPathComponent(".artifacts/loyalsoldier-import")
        guard FileManager.default.fileExists(atPath: sourceFolder.appendingPathComponent("config.yaml").path) else {
            throw XCTSkip("Local upstream audit fixture is not present")
        }
        let source = try String(contentsOf: sourceFolder.appendingPathComponent("config.yaml"), encoding: .utf8)
        let scheme = try RuleSchemeParser().parse(text: source, id: "audit", name: "Loyalsoldier", summary: "", useSelectedNodes: true)
        XCTAssertEqual(scheme.groups.map(\.name), ["PROXY", "CNIX"])
        XCTAssertEqual(scheme.rulesets.map(\.groupName), ["DIRECT", "DIRECT", "DIRECT", "DIRECT", "REJECT", "PROXY", "PROXY", "DIRECT", "PROXY", "PROXY", "PROXY", "DIRECT", "DIRECT", "DIRECT", "PROXY", "PROXY"])
        XCTAssertEqual(scheme.remoteRulesetURLs.count, 11)
        let fixture = makeFixture()
        defer { fixture.session.invalidateAndCancel(); try? FileManager.default.removeItem(at: fixture.folder) }
        for url in scheme.remoteRulesetURLs {
            try fixture.store.store(String(contentsOf: sourceFolder.appendingPathComponent(url.lastPathComponent), encoding: .utf8), for: url)
        }
        let node = ProxyNode(kind: .trojan, name: "Selected node", server: "example.com", port: 443, password: "fixture", rawURI: "")
        let output = ConfigurationGenerator().generate(nodes: [node], scheme: scheme, target: .clashMi,
            schemes: RuleSchemeRepository(downloadStore: fixture.store), preferRuleSets: true)
        var reader = SchemeYAMLReader(output.content)
        let document = try XCTUnwrap(try reader.read() as? [String: Any])
        let groups = try XCTUnwrap(document["proxy-groups"] as? [[String: Any]])
        XCTAssertEqual(groups.first { $0["name"] as? String == "CNIX" }?["proxies"] as? [String], ["Selected node"])
        XCTAssertEqual(output.content.components(separatedBy: "RULE-SET,").count - 1, 11)
        XCTAssertLessThan(output.content.utf8.count, 20_000)
        // Local audit evidence only; a sandboxed test host cannot write it.
        try? output.content.write(to: root.appendingPathComponent(".artifacts/provider-import-redo/generated-clash.yaml"), atomically: true, encoding: .utf8)
    }

    @MainActor
    func testPartialRuleDownloadFailureDoesNotSaveOrSelectIncompleteScheme() async throws {
        let fixture = makeFixture()
        defer { fixture.session.invalidateAndCancel(); try? FileManager.default.removeItem(at: fixture.folder) }
        let model = AppModel(persistence: PersistenceStore(fileURL: fixture.folder.appendingPathComponent("state.json")),
            schemeImportService: fixture.service, downloadStore: fixture.store, arguments: [])
        let selection = model.selectedPresetID
        let input = "[custom]\ncustom_proxy_group=Proxy`select`.*\nruleset=Proxy,https://example.invalid/ok.list\nruleset=REJECT,https://example.invalid/timeout.list\nruleset=Proxy,[]FINAL"
        do {
            try await model.importScheme(name: "Incomplete", text: input)
            XCTFail("Missing REJECT rules must not be accepted as a complete import")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("timeout.list"), error.localizedDescription)
        }
        XCTAssertTrue(model.importedSchemes.isEmpty)
        XCTAssertEqual(model.selectedPresetID, selection)
    }

    @MainActor
    func testDownloadProgressReportsParsingAndCompletedSources() async throws {
        let fixture = makeFixture()
        defer { fixture.session.invalidateAndCancel(); try? FileManager.default.removeItem(at: fixture.folder) }
        var updates: [RuleImportProgress] = []
        let input = "[custom]\ncustom_proxy_group=Proxy`select`.*\nruleset=Proxy,https://example.invalid/ok.list\nruleset=Proxy,[]FINAL"
        _ = try await fixture.service.importScheme(text: input, name: "", progress: { updates.append($0) })
        XCTAssertEqual(updates.first?.stage, .parsing)
        XCTAssertTrue(updates.contains { $0.stage == .rules && $0.completed == 0 && $0.total == 1 && $0.sources == ["example.invalid · ok.list"] })
        XCTAssertEqual(updates.last?.completed, 1)
        XCTAssertEqual(updates.last?.sources, [])
        updates = []
        _ = try await fixture.service.importScheme(from: "https://example.invalid/config.yaml", name: "", progress: { updates.append($0) })
        XCTAssertEqual(updates.first?.stage, .configuration)
        XCTAssertEqual(updates.last?.stage, .parsing)
    }

    func testMirrorRetryIsExplicitAndPersistsOriginalAddress() async throws {
        let fixture = makeFixture()
        defer { fixture.session.invalidateAndCancel(); try? FileManager.default.removeItem(at: fixture.folder) }
        let mirror = URL(string: "https://ghp.ci/https://raw.githubusercontent.com/example/rules/main/ads.yaml")!
        let original = try XCTUnwrap(RuleSchemeImportService.originalGitHubURL(for: mirror))
        let input = """
        proxy-groups: [{name: Proxy, type: select, proxies: [DIRECT]}]
        rule-providers:
          ads: {type: http, behavior: classical, format: yaml, interval: 180, url: \(mirror.absoluteString)}
        rules: ['RULE-SET,ads,REJECT,no-resolve', 'MATCH,Proxy']
        """
        do {
            _ = try await fixture.service.importScheme(text: input, name: "")
            XCTFail("Must not silently bypass the mirror")
        } catch let error as RuleImportDownloadError {
            XCTAssertEqual(error.retryableMirrorURLs, [mirror])
            XCTAssertEqual(error.failures.map(\.url), [mirror])
        }
        let result = try await fixture.service.importScheme(text: input, name: "", originalRulesetURLs: [mirror])
        XCTAssertEqual(result.scheme.remoteRulesetURLs, [original])
        XCTAssertEqual(result.scheme.rulesets.first?.groupName, "REJECT")
        XCTAssertEqual(result.scheme.rulesets.first?.options, ["no-resolve"])
        XCTAssertEqual(result.scheme.rulesets.first?.provider?.interval, 180)
        XCTAssertNotNil(fixture.store.lines(for: original))
        XCTAssertNil(fixture.store.lines(for: mirror))
        let reopened = try RuleSchemeTextEditorService().validatedScheme(from: XCTUnwrap(result.scheme.rawConfigurationText), replacing: result.scheme)
        XCTAssertEqual(reopened.rulesets, result.scheme.rulesets)
        XCTAssertFalse(try XCTUnwrap(reopened.rawConfigurationText).contains("ghp.ci"))
        let failed = await fixture.service.refreshRulesets(for: reopened)
        XCTAssertEqual(failed, 0)
    }

    func testMirrorRecognitionDoesNotForwardUntrustedNestedURLs() {
        for value in [
            "https://unknown.example/https://raw.githubusercontent.com/a/b/main/file",
            "https://ghp.ci/https://raw.githubusercontent.com.evil.example/a/b/file",
            "https://ghp.ci/https://user@raw.githubusercontent.com/a/b/file",
            "https://ghp.ci/http://raw.githubusercontent.com/a/b/file",
            "https://ghp.ci/https://raw.githubusercontent.com/a/b/file?token=private",
            "https://ghp.ci/https://localhost/a/b/file"
        ] { XCTAssertNil(RuleSchemeImportService.originalGitHubURL(for: URL(string: value)!)) }
    }

    func testHTMLRulesAreRejectedInsteadOfCachedAsSuccessful() async throws {
        let fixture = makeFixture()
        defer { fixture.session.invalidateAndCancel(); try? FileManager.default.removeItem(at: fixture.folder) }
        let input = "[custom]\ncustom_proxy_group=Proxy`select`.*\nruleset=REJECT,https://example.invalid/html.list\nruleset=Proxy,[]FINAL"
        do { _ = try await fixture.service.importScheme(text: input, name: ""); XCTFail("HTML is not a rule list") }
        catch let error as RuleImportDownloadError { XCTAssertEqual(error.failures.count, 1) }
        XCTAssertNil(fixture.store.lines(for: URL(string: "https://example.invalid/html.list")!))
    }

    @MainActor
    func testCancelDuringRulesStageDoesNotSaveScheme() async throws {
        let fixture = makeFixture()
        defer { fixture.session.invalidateAndCancel(); try? FileManager.default.removeItem(at: fixture.folder) }
        let model = AppModel(persistence: PersistenceStore(fileURL: fixture.folder.appendingPathComponent("state.json")),
            schemeImportService: fixture.service, downloadStore: fixture.store, arguments: [])
        let started = expectation(description: "rules stage")
        let input = "[custom]\ncustom_proxy_group=Proxy`select`.*\nruleset=REJECT,https://example.invalid/hang.list\nruleset=Proxy,[]FINAL"
        let task = Task {
            try await model.importScheme(name: "Cancelled", text: input, progress: { update in
                if update.stage == .rules { started.fulfill() }
            })
        }
        await fulfillment(of: [started], timeout: 5)
        task.cancel()
        model.cancelRuleImport()
        do { try await task.value; XCTFail("Cancelled import succeeded") } catch is CancellationError { }
        XCTAssertTrue(model.importedSchemes.isEmpty)
        XCTAssertFalse(model.isImportingScheme)
        XCTAssertNil(fixture.store.lines(for: URL(string: "https://example.invalid/hang.list")!))
    }

    // MARK: - Audit 二.9 and 规则方案导入语法 ⑦

    /// A remote configuration is held to the same 8 MB as a local file, even
    /// when the server never says how long it is.
    func testRemoteConfigurationLargerThanTheLocalLimitIsRejected() async throws {
        let fixture = makeFixture()
        defer { fixture.session.invalidateAndCancel(); try? FileManager.default.removeItem(at: fixture.folder) }
        do {
            _ = try await fixture.service.importScheme(from: "https://example.invalid/huge.yaml", name: "Huge")
            XCTFail("Oversized configuration was accepted")
        } catch let error as RuleImportDownloadError {
            XCTAssertEqual(error.failures.first?.reason, RuleImportError.fileTooLarge.localizedDescription)
        }
    }

    func testRuleListDeclaringMoreThanTheLimitIsNotDownloaded() async throws {
        let fixture = makeFixture()
        defer { fixture.session.invalidateAndCancel(); try? FileManager.default.removeItem(at: fixture.folder) }
        let input = "[custom]\ncustom_proxy_group=Proxy`select`.*\nruleset=Proxy,https://example.invalid/declared-huge.list\nruleset=Proxy,[]FINAL"
        do {
            _ = try await fixture.service.importScheme(text: input, name: "Declared")
            XCTFail("Oversized rule list was accepted")
        } catch let error as RuleImportDownloadError {
            XCTAssertEqual(error.failures.first?.reason, URLError(.dataLengthExceedsMaximum).localizedDescription)
        }
        XCTAssertNil(fixture.store.lines(for: URL(string: "https://example.invalid/declared-huge.list")!))
    }

    /// Refreshing asks for the current file; `URLSession.shared` could
    /// otherwise answer from its HTTP cache.
    func testRuleDownloadsBypassTheHTTPCache() async throws {
        let fixture = makeFixture()
        defer { fixture.session.invalidateAndCancel(); try? FileManager.default.removeItem(at: fixture.folder) }
        _ = try await fixture.service.importScheme(from: "https://example.invalid/config.yaml", name: "Cache")
        XCTAssertEqual(LocalImportURLProtocol.cachePolicies["config.yaml"], .reloadIgnoringLocalAndRemoteCacheData)
        _ = await fixture.service.cacheRulesets([URL(string: "https://example.invalid/fresh.list")!])
        XCTAssertEqual(LocalImportURLProtocol.cachePolicies["fresh.list"], .reloadIgnoringLocalAndRemoteCacheData)
    }

    private func makeFixture() -> (service: RuleSchemeImportService, store: RuleDownloadStore, session: URLSession, folder: URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [LocalImportURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let store = RuleDownloadStore(folderURL: folder.appendingPathComponent("rules"))
        return (RuleSchemeImportService(store: store, session: session), store, session, folder)
    }
}

private final class LocalImportURLProtocol: URLProtocol {
    static var cachePolicies: [String: URLRequest.CachePolicy] = [:]
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url else { return }
        Self.cachePolicies[url.lastPathComponent] = request.cachePolicy
        if url.lastPathComponent == "hang.list" { return }
        if url.lastPathComponent == "huge.yaml" {
            // No Content-Length: the limit has to hold while streaming.
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            let chunk = Data(repeating: 0x23, count: 1_024 * 1_024)
            for _ in 0...RuleSchemeImportService.maximumConfigurationBytes / chunk.count {
                client?.urlProtocol(self, didLoad: chunk)
            }
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        if url.lastPathComponent == "declared-huge.list" {
            let headers = ["Content-Length": String(RuleSchemeImportService.maximumRuleListBytes + 1)]
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: headers)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data("DOMAIN,a.example\n".utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        if url.lastPathComponent == "timeout.list" || url.host == "ghp.ci" {
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
            return
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        if url.lastPathComponent == "config.yaml" {
            let text = "proxy-providers:\n  CNIX: {type: http, url: '请填写订阅'}\nproxy-groups:\n  - {name: PROXY, type: select, proxies: [CNIX, DIRECT]}\n  - {name: CNIX, type: select, use: [CNIX]}\nrules: ['MATCH,PROXY']"
            client?.urlProtocol(self, didLoad: Data(text.utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let name = url.deletingPathExtension().lastPathComponent
        let content = url.lastPathComponent == "html.list" ? "<!DOCTYPE html><html>Error</html>" : url.pathExtension == "txt" ? "payload:\n  - 'DOMAIN,\(name).example'\n" : "DOMAIN,fixture.example\n"
        client?.urlProtocol(self, didLoad: Data(content.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() { }
}
