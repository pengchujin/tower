import Foundation
import Network
import UIKit

enum TowerPlatform {
    static var isMac: Bool {
        #if targetEnvironment(macCatalyst)
        true
        #else
        ProcessInfo.processInfo.isiOSAppOnMac
        #endif
    }
}

enum MacClientImportCapability {
    static func copiesSubscription(target: ClientTarget, isMac: Bool, surgeSchemeAvailable: Bool) -> Bool {
        isMac && (target == .clashMac || (target == .surgeMac && !surgeSchemeAvailable))
    }

    @MainActor
    static var surgeSchemeAvailable: Bool {
        UIApplication.shared.canOpenURL(URL(string: "surgeconfig:///install-config")!)
    }
}

enum DirectImportError: LocalizedError, Equatable {
    case unsupportedTarget(ClientTarget)
    case invalidSchemeURL
    case localServerFailed

    var errorDescription: String? {
        switch self {
        case .unsupportedTarget(let target):
            String(localized: "\(target.name) 暂不支持完整配置的一键导入")
        case .invalidSchemeURL:
            String(localized: "无法生成客户端导入链接")
        case .localServerFailed:
            String(localized: "无法启动本机临时导入服务")
        }
    }
}

struct ClientImportURLBuilder {
    static func make(
        target: ClientTarget,
        configurationURL: URL,
        displayName: String = TowerBrand.localizedName,
        contentMode: ExportContentMode = .fullConfiguration,
        importRevision: String = UUID().uuidString,
        importDate: Date = .now
    ) throws -> URL {
        let encodedURL = encode(configurationURL.absoluteString)
        let encodedName = encode(displayName)
        let value: String

        switch target {
        case .surge:
            guard contentMode == .fullConfiguration else { throw DirectImportError.unsupportedTarget(target) }
            value = "surge:///install-config?url=\(encodedURL)"
        case .surgeMac:
            guard contentMode == .fullConfiguration else { throw DirectImportError.unsupportedTarget(target) }
            // Mac 6.7+ registers this alias; it does not collide with Surge iOS.
            value = "surgeconfig:///install-config?url=\(encodedURL)"
        case .clash:
            value = "stash://install-config?url=\(encodedURL)"
        case .clashVerge:
            value = "clash-verge://install-config?url=\(encodedURL)"
        case .mihomoParty:
            value = "mihomo://install-config?url=\(encodedURL)&name=\(encodedName)"
        case .flClash:
            value = "flclash://install-config?url=\(encodedURL)"
        case .clashMac:
            throw DirectImportError.unsupportedTarget(target)
        case .pharos:
            // Pharos Pro 1.8.8 (TF build 144, App Store 2026-12-02) imports a
            // profile from `pharos://install-config` (t.me/Pharos_x_Announcements/297).
            // The notes give no parameters; `url=`, the Clash-family
            // convention, imported the profile on a device (2026-12-04).
            value = "pharos://install-config?url=\(encodedURL)"
        case .clashApple:
            value = "clashmeta://install-config?url=\(encodedURL)"
        case .clashMi:
            // Clash Mi registers its own scheme alongside the generic clash
            // route. Supplying the stable Tower URL makes its URL-derived
            // profile id update in place on later imports.
            value = "clashmi://install-config?url=\(encodedURL)&name=\(encodedName)"
        case .karing:
            // Karing's published integration route accepts a complete Clash
            // configuration URL and an optional display name. It silently
            // skips a URL it already has ("already exists, skip add" in its
            // scheme_handler.dart) instead of updating that profile, so the
            // stable Tower URL only worked after deleting the old profile.
            var components = URLComponents(url: configurationURL, resolvingAgainstBaseURL: false)
            let existingItems = components?.queryItems ?? []
            components?.queryItems = existingItems + [
                URLQueryItem(name: "tower-import", value: importRevision)
            ]
            let uniqueURL = components?.url ?? configurationURL
            // Its profile names must be unique too ("备注已存在"), so each
            // import is labelled with the moment it was exported.
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "MM-dd HH:mm:ss"
            let uniqueName = "\(displayName) \(formatter.string(from: importDate))"
            value = "karing://install-config?url=\(encode(uniqueURL.absoluteString))&name=\(encode(uniqueName))"
        case .shadowrocket:
            // The remark is a URL fragment: a space or `#` in the name made
            // the whole link invalid, so it is percent-encoded like the others.
            value = contentMode == .nodesOnly
                ? "shadowrocket://add/\(configurationURL.absoluteString)#\(encodedName)"
                : "shadowrocket://config/add/\(configurationURL.absoluteString)"
        case .loon:
            if contentMode == .nodesOnly {
                var components = URLComponents(url: configurationURL, resolvingAgainstBaseURL: false)
                let existingItems = components?.queryItems ?? []
                components?.queryItems = existingItems + [
                    URLQueryItem(name: "tower-import", value: importRevision)
                ]
                let refreshableURL = components?.url ?? configurationURL
                value = "loon://import?nodelist=\(encode(refreshableURL.absoluteString))"
            } else {
                value = "loon://import?sub=\(encodedURL)"
            }
        // A single slash, not two: Egern's documented form is `egern:/…`, so
        // the path carries no authority component.
        case .egern:
            value = "egern:/profiles/new?url=\(encodedURL)&name=\(encodedName)"
        // Two slashes here, unlike Egern: Hiddify's parser rejects any link
        // with no authority component (`!uri.hasAuthority` returns nil), so the
        // host segment has to be present even though it goes unread.
        case .hiddify:
            // Current Hiddify releases use one import route for v2ray node
            // subscriptions, Clash YAML and sing-box JSON. The title belongs
            // in Profile-Title; a percent-encoded fragment is displayed
            // literally by current Hiddify releases.
            value = "hiddify://import/\(configurationURL.absoluteString)"
        case .singBox:
            // Official sing-box clients document remote-profile import using
            // the URL as a query item and the display name as a fragment.
            value = "sing-box://import-remote-profile?url=\(encodedURL)#\(encodedName)"
        case .anywhere:
            guard contentMode == .nodesOnly else { throw DirectImportError.unsupportedTarget(target) }
            // Anywhere extracts the whole suffix, then percent-decodes it once.
            value = "anywhere://add-proxy?link=\(encodedURL)"
        case .v2box:
            guard contentMode == .nodesOnly else {
                throw DirectImportError.unsupportedTarget(target)
            }
            value = "v2box://install-sub?url=\(encodedURL)&name=\(encodedName)"
        case .quanx:
            guard contentMode == .nodesOnly else {
                throw DirectImportError.unsupportedTarget(target)
            }
            // The resource line is comma-separated `key=value` pairs, so a `,`
            // or `=` in the tag would end it early or add a bogus option.
            let tag = displayName
                .components(separatedBy: CharacterSet(charactersIn: ",=").union(.newlines).union(.controlCharacters))
                .joined(separator: " ")
                .trimmingCharacters(in: .whitespaces)
            let safeURL = configurationURL.absoluteString.replacingOccurrences(of: ",", with: "%2C")
            let resource: [String: [String]] = [
                "server_remote": ["\(safeURL), tag=\(tag.isEmpty ? TowerBrand.localizedName : tag), as-policy=static"]
            ]
            guard let data = try? JSONSerialization.data(withJSONObject: resource, options: [.sortedKeys]),
                  let json = String(data: data, encoding: .utf8) else {
                throw DirectImportError.invalidSchemeURL
            }
            value = "quantumult-x:///add-resource?remote-resource=\(encode(json))"
        }

        guard let url = URL(string: value) else {
            throw DirectImportError.invalidSchemeURL
        }
        return url
    }

