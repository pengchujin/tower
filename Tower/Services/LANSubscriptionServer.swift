import Darwin
import Foundation
import Network

enum LANSubscriptionRoutingError: LocalizedError, Equatable {
    case unsupportedTarget
    case unknownUserAgent

    var errorDescription: String? {
        switch self {
        case .unsupportedTarget:
            String(localized: "不支持这个 target 参数")
        case .unknownUserAgent:
            String(localized: "无法识别客户端，请在链接末尾指定 target=clash、surge、surfboard、loon、quanx、shadowrocket、sing-box、hiddify 或 egern")
        }
    }
}

enum LANSubscriptionServerError: LocalizedError {
    case failedToStart
    case noWiFiAddress

    var errorDescription: String? {
        switch self {
        case .failedToStart:
            String(localized: "局域网订阅服务启动失败")
        case .noWiFiAddress:
            // Says "Wi-Fi or wired" because the same message reaches a Mac on
            // Ethernet, where telling the user to connect Wi-Fi sends them
            // looking for a fault that is not there.
            String(localized: "没有找到局域网地址，请先接入 Wi-Fi 或有线网络")
        }
    }
}

/// Formats exposed by Tower's LAN endpoint.
///
/// This is intentionally separate from ``ClientTarget`` because LAN URLs also
/// expose format aliases such as Surfboard and automatic User-Agent routing.
enum LANSubscriptionFormat: String, CaseIterable, Identifiable, Equatable {
    case clash
    case stash
    case surge
    case surfboard
    case shadowrocket
    case loon
    case quanx
    case singBox = "sing-box"
    case hiddify
    case egern
    /// Pharos Pro reads Clash.Meta YAML but not every mihomo extension, so it
    /// gets its own generator instead of the Clash Mi dialect `clash` serves.
    case pharos
    /// Base64 list of standard share links (`vmess://`, `vless://`…), the
    /// subscription body v2rayNG, v2rayN and V2Box read. They cannot parse a
    /// Clash or sing-box profile: v2rayNG imported zero nodes from one.
    case v2ray

    var id: String { rawValue }

    /// The existing generator whose document dialect this LAN client reads.
    var generationTarget: ClientTarget {
        switch self {
        case .clash: .clashMi
        case .stash: .clash
        // Surfboard is a first-class target in subconverter, whose converter
        // emits its Surge-compatible dialect via proxyToSurge(..., -3, ...).
        // Keep its URL and UA routing distinct while reusing Tower's Surge
        // generator instead of maintaining a misleading second generator.
        case .surge, .surfboard: .surge
        case .shadowrocket: .shadowrocket
        case .loon: .loon
        case .quanx: .quanx
        case .singBox: .singBox
        case .hiddify: .hiddify
        case .egern: .egern
        case .pharos: .pharos
        case .v2ray: .v2box
        }
    }

    /// Share-link clients have no rules or groups, so their LAN body is the
    /// generator's node list, the same as the V2Box export.
    var generationContentMode: ExportContentMode {
        self == .v2ray ? .nodesOnly : .fullConfiguration
    }

    var displayName: String {
        switch self {
        case .clash: "Clash / Clash Verge / ClashMac / Clash Mi / Karing / OpenClash / Nikki"
        case .stash: "Stash"
        case .surge: "Surge"
        case .surfboard: "Surfboard"
        case .shadowrocket: "Shadowrocket"
        case .loon: "Loon"
        case .quanx: "Quantumult X"
        case .singBox: "Sing-box"
        case .hiddify: "Hiddify"
        case .egern: "Egern"
        case .pharos: "Pharos Pro"
        case .v2ray: "V2Box / v2rayNG / v2rayN"
        }
    }

    /// Official client/project artwork bundled in the asset catalog. The LAN
    /// destination menu is also a client picker, so using the same identities
    /// as those apps is clearer than unrelated SF Symbols.
    var appIconAssetName: String {
        switch self {
        case .clash: "ClientClash"
        case .stash: "ClientStash"
        case .surge: "ClientSurge"
        case .surfboard: "ClientSurfboard"
        case .shadowrocket: "ClientShadowrocket"
        case .loon: "ClientLoon"
        case .quanx: "ClientQuantumultX"
        case .singBox: "ClientSingBox"
        case .hiddify: "ClientHiddify"
        case .egern: "ClientEgern"
        case .pharos: "ClientPharos"
        case .v2ray: "ClientV2Box"
        }
    }

