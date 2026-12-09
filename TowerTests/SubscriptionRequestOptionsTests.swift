import XCTest
@testable import Tower

private actor RequestConcurrencyProbe {
    private var active = 0
    private(set) var maximumActive = 0

    func entered() {
        active += 1
        maximumActive = max(maximumActive, active)
    }

    func exited() {
        active -= 1
    }
}

private final class HTTPSessionFixture: SubscriptionURLSessionLoading, @unchecked Sendable {
    private let lock = NSLock()
    private var requestCountStorage = 0
    private var invalidationCountStorage = 0

    var requestCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return requestCountStorage
    }

    var invalidationCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return invalidationCountStorage
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        lock.lock()
        requestCountStorage += 1
        lock.unlock()
        return (
            Data(),
            HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: nil
            )!
        )
    }

    func finishTasksAndInvalidate() {
        lock.lock()
        invalidationCountStorage += 1
        lock.unlock()
    }
}

private struct HTTPSubscriptionFixtureLoader: SubscriptionHTTPDataLoading {
    var headerFields: [String: String] = ["Content-Type": "text/plain"]

    func data(
        for request: URLRequest,
        dnsOverHTTPSURL: URL?
    ) async throws -> (Data, URLResponse) {
        let auth = Data("aes-256-gcm:secret".utf8).base64EncodedString()
        let node = "ss://\(auth)@hk.example.com:8388#Hong%20Kong"
        let body = Data(Data(node.utf8).base64EncodedString().utf8)
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: headerFields
        )!
        return (body, response)
    }
}

private actor UserAgentFallbackFixtureLoader: SubscriptionHTTPDataLoading {
    private(set) var mainRequestUserAgents: [String] = []
    private let rejectionStatus: Int
    private let acceptedUserAgent: String

    init(
        rejectionStatus: Int = 406,
        acceptedUserAgent: String = "Shadowrocket/3378 CFNetwork/3892.100.1 Darwin/27.0.0"
    ) {
        self.rejectionStatus = rejectionStatus
        self.acceptedUserAgent = acceptedUserAgent
    }

    func data(
        for request: URLRequest,
        dnsOverHTTPSURL: URL?
    ) async throws -> (Data, URLResponse) {
        let isQuotaProbe = URLComponents(
            url: request.url!,
            resolvingAgainstBaseURL: false
        )?.queryItems?.contains(where: { $0.name == "flag" && $0.value == "clash" }) == true
        let userAgent = request.value(forHTTPHeaderField: "User-Agent") ?? ""
        if !isQuotaProbe {
            mainRequestUserAgents.append(userAgent)
        }

        let statusCode: Int
        let body: Data
        if !isQuotaProbe, userAgent == acceptedUserAgent {
            let auth = Data("aes-256-gcm:secret".utf8).base64EncodedString()
            let node = "ss://\(auth)@hk.example.com:8388#Hong%20Kong"
            body = Data(Data(node.utf8).base64EncodedString().utf8)
            statusCode = 200
        } else {
            body = Data("client not accepted".utf8)
            statusCode = rejectionStatus
        }

        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "text/html; charset=UTF-8"]
        )!
        return (body, response)
    }
}

final class SubscriptionRequestOptionsTests: XCTestCase {
    func testCustomDoHUsesAndInvalidatesAFreshURLSession() async throws {
        let shared = HTTPSessionFixture()
        let isolated = HTTPSessionFixture()
        let client = SubscriptionHTTPClient(
            sharedSession: shared,
            isolatedSessionFactory: { isolated },
            applyDNSOverHTTPS: { _ in },
            resetDNS: {}
        )
        let request = URLRequest(url: URL(string: "https://subscription.example/list")!)

        _ = try await client.data(
            for: request,
            dnsOverHTTPSURL: URL(string: "https://resolver.example/dns-query")!
        )

        XCTAssertEqual(shared.requestCount, 0)
        XCTAssertEqual(isolated.requestCount, 1)
        XCTAssertEqual(isolated.invalidationCount, 1)
    }

    func testOrdinaryRequestKeepsUsingTheSharedURLSession() async throws {
        let shared = HTTPSessionFixture()
        let client = SubscriptionHTTPClient(
            sharedSession: shared,
            isolatedSessionFactory: { XCTFail("普通请求不应创建独立连接池"); return HTTPSessionFixture() },
            applyDNSOverHTTPS: { _ in },
            resetDNS: {}
        )
        let request = URLRequest(url: URL(string: "https://subscription.example/list")!)

        _ = try await client.data(for: request, dnsOverHTTPSURL: nil)

        XCTAssertEqual(shared.requestCount, 1)
        XCTAssertEqual(shared.invalidationCount, 0)
    }