    private static func encode(_ value: String) -> String {
        let unreserved = CharacterSet.alphanumerics
            .union(CharacterSet(charactersIn: "-._~"))
        return value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value
    }
}

enum DirectImportAccessTokenStore {
    private static let key = "direct-import-access-token"

    static func loadOrCreate(defaults: UserDefaults = .standard) -> String {
        if let existing = defaults.string(forKey: key), existing.count >= 24 {
            return existing
        }
        return rotate(defaults: defaults)
    }

    /// Reset gives the loopback import path a new secret, as it does the LAN one.
    @discardableResult
    static func rotate(defaults: UserDefaults = .standard) -> String {
        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        defaults.set(token, forKey: key)
        return token
    }
}

extension Notification.Name {
    static let towerDirectImportShouldStop = Notification.Name("com.jzb.tower.directImportShouldStop")
}

@MainActor
final class DirectImportService {
    typealias BeginBackgroundTask = @MainActor (@escaping @MainActor @Sendable () -> Void) -> UIBackgroundTaskIdentifier
    typealias EndBackgroundTask = @MainActor (UIBackgroundTaskIdentifier) -> Void

    private var server: LocalConfigurationServer?
    private var expirationTask: Task<Void, Never>?
    private var lifecycleGeneration = UUID()
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private let beginBackgroundTask: BeginBackgroundTask
    private let endBackgroundTask: EndBackgroundTask
    private let holdsBackgroundAssertion: Bool
    private let observers = NotificationObservers()