    /// A format-specific capability list overrides the app-specific filter
    /// only when the two clients share a document dialect but not a protocol
    /// matrix. sing-box has none: `ClientTarget.singBox` is its authoritative
    /// table. A wider list here let TrustTunnel nodes into groups with no
    /// outbound behind them ("outbound not found") and sent MASQUE to a 1.14
    /// core that rejects the whole profile.
    var supportedKindsOverride: Set<ProxyKind>? {
        switch self {
        case .surfboard:
            ConfigurationGenerator.surfboardKinds.filter { ClientTarget.surge.supports($0) }
        default:
            nil
        }
    }

    /// Surfboard reads the Surge profile but documents fewer proxy options;
    /// the generator skips and counts what its manual does not list.
    var surgeDialect: SurgeDialect {
        self == .surfboard ? .surfboard : .surge
    }

    init?(target: ClientTarget) {
        switch target {
        case .clash: self = .stash
        case .clashApple, .clashVerge, .clashMac, .flClash, .mihomoParty, .clashMi, .karing: self = .clash
        case .pharos: self = .pharos
        case .surge, .surgeMac: self = .surge
        case .shadowrocket: self = .shadowrocket
        case .loon: self = .loon
        case .quanx: self = .quanx
        case .hiddify: self = .hiddify
        case .singBox: self = .singBox
        case .egern: self = .egern
        case .v2box: self = .v2ray
        case .anywhere: return nil
        }
    }
}

enum LANSubscriptionTargetResolver {
    static func resolveFormat(
        explicitTarget: String?,
        userAgent: String?
    ) throws -> LANSubscriptionFormat {
        let explicit = normalizedTarget(explicitTarget)
        if let explicit, !explicit.isEmpty, explicit != "auto" {
            guard let format = explicitFormats[explicit] else {
                throw LANSubscriptionRoutingError.unsupportedTarget
            }
            return format
        }

        let agent = normalizedUserAgent(userAgent) ?? ""
        guard !agent.isEmpty else { throw LANSubscriptionRoutingError.unknownUserAgent }

        // More specific app names must be checked before their embedded core:
        // Karing and Hiddify both name the sing-box core in their agents.
        if agent.contains("shadowrocket") { return .shadowrocket }
        if agent.contains("quantumult") || agent.contains("quanx") { return .quanx }
        if agent.contains("hiddify") { return .hiddify }
        if agent.contains("karing") { return .clash }
        if agent.contains("stash") { return .stash }
        if agent.contains("pharos") { return .pharos }
        // The official sing-box apps identify as SFA (Android), SFI (iOS),
        // SFM (macOS) and SFT (tvOS).
        if agent.contains("sing-box") || agent.contains("singbox")
            || ["sfa/", "sfi/", "sfm/", "sft/"].contains(where: agent.hasPrefix) { return .singBox }
        // Clash Party (formerly Mihomo Party) reports "clash-party"/"mihomo".
        if agent.contains("openclash") || agent.contains("nikki") || agent.contains("clash") || agent.contains("mihomo") { return .clash }
        if agent.contains("surfboard") { return .surfboard }
        if agent.contains("surge") { return .surge }
        if agent.contains("loon") { return .loon }
        if agent.contains("egern") { return .egern }
        // "v2rayN/7.x" on Windows, "v2rayNG/2.3.15" on Android (seen on device).
        // V2RayU, v2RayTun and NekoBox / NekoRay read the same share-link list;
        // a NekoBox that prefers Clash says so and was matched above.
        if ["v2rayn", "v2box", "v2rayu", "v2raytun", "nekobox", "nekoray"].contains(where: agent.contains) { return .v2ray }
        throw LANSubscriptionRoutingError.unknownUserAgent
    }

    /// Compatibility API for callers that only need the generator dialect.
    static func resolve(explicitTarget: String?, userAgent: String?) throws -> ClientTarget {
        try resolveFormat(explicitTarget: explicitTarget, userAgent: userAgent).generationTarget
    }

    private static let explicitFormats: [String: LANSubscriptionFormat] = [
        "clash": .clash,
        "clash-apple": .clash,
        "clash-mi": .clash,
        "clashmi": .clash,
        "karing": .clash,
        "pharos": .pharos,
        "clash-verge": .clash,
        "clashverge": .clash,
        "clashmac": .clash,
        "flclash": .clash,
        "mihomo-party": .clash,
        "openclash": .clash,
        "nikki": .clash,
        "mihomo": .clash,
        "stash": .stash,
        "surge": .surge,
        "surge-mac": .surge,
        "surfboard": .surfboard,
        "shadowrocket": .shadowrocket,
        "shadow-rocket": .shadowrocket,
        "loon": .loon,
        "quanx": .quanx,
        "quantumult": .quanx,
        "quantumult-x": .quanx,
        "quantumultx": .quanx,
        "hiddify": .hiddify,
        "sing-box": .singBox,
        "singbox": .singBox,
        "egern": .egern,
        "v2ray": .v2ray,
        "v2rayng": .v2ray,
        "v2rayn": .v2ray,
        "v2box": .v2ray
    ]