    func testDefaultRequestUsesShadowrocketCompatibilityUserAgentWithoutRetry() async throws {
        let loader = UserAgentFallbackFixtureLoader()
        let source = SubscriptionSource(
            name: "Strict Airport",
            urlString: "https://strict-airport.test/sub/private-token"
        )

        let result = try await SubscriptionService(httpClient: loader).fetch(source)
        let userAgents = await loader.mainRequestUserAgents

        XCTAssertEqual(result.nodes.count, 1)
        XCTAssertEqual(
            userAgents,
            [SubscriptionRequestBuilder.shadowrocketCompatibilityUserAgent]
        )
    }

    func testDefaultRequestRetriesForClientGatingHTTPStatuses() async throws {
        for statusCode in [403, 406, 421, 426] {
            let loader = UserAgentFallbackFixtureLoader(
                rejectionStatus: statusCode,
                acceptedUserAgent: SubscriptionRequestBuilder.clashMetaCompatibilityUserAgent
            )
            let source = SubscriptionSource(
                name: "Strict Airport",
                urlString: "https://strict-airport.test/sub/private-token"
            )

            let result = try await SubscriptionService(httpClient: loader).fetch(source)

            XCTAssertEqual(result.nodes.count, 1, "HTTP \(statusCode) should retry")
        }
    }

    func testDefaultRequestFallsBackToClashMetaWhenShadowrocketIsRejected() async throws {
        let loader = UserAgentFallbackFixtureLoader(acceptedUserAgent: "clash.meta")
        let source = SubscriptionSource(
            name: "Strict Airport",
            urlString: "https://strict-airport.test/sub/private-token"
        )

        let result = try await SubscriptionService(httpClient: loader).fetch(source)
        let userAgents = await loader.mainRequestUserAgents

        XCTAssertEqual(result.nodes.count, 1)
        XCTAssertEqual(
            userAgents,
            [
                SubscriptionRequestBuilder.defaultUserAgent,
                "clash.meta"
            ]
        )
    }

    func testDefaultRequestFallsBackToClashMetaWhenSuccessfulBodyHasNoNodes() async throws {
        let loader = UserAgentFallbackFixtureLoader(
            rejectionStatus: 200,
            acceptedUserAgent: SubscriptionRequestBuilder.clashMetaCompatibilityUserAgent
        )
        let source = SubscriptionSource(
            name: "Content Gated Airport",
            urlString: "https://strict-airport.test/sub/private-token"
        )

        let result = try await SubscriptionService(httpClient: loader).fetch(source)
        let userAgents = await loader.mainRequestUserAgents

        XCTAssertEqual(result.nodes.count, 1)
        XCTAssertEqual(
            userAgents,
            [
                SubscriptionRequestBuilder.shadowrocketCompatibilityUserAgent,
                SubscriptionRequestBuilder.clashMetaCompatibilityUserAgent
            ]
        )
    }