    init(
        holdsBackgroundAssertion: Bool = !TowerPlatform.isMac,
        notificationCenter: NotificationCenter = .default,
        beginBackgroundTask: @escaping BeginBackgroundTask = { expiration in
            UIApplication.shared.beginBackgroundTask(withName: "TowerDirectImport", expirationHandler: expiration)
        },
        endBackgroundTask: @escaping EndBackgroundTask = { UIApplication.shared.endBackgroundTask($0) }
    ) {
        self.holdsBackgroundAssertion = holdsBackgroundAssertion
        self.beginBackgroundTask = beginBackgroundTask
        self.endBackgroundTask = endBackgroundTask
        observers.observe(.towerDirectImportShouldStop, in: notificationCenter) { [weak self] in
            self?.stop()
        }
        guard holdsBackgroundAssertion else { return }
        // Back in the foreground the assertion is released but the server is
        // kept; leaving again takes a new one, so the next client switch
        // within the 3 minutes still finds the server running.
        observers.observe(UIApplication.didBecomeActiveNotification, in: notificationCenter) { [weak self] in
            self?.endBackgroundExecution()
        }
        observers.observe(UIApplication.willResignActiveNotification, in: notificationCenter) { [weak self] in
            guard let self, self.server != nil else { return }
            self.beginBackgroundExecution()
        }
    }

    /// Whether the loopback server is currently serving, for tests.
    var isServing: Bool { server != nil }
    /// Whether a background assertion is currently held, for tests.
    var holdsBackgroundTask: Bool { backgroundTask != .invalid }

    func prepare(_ configuration: GeneratedConfiguration) async throws -> URL {
        guard configuration.target.supportsDirectImport(mode: configuration.contentMode) else {
            throw DirectImportError.unsupportedTarget(configuration.target)
        }
        let localURL = try await prepareLocalResource(configuration)
        do {
            return try ClientImportURLBuilder.make(
                target: configuration.target,
                configurationURL: localURL,
                displayName: configuration.profileName,
                contentMode: configuration.contentMode
            )
        } catch {
            stop()
            throw error
        }
    }

    /// Manual node subscription import uses the same bounded loopback handoff as a scheme
    /// import. Unlike LAN sharing, this exposes only a loopback resource.
    func prepareNodeSubscriptionURL(_ configuration: GeneratedConfiguration) async throws -> URL {
        guard configuration.target.copiesAggregatedSubscription(mode: configuration.contentMode) else {
            throw DirectImportError.unsupportedTarget(configuration.target)
        }
        return try await prepareLocalResource(configuration)
    }

    private func prepareLocalResource(_ configuration: GeneratedConfiguration) async throws -> URL {
        let previousServer = server
        server = nil
        stop()
        let generation = lifecycleGeneration
        await previousServer?.stopAndWait()
        guard lifecycleGeneration == generation else { throw CancellationError() }

        let server = LocalConfigurationServer(configuration: configuration)
        let localURL = try await server.start()
        guard lifecycleGeneration == generation else {
            server.stop()
            throw CancellationError()
        }
        self.server = server
        beginBackgroundExecution()

        expirationTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(180))
            } catch {
                return
            }
            self?.stop()
        }
        return localURL
    }

    func stop() {
        lifecycleGeneration = UUID()
        expirationTask?.cancel()
        expirationTask = nil
        server?.stop()
        server = nil
        endBackgroundExecution()
    }

    private func beginBackgroundExecution() {
        guard holdsBackgroundAssertion, backgroundTask == .invalid else { return }
        // UIKit calls the expiration handler on the main thread and requires
        // `endBackgroundTask` before it returns. Hopping through a `Task`
        // returned first and left the assertion open, which the watchdog
        // punishes. `stop()` ends it synchronously here, as the LAN lease does.
        backgroundTask = beginBackgroundTask { [weak self] in
            self?.stop()
        }
    }

    private func endBackgroundExecution() {
        guard backgroundTask != .invalid else { return }
        let identifier = backgroundTask
        backgroundTask = .invalid
        endBackgroundTask(identifier)
    }
}

/// Block-based notification observers removed when their owner goes away.
/// Kept outside the main-actor service so its nonisolated `deinit` can clean up.
private final class NotificationObservers: @unchecked Sendable {
    private var tokens: [(NotificationCenter, NSObjectProtocol)] = []