    static func normalized(_ value: String?) -> String? {
        normalizedTarget(value)
    }

    private static func normalizedTarget(_ value: String?) -> String? {
        guard let value else { return nil }
        let decoded = value.removingPercentEncoding ?? value
        return decoded.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// HTTP `User-Agent` headers are never percent-encoded; passing them
    /// through `removingPercentEncoding` turns a literal `%` into `nil`.
    private static func normalizedUserAgent(_ value: String?) -> String? {
        value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

struct LANSubscriptionHTTPResponse: Equatable {
    let statusCode: Int
    let headers: [String: String]
    let body: Data

    func serialized() -> Data {
        let reason = switch statusCode {
        case 200: "OK"
        case 400: "Bad Request"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        default: "Error"
        }
        var lines = ["HTTP/1.1 \(statusCode) \(reason)"]
        lines.append(contentsOf: headers.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" })
        lines.append("Connection: close")
        lines.append("")
        lines.append("")
        var data = Data(lines.joined(separator: "\r\n").utf8)
        data.append(body)
        return data
    }
}

enum LANSubscriptionHTTPRouter {
    static func response(
        request: String,
        token: String,
        configuration: (ClientTarget) -> GeneratedConfiguration
    ) -> LANSubscriptionHTTPResponse {
        response(
            request: request,
            token: token,
            formatConfiguration: { configuration($0.generationTarget) }
        )
    }

    static func response(
        request: String,
        token: String,
        exactClientConfiguration: ((ClientTarget) -> GeneratedConfiguration)? = nil,
        nodeConfiguration: ((ClientTarget) -> GeneratedConfiguration)? = nil,
        formatConfiguration: (LANSubscriptionFormat) -> GeneratedConfiguration
    ) -> LANSubscriptionHTTPResponse {
        let plan = plan(request: request, token: token,
                        offersExactClients: exactClientConfiguration != nil,
                        offersNodes: nodeConfiguration != nil)
        switch plan {
        case .respond(let response):
            return response
        case .generate(let generation):
            let generated: GeneratedConfiguration
            switch generation.source {
            case .nodes(let client): generated = nodeConfiguration!(client)
            case .exactClient(let client): generated = exactClientConfiguration!(client)
            case .format(let format): generated = formatConfiguration(format)
            }
            return response(for: generation, generated: generated)
        }
    }

    /// The same routing with providers that may suspend, so the server can
    /// let generation run off the main actor.
    @MainActor
    static func response(
        request: String,
        token: String,
        exactClientConfiguration: (@MainActor (ClientTarget) async -> GeneratedConfiguration)?,
        nodeConfiguration: (@MainActor (ClientTarget) async -> GeneratedConfiguration)?,
        formatConfiguration: @MainActor (LANSubscriptionFormat) async -> GeneratedConfiguration
    ) async -> LANSubscriptionHTTPResponse {
        let plan = plan(request: request, token: token,
                        offersExactClients: exactClientConfiguration != nil,
                        offersNodes: nodeConfiguration != nil)
        switch plan {
        case .respond(let response):
            return response
        case .generate(let generation):
            let generated: GeneratedConfiguration
            switch generation.source {
            case .nodes(let client): generated = await nodeConfiguration!(client)
            case .exactClient(let client): generated = await exactClientConfiguration!(client)
            case .format(let format): generated = await formatConfiguration(format)
            }
            return response(for: generation, generated: generated)
        }
    }

    enum Source: Equatable {
        case nodes(ClientTarget)
        case exactClient(ClientTarget)
        case format(LANSubscriptionFormat)
    }

    struct Generation: Equatable {
        let source: Source
        let format: LANSubscriptionFormat
        let isHead: Bool
    }

    enum Plan: Equatable {
        case respond(LANSubscriptionHTTPResponse)
        case generate(Generation)
    }

    private static func response(for generation: Generation, generated: GeneratedConfiguration) -> LANSubscriptionHTTPResponse {
        let payload = Data(generated.content.utf8)
        return LANSubscriptionHTTPResponse(
            statusCode: 200,
            headers: [
                // The served document decides the type: a format may override
                // its target's extension (Shadowrocket's YAML is one).
                "Content-Type": contentType(forFileExtension: generated.fileExtension),
                "Content-Length": String(payload.count),
                "Content-Disposition": ExportFilePresentation.contentDisposition(fileName: generated.fileName),
                "Cache-Control": "no-store",
                "Profile-Update-Interval": "24",
                "X-Tower-Target": generation.format.rawValue
            ],
            body: generation.isHead ? Data() : payload
        )
    }

    /// Everything about a request that does not need a configuration.
    static func plan(request: String, token: String, offersExactClients: Bool, offersNodes: Bool) -> Plan {
        let lines = request.components(separatedBy: "\r\n")
        let parts = (lines.first ?? "").split(separator: " ", maxSplits: 2).map(String.init)
        guard parts.count == 3 else { return .respond(error(status: 400, message: "请求格式无效")) }

        let method = parts[0].uppercased()
        guard method == "GET" || method == "HEAD" else {
            return .respond(LANSubscriptionHTTPResponse(
                statusCode: 405,
                headers: ["Allow": "GET, HEAD", "Content-Length": "0"],
                body: Data()
            ))
        }

        guard let components = URLComponents(string: "http://tower.local\(parts[1])") else {
            return .respond(error(status: 400, message: "请求地址无效"))
        }
        let pathParts = components.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard pathParts.count == 2,
              ["sub", "download"].contains(pathParts[0]),
              pathParts[1] == token else {
            return .respond(LANSubscriptionHTTPResponse(
                statusCode: 404,
                headers: ["Content-Length": "0", "Cache-Control": "no-store"],
                body: Data()
            ))
        }

        let headers = parseHeaders(lines.dropFirst())
        let explicitTarget = components.queryItems?
            .first(where: { $0.name.lowercased() == "target" })?
            .value ?? "auto"

        let format: LANSubscriptionFormat
        do {
            format = try LANSubscriptionTargetResolver.resolveFormat(
                explicitTarget: explicitTarget,
                userAgent: headers["user-agent"]
            )
        } catch let error as LANSubscriptionRoutingError {
            return .respond(self.error(status: 400, message: error.localizedDescription))
        } catch {
            return .respond(self.error(status: 400, message: "无法识别客户端"))
        }

        // Normalized like the format lookup, so `?target=Surge-Mac` reaches
        // the Surge Mac generator rather than plain Surge.
        let exactClient = LANSubscriptionTargetResolver.normalized(explicitTarget).flatMap(ClientTarget.init(rawValue:))
        // Mode belongs to the URL, never to the currently selected export tab.
        let modeValues = components.queryItems?.filter { $0.name.lowercased() == "content" } ?? []
        guard modeValues.count <= 1 else { return .respond(error(status: 400, message: "Invalid content mode")) }
        let modeValue = modeValues.isEmpty ? ExportContentMode.fullConfiguration.rawValue : (modeValues[0].value ?? "")
        guard let mode = ExportContentMode(rawValue: modeValue) else {
            return .respond(error(status: 400, message: "Invalid content mode"))
        }
        let source: Source
        if mode == .nodesOnly {
            guard let exactClient, exactClient.copiesAggregatedSubscription(mode: mode), offersNodes else {
                return .respond(error(status: 400, message: "Unsupported node subscription"))
            }
            source = .nodes(exactClient)
        } else if let exactClient, [.surgeMac, .clashMac].contains(exactClient), offersExactClients {
            source = .exactClient(exactClient)
        } else {
            source = .format(format)
        }
        return .generate(Generation(source: source, format: format, isHead: method == "HEAD"))
    }

    private static func parseHeaders(_ lines: ArraySlice<String>) -> [String: String] {
        lines.reduce(into: [String: String]()) { result, line in
            let pair = line.split(separator: ":", maxSplits: 1).map(String.init)
            guard pair.count == 2 else { return }
            result[pair[0].trimmingCharacters(in: .whitespaces).lowercased()] =
                pair[1].trimmingCharacters(in: .whitespaces)
        }
    }

    private static func contentType(forFileExtension fileExtension: String) -> String {
        switch fileExtension {
        case "yaml": "application/yaml; charset=utf-8"
        case "json": "application/json; charset=utf-8"
        default: "text/plain; charset=utf-8"
        }
    }

    private static func error(status: Int, message: String) -> LANSubscriptionHTTPResponse {
        let body = Data(message.utf8)
        return LANSubscriptionHTTPResponse(
            statusCode: status,
            headers: [
                "Content-Type": "text/plain; charset=utf-8",
                "Content-Length": String(body.count),
                "Cache-Control": "no-store"
            ],
            body: body
        )
    }
}

enum LANSubscriptionURLBuilder {
    static func make(
        host: String,
        port: UInt16,
        token: String,
        target: String?,
        contentMode: ExportContentMode = .fullConfiguration
    ) throws -> URL {
        var components = URLComponents()
        components.scheme = "http"
        components.host = host
        components.port = Int(port)
        components.path = "/sub/\(token)"
        components.queryItems = [URLQueryItem(name: "target", value: target ?? "auto")]
        if contentMode != .fullConfiguration {
            components.queryItems?.append(URLQueryItem(name: "content", value: contentMode.rawValue))
        }
        guard let url = components.url else { throw LANSubscriptionServerError.failedToStart }
        return url
    }
}

enum LANSubscriptionAccessTokenStore {
    private static let key = "lan-subscription-access-token"

    static func loadOrCreate(defaults: UserDefaults = .standard) -> String {
        if let existing = defaults.string(forKey: key), existing.count >= 24 {
            return existing
        }
        return rotate(defaults: defaults)
    }

    @discardableResult
    static func rotate(defaults: UserDefaults = .standard) -> String {
        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        defaults.set(token, forKey: key)
        return token
    }
}

struct LANSubscriptionListenerEnvironment {
    static let fixedWiFiPort: UInt16 = 65_171

    let advertisedAddress: () -> String?
    let parameters: () -> NWParameters
    /// Used when ``parameters`` cannot be bound, typically because the fixed
    /// port is taken.
    var fallbackParameters: (() -> NWParameters)?

    /// Listens on every LAN interface, optionally pinned to Wi-Fi.
    ///
    /// On iPhone the pin is a safety rail: without it the listener can settle
    /// on cellular, where "local network" means the carrier's network. On a Mac
    /// running this same binary the pin is actively wrong — an Ethernet or dock
    /// connection matches no Wi-Fi interface, so the listener advertises an
    /// address nothing can reach.
    static func networkListening(pinnedToWiFi: Bool) -> Self {
        func parameters(port: NWEndpoint.Port) -> NWParameters {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            if pinnedToWiFi {
                parameters.requiredInterfaceType = .wifi
            }
            parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host("0.0.0.0"), port: port)
            return parameters
        }
        return Self(
            // A Wi-Fi-pinned listener is not reachable through a hotspot bridge.
            advertisedAddress: { LANIPv4Address.currentLANAddress(includesBridges: !pinnedToWiFi) },
            parameters: { parameters(port: NWEndpoint.Port(rawValue: fixedWiFiPort)!) },
            fallbackParameters: { parameters(port: .any) }
        )
    }

    /// "Designed for iPhone" is not Mac Catalyst — it is this exact iOS binary
    /// under the macOS sandbox — so the platform cannot be told apart at
    /// compile time and this has to be a runtime question.
    static let wifi = networkListening(pinnedToWiFi: !TowerPlatform.isMac)

    static let loopback = Self(
        advertisedAddress: { "127.0.0.1" },
        parameters: {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            parameters.requiredLocalEndpoint = .hostPort(
                host: NWEndpoint.Host("127.0.0.1"),
                port: .any
            )
            return parameters
        }
    )
}

final class LANSubscriptionServer: @unchecked Sendable {
    /// Providers may suspend, so configuration generation can run off the main
    /// actor; a synchronous closure is accepted as-is.
    typealias ConfigurationProvider = @MainActor (LANSubscriptionFormat) async -> GeneratedConfiguration
    typealias ClientConfigurationProvider = @MainActor (ClientTarget) async -> GeneratedConfiguration

    let token: String
    private let queue = DispatchQueue(label: "com.jzb.tower.lan-subscription")
    private let configurationProvider: ConfigurationProvider
    private let exactClientConfiguration: ClientConfigurationProvider?
    private let nodeConfiguration: ClientConfigurationProvider?
    private let listenerEnvironment: LANSubscriptionListenerEnvironment
    private let connections: LocalHTTPConnections
    private let headerTimeout: TimeInterval
    private let stateLock = NSLock()
    private var listener: NWListener?
    private var isStopped = false

    init(
        token: String,
        listenerEnvironment: LANSubscriptionListenerEnvironment = .wifi,
        connectionLimit: Int = LocalHTTPConnections.defaultLimit,
        headerTimeout: TimeInterval = LocalHTTPRequestReader.headerTimeout,
        exactClientConfiguration: ClientConfigurationProvider? = nil,
        nodeConfiguration: ClientConfigurationProvider? = nil,
        configurationProvider: @escaping ConfigurationProvider
    ) {
        self.token = token
        self.listenerEnvironment = listenerEnvironment
        self.configurationProvider = configurationProvider
        self.exactClientConfiguration = exactClientConfiguration
        self.nodeConfiguration = nodeConfiguration
        self.headerTimeout = headerTimeout
        connections = LocalHTTPConnections(queue: queue, limit: connectionLimit)
    }

    /// Open connections, for tests.
    var openConnectionCount: Int { connections.count }

    func start() async throws -> URL {
        guard let address = listenerEnvironment.advertisedAddress() else {
            throw LANSubscriptionServerError.noWiFiAddress
        }
        var port: UInt16?
        var failure: Error = LANSubscriptionServerError.failedToStart
        // A listener stopped a moment ago may still hold the fixed port, so it
        // is tried twice: clients keep this URL as their subscription address.
        for attempt in 0..<2 where port == nil {
            if attempt > 0 { try? await Task.sleep(for: .milliseconds(300)) }
            if stopped { throw LANSubscriptionServerError.failedToStart }
            do { port = try await listen(using: listenerEnvironment.parameters()) } catch { failure = error }
        }
        if port == nil, !stopped, let fallback = listenerEnvironment.fallbackParameters {
            // Another process holds the port. A saved URL then needs updating,
            // which still beats not sharing at all.
            port = try await listen(using: fallback())
        }
        guard let port, !stopped else { throw failure }
        return try LANSubscriptionURLBuilder.make(host: address, port: port, token: token, target: nil)
    }

    private var stopped: Bool {
        stateLock.withLock { isStopped }
    }

    private func listen(using parameters: NWParameters) async throws -> UInt16 {
        let listener: NWListener
        do { listener = try NWListener(using: parameters) } catch { throw LANSubscriptionServerError.failedToStart }
        let accepted: Bool = stateLock.withLock {
            guard !isStopped else { return false }
            self.listener = listener
            return true
        }
        guard accepted else {
            listener.cancel()
            throw LANSubscriptionServerError.failedToStart
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else {
                connection.cancel()
                return
            }
            self.serve(connection)
        }
        do {
            return try await LocalHTTPListener.start(listener, on: queue, error: LANSubscriptionServerError.failedToStart)
        } catch {
            stateLock.withLock {
                if self.listener === listener { self.listener = nil }
            }
            throw error
        }
    }

    /// Closes the listener and every connection still in flight.
    func stop() {
        let active: NWListener? = stateLock.withLock {
            isStopped = true
            let current = listener
            listener = nil
            return current
        }
        active?.cancel()
        connections.closeAll()
    }

    private func serve(_ connection: NWConnection) {
        guard connections.admit(connection) else { return }
        LocalHTTPRequestReader.read(connection, on: queue, timeout: headerTimeout) { [weak self] data in
            guard let self, let data else {
                connection.cancel()
                return
            }
            let request = String(decoding: data, as: UTF8.self)
            Task { @MainActor [weak self] in
                guard let self else {
                    connection.cancel()
                    return
                }
                let response = await LANSubscriptionHTTPRouter.response(
                    request: request,
                    token: self.token,
                    exactClientConfiguration: self.exactClientConfiguration,
                    nodeConfiguration: self.nodeConfiguration,
                    formatConfiguration: self.configurationProvider
                )
                let bytes = response.serialized()
                self.queue.async {
                    LocalHTTPResponseWriter.send(bytes, on: connection, queue: self.queue)
                }
            }
        }
    }
}

enum LANIPv4Address {
    struct Candidate: Equatable {
        let name: String
        let address: String
    }

    /// The address to hand out for this device on its LAN.
    ///
    /// Named for the LAN rather than for Wi-Fi because the same code answers on
    /// a Mac, where the interface carrying the LAN is usually Ethernet.
    ///
    /// `includesBridges` must match how the listener is bound: an iPhone
    /// listener pinned to Wi-Fi cannot be reached through the Personal
    /// Hotspot's `bridge100`, so advertising that address would hand out a URL
    /// that never answers.
    static func currentLANAddress(includesBridges: Bool = TowerPlatform.isMac) -> String? {
        preferredAddress(among: interfaceCandidates(), includesBridges: includesBridges)
    }

    /// en0 first (Wi-Fi on iPhone, the built-in port on a Mac), then other
    /// `en*` interfaces, then bridges, each by name and address. A total order:
    /// the previous comparator answered "en0 comes first" for both (a, b) and
    /// (b, a) when en0 had two addresses, which `sorted` may trap on.
    static func preferredAddress(among candidates: [Candidate], includesBridges: Bool) -> String? {
        func rank(_ name: String) -> Int {
            if name == "en0" { return 0 }
            if name.hasPrefix("en") { return 1 }
            return 2
        }
        return candidates
            .filter { $0.name.hasPrefix("en") || (includesBridges && $0.name.hasPrefix("bridge")) }
            .filter { isPrivateLANAddress($0.address) }
            .min { lhs, rhs in
                (rank(lhs.name), lhs.name, lhs.address) < (rank(rhs.name), rhs.name, rhs.address)
            }?
            .address
    }

    private static func interfaceCandidates() -> [Candidate] {
        var firstAddress: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&firstAddress) == 0, let firstAddress else { return [] }
        defer { freeifaddrs(firstAddress) }

        var candidates: [Candidate] = []
        var pointer: UnsafeMutablePointer<ifaddrs>? = firstAddress
        while let interface = pointer?.pointee {
            defer { pointer = interface.ifa_next }
            guard let socketAddress = interface.ifa_addr,
                  socketAddress.pointee.sa_family == UInt8(AF_INET) else { continue }

            let flags = Int32(interface.ifa_flags)
            // IFF_RUNNING: an unplugged Ethernet port can stay "up" with a
            // stale address that nothing can reach.
            guard flags & IFF_UP != 0, flags & IFF_RUNNING != 0, flags & IFF_LOOPBACK == 0 else { continue }
            let name = String(cString: interface.ifa_name)
            // iPhone Wi-Fi is `en*`, as is Mac Ethernet; `bridge*` is Personal
            // Hotspot or Mac Internet Sharing. Cellular `pdp_ip*` and VPN
            // `utun*` addresses are not reachable from the LAN.
            guard name.hasPrefix("en") || name.hasPrefix("bridge") else { continue }

            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let result = getnameinfo(
                socketAddress,
                socklen_t(socketAddress.pointee.sa_len),
                &host,
                socklen_t(host.count),
                nil,
                0,
                NI_NUMERICHOST
            )
            guard result == 0 else { continue }
            candidates.append(Candidate(name: name, address: String(cString: host)))
        }
        return candidates
    }

    private static func isPrivateLANAddress(_ address: String) -> Bool {
        let octets = address.split(separator: ".").compactMap { Int($0) }
        guard octets.count == 4 else { return false }
        if octets[0] == 10 { return true }
        if octets[0] == 172, (16...31).contains(octets[1]) { return true }
        if octets[0] == 192, octets[1] == 168 { return true }
        return false
    }
}

/// TCP may split HTTP headers across packets. Bound both memory and idle time.
enum LocalHTTPRequestReader {
    static let headerTimeout: TimeInterval = 10
    static let maximumHeaderBytes = 32_768

    /// Calls `completion` once, on `queue`, with the request head, or with nil
    /// when the peer closed, failed or sent more than a request head may be.
    ///
    /// The idle timeout covers only reading the head: it is cancelled as soon
    /// as the head is complete, so a slow configuration or transfer that
    /// follows is never cut off by it. A connection that times out is
    /// cancelled and `completion` is not called — there is nobody to answer.
    static func read(
        _ connection: NWConnection,
        on queue: DispatchQueue,
        timeout: TimeInterval = headerTimeout,
        completion: @escaping (Data?) -> Void
    ) {
        let state = ReadState()
        let timer = DispatchWorkItem { [weak connection] in
            guard !state.isFinished else { return }
            state.isFinished = true
            connection?.cancel()
        }
        state.timer = timer
        queue.asyncAfter(deadline: .now() + timeout, execute: timer)
        receive(connection, accumulated: Data(), state: state) { data in
            guard !state.isFinished else { return }
            state.isFinished = true
            state.timer?.cancel()
            state.timer = nil
            completion(data)
        }
    }

    /// Touched only on the connection's queue.
    private final class ReadState: @unchecked Sendable {
        var isFinished = false
        var timer: DispatchWorkItem?
    }

    private static func receive(
        _ connection: NWConnection,
        accumulated: Data,
        state: ReadState,
        completion: @escaping (Data?) -> Void
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: maximumHeaderBytes - accumulated.count) { data, _, finished, error in
            guard !state.isFinished else { return }
            var buffer = accumulated
            if let data { buffer.append(data) }
            if buffer.range(of: Data("\r\n\r\n".utf8)) != nil {
                completion(buffer)
            } else if finished || error != nil || buffer.count >= maximumHeaderBytes {
                completion(nil)
            } else {
                receive(connection, accumulated: buffer, state: state, completion: completion)
            }
        }
    }
}

/// Sends a complete HTTP/1.1 response and closes the connection gracefully.
enum LocalHTTPResponseWriter {
    static let drainTimeout: TimeInterval = 10