    func testCustomUserAgentIsNotReplacedByCompatibilityFallbacks() async {
        let loader = UserAgentFallbackFixtureLoader(acceptedUserAgent: "never")
        let source = SubscriptionSource(
            name: "Custom Airport",
            urlString: "https://strict-airport.test/sub/private-token",
            requestOptions: SubscriptionRequestOptions(userAgent: "MyClient/1.0")
        )

        do {
            _ = try await SubscriptionService(httpClient: loader).fetch(source)
            XCTFail("The fixture should reject the custom user agent")
        } catch SubscriptionError.httpStatus(let statusCode) {
            XCTAssertEqual(statusCode, 406)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        let userAgents = await loader.mainRequestUserAgents
        XCTAssertEqual(userAgents, ["MyClient/1.0"])
    }

    func testSuccessfulUnparseableCustomUserAgentResponseDoesNotTriggerFallback() async {
        let loader = UserAgentFallbackFixtureLoader(
            rejectionStatus: 200,
            acceptedUserAgent: "never"
        )
        let source = SubscriptionSource(
            name: "Custom Airport",
            urlString: "https://strict-airport.test/sub/private-token",
            requestOptions: SubscriptionRequestOptions(userAgent: "MyClient/1.0")
        )

        do {
            _ = try await SubscriptionService(httpClient: loader).fetch(source)
            XCTFail("The custom response has no supported nodes")
        } catch SubscriptionError.noSupportedNodes {
            // Expected: a custom user agent is authoritative.
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        let userAgents = await loader.mainRequestUserAgents
        XCTAssertEqual(userAgents, ["MyClient/1.0"])
    }

    func testRateLimitResponseDoesNotTriggerCompatibilityFallbacks() async {
        let loader = UserAgentFallbackFixtureLoader(
            rejectionStatus: 429,
            acceptedUserAgent: "never"
        )
        let source = SubscriptionSource(
            name: "Rate Limited Airport",
            urlString: "https://strict-airport.test/sub/private-token"
        )

        do {
            _ = try await SubscriptionService(httpClient: loader).fetch(source)
            XCTFail("The fixture should remain rate limited")
        } catch SubscriptionError.httpStatus(let statusCode) {
            XCTAssertEqual(statusCode, 429)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        let userAgents = await loader.mainRequestUserAgents
        XCTAssertEqual(userAgents, [SubscriptionRequestBuilder.defaultUserAgent])
    }

    func testFinalClientGatingErrorIsPreservedAfterFallbacksAreExhausted() async {
        let loader = UserAgentFallbackFixtureLoader(acceptedUserAgent: "never")
        let source = SubscriptionSource(
            name: "Strict Airport",
            urlString: "https://strict-airport.test/sub/private-token"
        )

        do {
            _ = try await SubscriptionService(httpClient: loader).fetch(source)
            XCTFail("Every compatibility request should be rejected")
        } catch SubscriptionError.httpStatus(let statusCode) {
            XCTAssertEqual(statusCode, 406)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        let userAgents = await loader.mainRequestUserAgents
        XCTAssertEqual(
            userAgents,
            [
                SubscriptionRequestBuilder.defaultUserAgent,
                SubscriptionRequestBuilder.clashMetaCompatibilityUserAgent
            ]
        )
    }

    func testOrdinarySubscriptionHTTPRequestsAreNotGloballySerialized() async throws {
        let gate = SubscriptionRequestGate()
        let probe = RequestConcurrencyProbe()

        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 1...4 {
                group.addTask {
                    await gate.acquire(needsExclusiveAccess: false)
                    await probe.entered()
                    try await Task.sleep(for: .milliseconds(50))
                    await probe.exited()
                    await gate.release(wasExclusiveAccess: false)
                }
            }
            try await group.waitForAll()
        }

        let maximumActive = await probe.maximumActive
        XCTAssertEqual(maximumActive, 4)
    }

    func testFetcherAcceptsHTTPSubscriptionURL() async throws {
        let source = SubscriptionSource(
            name: "HTTP Airport",
            urlString: "http://http-subscription.test/sub/private-token"
        )

        let result = try await SubscriptionService(
            httpClient: HTTPSubscriptionFixtureLoader()
        ).fetch(source)

        XCTAssertEqual(result.nodes.count, 1)
        XCTAssertEqual(result.nodes.first?.name, "Hong Kong")
    }

    func testFetcherReadsBase64ProviderProfileTitle() async throws {
        let encoded = Data("云帆官方".utf8).base64EncodedString()
        let source = SubscriptionSource(
            name: "example",
            urlString: "https://example.com/sub"
        )

        let result = try await SubscriptionService(
            httpClient: HTTPSubscriptionFixtureLoader(
                headerFields: ["Profile-Title": "base64:\(encoded)"]
            )
        ).fetch(source)

        XCTAssertEqual(result.suggestedName, "云帆官方")
    }

    func testCustomUserAgentIsAppliedToEverySubscriptionRequest() throws {
        let source = SubscriptionSource(
            name: "Custom",
            urlString: "https://example.com/sub",
            requestOptions: SubscriptionRequestOptions(userAgent: "ClashMeta/2.0")
        )
        let url = try XCTUnwrap(URL(string: source.urlString))

        let request = try SubscriptionRequestBuilder().make(url: url, source: source, timeout: 30)

        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "ClashMeta/2.0")
    }

    func testBlankUserAgentFallsBackToTowerDefault() throws {
        let source = SubscriptionSource(
            name: "Default",
            urlString: "https://example.com/sub",
            requestOptions: SubscriptionRequestOptions(userAgent: "  ")
        )
        let url = try XCTUnwrap(URL(string: source.urlString))

        let request = try SubscriptionRequestBuilder().make(url: url, source: source, timeout: 30)

        XCTAssertEqual(
            request.value(forHTTPHeaderField: "User-Agent"),
            SubscriptionRequestBuilder.defaultUserAgent
        )
    }

    func testDNSOverrideAcceptsOnlyHTTPSDoHEndpoints() throws {
        let valid = SubscriptionRequestOptions(
            dnsOverHTTPSURL: "https://1.1.1.1/dns-query"
        )
        XCTAssertEqual(
            try valid.validatedDNSOverHTTPSURL()?.absoluteString,
            "https://1.1.1.1/dns-query"
        )

        let invalid = SubscriptionRequestOptions(dnsOverHTTPSURL: "udp://1.1.1.1:53")
        XCTAssertThrowsError(try invalid.validatedDNSOverHTTPSURL()) { error in
            guard case SubscriptionError.invalidDNSURL = error else {
                return XCTFail("错误类型不正确：\(error)")
            }
        }
    }

    func testRequestOptionsSurviveSnapshotEncoding() throws {
        let source = SubscriptionSource(
            name: "Custom",
            urlString: "https://example.com/sub",
            requestOptions: SubscriptionRequestOptions(
                userAgent: "Shadowrocket/1.0",
                dnsOverHTTPSURL: "https://dns.example/dns-query"
            )
        )

        let data = try JSONEncoder().encode(source)
        let decoded = try JSONDecoder().decode(SubscriptionSource.self, from: data)

        XCTAssertEqual(decoded.requestOptions, source.requestOptions)
    }
}

private final class OversizedSessionFixture: SubscriptionURLSessionLoading, @unchecked Sendable {
    let size: Int
    init(size: Int) { self.size = size }
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        (Data(count: size), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!)
    }
    func finishTasksAndInvalidate() {}
}

extension SubscriptionRequestOptionsTests {
    private func titleResponse(_ headers: [String: String]) -> HTTPURLResponse {
        HTTPURLResponse(url: URL(string: "https://example.com/sub")!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!
    }

    func testContentDispositionPrefersRFC6266ExtendedFileName() {
        let title = SubscriptionService.providerTitle(from: titleResponse([
            "Content-Disposition": "attachment; filename=\"fallback.yaml\"; filename*=UTF-8''%E4%BA%91%E5%B8%86.yaml"
        ]))
        XCTAssertEqual(title, "云帆")
        XCTAssertEqual(
            SubscriptionService.providerTitle(from: titleResponse(["Content-Disposition": "attachment; filename=\"Plain.yaml\""])),
            "Plain"
        )
    }

    func testProfileTitleAcceptsUnpaddedURLSafeBase64() {
        // base64("云帆🚀") = 5LqR5biG8J+agA==
        XCTAssertEqual(SubscriptionService.providerTitle(from: titleResponse(["Profile-Title": "base64:5LqR5biG8J-agA"])), "云帆🚀")
        XCTAssertEqual(SubscriptionService.providerTitle(from: titleResponse(["Profile-Title": "base64:5LqR5biG8J+agA=="])), "云帆🚀")
    }

    func testOversizedSubscriptionBodyIsRejected() async {
        let limit = SubscriptionHTTPClient.maximumResponseBytes
        let client = SubscriptionHTTPClient(
            sharedSession: OversizedSessionFixture(size: limit + 1),
            isolatedSessionFactory: { OversizedSessionFixture(size: limit + 1) },
            applyDNSOverHTTPS: { _ in },
            resetDNS: {}
        )
        do {
            _ = try await client.data(for: URLRequest(url: URL(string: "https://example.com/sub")!), dnsOverHTTPSURL: nil)
            XCTFail("超出上限的响应体必须拒绝")
        } catch {}

        let fitting = SubscriptionHTTPClient(
            sharedSession: OversizedSessionFixture(size: 1024),
            isolatedSessionFactory: { OversizedSessionFixture(size: 1024) },
            applyDNSOverHTTPS: { _ in },
            resetDNS: {}
        )
        let result = try? await fitting.data(for: URLRequest(url: URL(string: "https://example.com/sub")!), dnsOverHTTPSURL: nil)
        XCTAssertEqual(result?.0.count, 1024)
    }
}