    /// UIKit posts application lifecycle notifications on the main thread;
    /// delivering them in place (no queue) keeps the handler synchronous.
    func observe(_ name: Notification.Name, in center: NotificationCenter, perform: @escaping @MainActor () -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { perform() }
        }
        tokens.append((center, token))
    }

    deinit {
        for (center, token) in tokens { center.removeObserver(token) }
    }
}

final class LocalConfigurationServer: @unchecked Sendable {
    static let fixedLoopbackPort: UInt16 = 65_172

    private let queue = DispatchQueue(label: "com.jzb.tower.direct-import")
    private let body: Data
    /// Anywhere's AJSON form, for requests that carry `X-Anywhere-Format`.
    private let ajsonBody: Data?
    private let fileName: String
    private let contentType: String
    private let profileName: String
    private let profileTitle: String
    private let nodeSubscriptionTarget: ClientTarget?
    private let token: String

    /// Exposed for tests: the name and type the client will see.
    var servedFileName: String { fileName }
    var servedContentType: String { contentType }
    /// A stable, app-private endpoint lets clients recognize the next import as
    /// the same Tower profile. The listener still exists for only 3 minutes.
    var configurationURL: URL {
        var base = URL(string: "http://127.0.0.1:\(port)/\(token)")!
            .deletingLastPathComponent()
            .appendingPathComponent(profileName, isDirectory: true)
            .appendingPathComponent(token, isDirectory: true)
        // A later Loon / Shadowrocket .txt import must not serve a different
        // dialect from a previously copied Surge resource URL.
        if let nodeSubscriptionTarget {
            base.appendPathComponent("nodes-\(nodeSubscriptionTarget.rawValue)", isDirectory: true)
        }
        return base.appendingPathComponent(fileName, isDirectory: false)
    }
    private let stateLock = NSLock()
    private var listener: NWListener?
    private var isStopped = false
    private let connections: LocalHTTPConnections
    private let preferredPort: UInt16
    /// The fixed port, unless another process holds it (see `start()`).
    private var _port: UInt16
    var port: UInt16 { stateLock.withLock { _port } }

    /// Open connections, for tests.
    var openConnectionCount: Int { connections.count }

    init(
        configuration: GeneratedConfiguration,
        token: String = DirectImportAccessTokenStore.loadOrCreate(),
        preferredPort: UInt16 = fixedLoopbackPort
    ) {
        connections = LocalHTTPConnections(queue: queue)
        self.preferredPort = preferredPort
        _port = preferredPort
        body = Data(configuration.content.utf8)
        ajsonBody = configuration.anywhereAJSON.map { Data($0.utf8) }
        nodeSubscriptionTarget = configuration.target.copiesAggregatedSubscription(mode: configuration.contentMode)
            ? configuration.target : nil
        self.token = token
        // Share sheets and URL-scheme clients receive exactly the same stable,
        // localized profile name instead of creating timestamped duplicates.
        fileName = configuration.fileName
        profileName = configuration.profileName
        profileTitle = "base64:\(Data(configuration.profileName.utf8).base64EncodedString())"
        contentType = switch configuration.fileExtension {
        case "yaml": "application/yaml; charset=utf-8"
        case "json": "application/json; charset=utf-8"
        default: "text/plain; charset=utf-8"
        }
    }

    /// Listens on the fixed loopback port so clients see the same URL on every
    /// import. When another process holds that port (another app on the Mac,
    /// for instance) it falls back to any free port rather than failing: that
    /// import gets a new URL, which is better than no import.
    func start() async throws -> URL {
        let fixed = NWEndpoint.Port(rawValue: preferredPort) ?? .any
        // The previous import's sockets can take a moment to release the
        // port, and only a clash that persists should cost the stable URL.
        for attempt in 0..<3 {
            if attempt > 0 { try? await Task.sleep(for: .milliseconds(150)) }
            if stateLock.withLock({ isStopped }) { throw DirectImportError.localServerFailed }
            if let bound = try? await listen(on: fixed) {
                stateLock.withLock { _port = bound }
                return configurationURL
            }
        }
        if stateLock.withLock({ isStopped }) { throw DirectImportError.localServerFailed }
        let bound = try await listen(on: .any)
        stateLock.withLock { _port = bound }
        return configurationURL
    }