    /// `.finalMessage` with `isComplete` marks the end of what this side will
    /// ever send, so TCP follows the body with a FIN instead of the socket
    /// being torn down right after the bytes were merely queued. The rest of
    /// the request is then read and discarded until the client closes (or a
    /// short deadline passes): closing a socket with unread input sends a RST,
    /// which can make the client drop a response it has not finished reading.
    static func send(_ data: Data, on connection: NWConnection, queue: DispatchQueue,
                     drainTimeout: TimeInterval = drainTimeout) {
        connection.send(
            content: data,
            contentContext: .finalMessage,
            isComplete: true,
            completion: .contentProcessed { error in
                guard error == nil else {
                    connection.cancel()
                    return
                }
                let deadline = DispatchWorkItem { [weak connection] in connection?.cancel() }
                queue.asyncAfter(deadline: .now() + drainTimeout, execute: deadline)
                drain(connection) {
                    deadline.cancel()
                    connection.cancel()
                }
            }
        )
    }

    private static func drain(_ connection: NWConnection, then done: @escaping () -> Void) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { _, _, finished, error in
            if finished || error != nil {
                done()
            } else {
                drain(connection, then: done)
            }
        }
    }
}

/// Connections a local HTTP server has accepted and not yet closed. Every
/// method runs on the server's queue.
final class LocalHTTPConnections: @unchecked Sendable {
    /// A handful of clients refresh at once in practice; the bound keeps a
    /// misbehaving device on the LAN from piling up generation work.
    static let defaultLimit = 16
    /// Nothing a local client does should hold a connection longer than this.
    static let defaultLifetime: TimeInterval = 120

    private let queue: DispatchQueue
    private let limit: Int
    private let lifetime: TimeInterval
    private var active: [ObjectIdentifier: NWConnection] = [:]
    private var isClosed = false

    init(queue: DispatchQueue, limit: Int = defaultLimit, lifetime: TimeInterval = defaultLifetime) {
        self.queue = queue
        self.limit = limit
        self.lifetime = lifetime
    }

    /// Starts `connection` if there is room, otherwise refuses it.
    func admit(_ connection: NWConnection) -> Bool {
        guard !isClosed, active.count < limit else {
            connection.cancel()
            return false
        }
        let id = ObjectIdentifier(connection)
        active[id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.active.removeValue(forKey: id)
            default:
                break
            }
        }
        queue.asyncAfter(deadline: .now() + lifetime) { [weak connection] in connection?.cancel() }
        connection.start(queue: queue)
        return true
    }

    /// Closes every connection in flight and refuses new ones.
    func closeAll() {
        queue.async { [self] in closeAllOnQueue() }
    }

    /// ``closeAll()`` for a caller already on the server's queue. A connection
    /// waiting for its client to close still holds the server's port, so this
    /// has to run before the port is bound again.
    func closeAllOnQueue() {
        dispatchPrecondition(condition: .onQueue(queue))
        isClosed = true
        let connections = Array(active.values)
        active.removeAll()
        for connection in connections { connection.cancel() }
    }

    /// For tests: how many connections are open right now.
    var count: Int { queue.sync { active.count } }
}

enum LocalHTTPListener {
    /// Starts `listener` and waits until it is ready, returning its port, or
    /// until it fails. A failed listener is cancelled before this throws.
    static func start(_ listener: NWListener, on queue: DispatchQueue, error: Error) async throws -> UInt16 {
        try await withCheckedThrowingContinuation { continuation in
            let resumed = ResumeFlag()
            listener.stateUpdateHandler = { [weak listener] state in
                switch state {
                case .ready:
                    guard !resumed.value, let port = listener?.port else { return }
                    resumed.value = true
                    continuation.resume(returning: port.rawValue)
                case .failed:
                    listener?.cancel()
                    guard !resumed.value else { return }
                    resumed.value = true
                    continuation.resume(throwing: error)
                case .cancelled:
                    guard !resumed.value else { return }
                    resumed.value = true
                    continuation.resume(throwing: error)
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    /// Touched only on the listener's queue.
    private final class ResumeFlag: @unchecked Sendable { var value = false }
}