    private func listen(on port: NWEndpoint.Port) async throws -> UInt16 {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host("127.0.0.1"), port: port)
        let listener: NWListener
        do { listener = try NWListener(using: parameters) } catch { throw DirectImportError.localServerFailed }
        let accepted: Bool = stateLock.withLock {
            guard !isStopped else { return false }
            self.listener = listener
            return true
        }
        guard accepted else {
            listener.cancel()
            throw DirectImportError.localServerFailed
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else {
                connection.cancel()
                return
            }
            self.serve(connection)
        }
        do {
            let bound = try await LocalHTTPListener.start(listener, on: queue, error: DirectImportError.localServerFailed)
            stateLock.withLock { _port = bound }
            return bound
        } catch {
            stateLock.withLock {
                if self.listener === listener { self.listener = nil }
            }
            throw error
        }
    }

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

    /// Wait for the fixed port to be released before preparing a new export.
    /// Connections still waiting for their client to close hold the port too.
    func stopAndWait() async {
        let active: NWListener? = stateLock.withLock {
            isStopped = true
            let current = listener
            listener = nil
            return current
        }
        guard let listener = active else {
            connections.closeAll()
            return
        }
        let resumed = LocalHTTPStopResumeFlag()
        await withCheckedContinuation { continuation in
            queue.async { [connections] in
                connections.closeAllOnQueue()
                if case .cancelled = listener.state {
                    if resumed.claim() { continuation.resume() }
                    return
                }
                let previousHandler = listener.stateUpdateHandler
                listener.stateUpdateHandler = { state in
                    previousHandler?(state)
                    if case .cancelled = state, resumed.claim() { continuation.resume() }
                }
                listener.cancel()
            }
        }
    }

    private func serve(_ connection: NWConnection) {
        guard connections.admit(connection) else { return }
        LocalHTTPRequestReader.read(connection, on: queue) { [weak self] data in
            guard let self, let data else {
                connection.cancel()
                return
            }

            let request = String(decoding: data, as: UTF8.self)
            let firstLine = request.components(separatedBy: "\r\n").first ?? ""
            let requestTarget = firstLine.split(separator: " ").dropFirst().first.map(String.init) ?? ""
            let requestPath = requestTarget.split(separator: "?", maxSplits: 1).first.map(String.init) ?? requestTarget
            let matchesPath = Self.matchesRequestPath(requestPath, configurationURL: self.configurationURL)
            let isHead = firstLine.hasPrefix("HEAD ") && matchesPath
            let isGet = firstLine.hasPrefix("GET ") && matchesPath

            guard isHead || isGet else {
                self.send(
                    Data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8),
                    on: connection
                )
                return
            }

            let (body, contentType) = self.response(forRequestHeaders: request)
            let header = """
            HTTP/1.1 200 OK\r
            Content-Type: \(contentType)\r
            Content-Length: \(body.count)\r
            Content-Disposition: \(ExportFilePresentation.contentDisposition(fileName: self.fileName))\r
            Profile-Title: \(self.profileTitle)\r
            Cache-Control: no-store\r
            Connection: close\r
            \r

            """
            var response = Data(header.utf8)
            if isGet { response.append(body) }
            self.send(response, on: connection)
        }
    }

    /// The AJSON document goes only to an Anywhere release that says it reads
    /// it; every other request gets the share-link list.
    func response(forRequestHeaders request: String) -> (body: Data, contentType: String) {
        guard let ajsonBody else { return (body, contentType) }
        let formatHeader = Self.header(AnywhereExport.ajsonFormatHeader, in: request)
        guard AnywhereExport.acceptsAJSON(formatHeader: formatHeader) else { return (body, contentType) }
        return (ajsonBody, "application/json; charset=utf-8")
    }

    /// The raw value after `name:` (case-insensitive) in the header block.
    private static func header(_ name: String, in request: String) -> String? {
        let prefix = name.lowercased() + ":"
        return request.components(separatedBy: "\r\n").dropFirst()
            .prefix { !$0.isEmpty }
            .first { $0.lowercased().hasPrefix(prefix) }
            .map { String($0.dropFirst(prefix.count)) }
    }

    /// Clients may normalize percent escapes or send UTF-8 paths. Decode once,
    /// then compare the complete path, including the private token and filename.
    static func matchesRequestPath(_ path: String, configurationURL: URL) -> Bool {
        guard let decoded = path.removingPercentEncoding else { return false }
        return decoded == configurationURL.path(percentEncoded: false)
    }

    private func send(_ data: Data, on connection: NWConnection) {
        LocalHTTPResponseWriter.send(data, on: connection, queue: queue)
    }
}

private final class LocalHTTPStopResumeFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.withLock {
            guard !claimed else { return false }
            claimed = true
            return true
        }
    }
}
