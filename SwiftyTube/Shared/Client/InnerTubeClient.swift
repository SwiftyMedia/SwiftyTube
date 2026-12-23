//
//  InnerTubeClient.swift
//  SwiftyTube
//
//  Created by 686udjie on 03/10/2026.
//

// Minimal transport actor. Returns raw JSON - apps parse
// music vs. video schemas themselves.

import Foundation

/// Shared InnerTube transport.
public actor InnerTubeClient {
    public private(set) var config: SwiftyTubeConfig
    let session: URLSession
    private let decoder: JSONDecoder

    var auth: AuthState

    /// Cached watch-page ytcfg for stats beacons (tokens rotate slowly).
    /// Keyed by service origin since one client only ever serves one host.
    struct StatsYtcfgCache {
        var origin: String
        var value: YouTubeYtcfg
        var fetchedAt: Date
    }

    var statsYtcfg: StatsYtcfgCache?
    /// In-flight `primeVisitorData()` so concurrent resolves share one call.
    var visitorPrimeTask: Task<Void, Never>?
    /// Clients YouTube has retired, skipped by the stream fallback loops.
    let retiredClients = RetiredClients()
    let failingClients = FailingClients()
    /// Clients whose stream URLs passed the Range check recently.
    let trustedClients = TrustedClients()
    /// The same for video URLs, checked apart: a client can serve audio and not video
    let trustedVideoClients = TrustedClients()
    /// Asks the no-login clients for a session that YouTube refuses them for
    var guestCompanion: InnerTubeClient?
    /// Made by `guest()`; apart from `guestCompanion`, which also changes where player requests go
    private var cardGuest: InnerTubeClient?
    private var newGuestsRefusedAt: ContinuousClock.Instant?
    /// Duration lookups (`resolveDuration`) running and waiting; see
    /// `maxDurationFetches`.
    var durationFetches = 0
    var durationWaiters: [CheckedContinuation<Void, Never>] = []
    /// Running reads by number; see `sharedNode`
    var sharedReads: [Int: SharedRead] = [:]
    /// The ones a new caller may still join
    var joinableReads: [SharedRead.Key: Int] = [:]
    var lastReadNumber = 0

    public init(config: SwiftyTubeConfig, auth: AuthState = .guest) {
        self.init(config: config, auth: auth, protocolClasses: nil)
    }

    /// `protocolClasses` lets tests answer requests from a URLProtocol stub.
    init(config: SwiftyTubeConfig, auth: AuthState, protocolClasses: [AnyClass]?) {
        self.config = config
        self.auth = auth

        let sessionConfig = URLSessionConfiguration.default
        if let protocolClasses { sessionConfig.protocolClasses = protocolClasses }
        sessionConfig.timeoutIntervalForRequest = config.timeoutSeconds
        // Private cookie storage: YouTube rotates __Secure-1PSIDTS/3PSIDTS
        // and friends via Set-Cookie on mutations. URLSession stores them
        // here automatically; we mirror them back into `auth.cookies` after
        // each request so the explicit Cookie header stays fresh.
        let cookieStorage = HTTPCookieStorage()
        Self.seed(cookieStorage, with: auth.cookies)
        sessionConfig.httpCookieStorage = cookieStorage
        self.session = URLSession(configuration: sessionConfig)

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        self.decoder = decoder
    }

    // MARK: - Auth

    public func updateAuth(_ auth: AuthState) {
        self.auth = auth
        seedCookieStorage()
        forgetRunningReads()
    }

    /// Rebuilds the private cookie jar from `auth.cookies`. Cookies are
    /// scoped to `.youtube.com` so they apply to both the music and main
    /// hosts; the imported cookie string only ever contains the
    /// youtube.com family.
    private func seedCookieStorage() {
        guard let storage = session.configuration.httpCookieStorage else { return }
        Self.seed(storage, with: auth.cookies)
    }

    /// Replaces everything in `storage` with `cookies`. Static so `init`
    /// can seed the jar before the actor is fully set up.
    private static func seed(_ storage: HTTPCookieStorage, with cookies: [String: String]) {
        storage.removeCookies(since: .distantPast)
        for (name, value) in cookies {
            guard let cookie = HTTPCookie(properties: [
                .name: name,
                .value: value,
                .domain: ".youtube.com",
                .path: "/"
            ]) else { continue }
            storage.setCookie(cookie)
        }
    }

    /// Folds cookies the server rotated during `request` back into
    /// `auth.cookies`, so the next request's explicit Cookie header carries
    /// the fresh __Secure-*PSIDTS/PSIDCC values.
    func absorbRotatedCookies(for request: URLRequest) {
        guard let storage = session.configuration.httpCookieStorage,
              let url = request.url,
              let cookies = storage.cookies(for: url) else { return }
        for cookie in cookies {
            auth.cookies[cookie.name] = cookie.value
        }
    }

    public func currentAuth() -> AuthState {
        auth
    }

    /// New default locale (and Accept-Language) for future requests.
    public func updateLocale(_ locale: YouTubeLocale) {
        guard config.defaultLocale != locale else { return }
        config.defaultLocale = locale
        config.acceptLanguage = "en-\(locale.gl),en;q=0.9"
        forgetGuests()
    }

    /// Turns YouTube's Restricted Mode on or off for future requests
    public func updateRestrictedMode(_ isOn: Bool) {
        guard config.restrictedMode != isOn else { return }
        config.restrictedMode = isOn
        forgetGuests()
    }

    /// They copied the config, so a change to it needs new ones
    private func forgetGuests() {
        guestCompanion = nil
        cardGuest = nil
    }

    /// Asks without the account, for what YouTube only tells guests; kept for the next time
    func guest() -> InnerTubeClient {
        if auth.sapisid == nil { return self }
        if let guest = guestCompanion ?? cardGuest { return guest }
        let guest = InnerTubeClient(config: config, auth: .guest, protocolClasses: session.configuration.protocolClasses)
        cardGuest = guest
        return guest
    }

    // MARK: - Endpoints (raw JSON, app parses)

    /// - Parameter query: Searches within a channel, with its Search tab's `params`
    @available(*, deprecated, renamed: "browseNode")
    public func browse(
        browseId: String? = nil,
        params: String? = nil,
        query: String? = nil,
        continuation: String? = nil,
        formData: [String: Any]? = nil,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil,
        poToken: String? = nil
    ) async throws -> [String: Any] {
        let body = browseBody(
            browseId: browseId, params: params, query: query, continuation: continuation,
            formData: formData, client: client, locale: locale, poToken: poToken
        )
        return try await post(endpoint: "browse", body: body, client: client)
    }

    @available(*, deprecated, renamed: "searchNode")
    public func search(
        query: String,
        params: String? = nil,
        continuation: String? = nil,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> [String: Any] {
        let body = searchBody(query: query, params: params, continuation: continuation, client: client, locale: locale)
        return try await post(endpoint: "search", body: body, client: client)
    }

    @available(*, deprecated, renamed: "nextNode")
    public func next(
        videoId: String? = nil,
        playlistId: String? = nil,
        index: Int? = nil,
        continuation: String? = nil,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> [String: Any] {
        let body = nextBody(
            videoId: videoId, playlistId: playlistId, index: index, continuation: continuation, client: client, locale: locale
        )
        return try await post(endpoint: "next", body: body, client: client)
    }

    public func player(
        videoId: String,
        playlistId: String? = nil,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil,
        options: PlayerRequestOptions = .default
    ) async throws -> [String: Any] {
        let client = client ?? config.defaultClient
        let body = makePlayerBody(
            videoId: videoId,
            playlistId: playlistId,
            client: client,
            locale: locale ?? config.defaultLocale,
            options: options
        )
        return try await post(endpoint: "player", body: body, client: client, bearerToken: options.tvAccessToken)
    }

    /// Typed `/player` decode.
    public func playerResponse<T: Decodable>(
        videoId: String,
        playlistId: String? = nil,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil,
        options: PlayerRequestOptions = .default,
        as type: T.Type = T.self
    ) async throws -> T {
        let client = client ?? config.defaultClient
        func ask(_ innerTube: InnerTubeClient) async throws -> T {
            try await innerTube.ownPlayerResponse(
                videoId: videoId, playlistId: playlistId, client: client, locale: locale, options: options
            )
        }
        // A TV sign-in names its own account, so it never goes through a guest
        guard !client.loginSupported, options.tvAccessToken == nil else { return try await ask(self) }
        // Signed in, the web client still plays what a bot check blocks here
        let isGuest = guestCompanion != nil || auth.sapisid == nil
        do {
            let response = try await ask(guestCompanion ?? self)
            guard isGuest, Self.isBotCheck(response) else { return response }
            return try await askingAsNewGuest(client, ask) ?? response
        } catch where Self.isRefusedSession(error) {
            guard let response = try await askingAsNewGuest(client, ask) else { throw error }
            return response
        }
    }

    private func ownPlayerResponse<T: Decodable>(
        videoId: String,
        playlistId: String?,
        client: YouTubeClient,
        locale: YouTubeLocale?,
        options: PlayerRequestOptions
    ) async throws -> T {
        let body = makePlayerBody(
            videoId: videoId,
            playlistId: playlistId,
            client: client,
            locale: locale ?? config.defaultLocale,
            options: options
        )
        let data = try await postData(endpoint: "player", body: body, client: client, bearerToken: options.tvAccessToken)
        if data.count > Self.offActorParseThreshold {
            return try await Self.decodeOffActor(data, using: decoder)
        }
        return try Self.decode(data, using: decoder)
    }

    /// Asks as up to three new guests and keeps the first that YouTube accepts; nil when it refuses them all
    private func askingAsNewGuest<T>(
        _ client: YouTubeClient,
        _ ask: (InnerTubeClient) async throws -> T
    ) async throws -> T? {
        // Then it isn't the guest id, and every client in the chain would spend a second finding out
        if let newGuestsRefusedAt, ContinuousClock.now - newGuestsRefusedAt < .seconds(30) { return nil }
        for _ in 0..<3 {
            SwiftyTubeLog.notice("\(client.clientName) refused this session; asking as a new guest")
            let guest = InnerTubeClient(config: config, auth: .guest, protocolClasses: session.configuration.protocolClasses)
            await guest.primeVisitorData()
            do {
                let response = try await ask(guest)
                if Self.isBotCheck(response) { continue }
                guestCompanion = guest
                return response
            } catch where Self.isRefusedSession(error) {
                continue
            }
        }
        newGuestsRefusedAt = .now
        return nil
    }

    /// Some sessions and guest ids get "Precondition check failed" from the no-login clients for as long as they last
    private static func isRefusedSession(_ error: Error) -> Bool {
        guard case InnerTubeError.httpError(400, let data) = error else { return false }
        return String(bytes: data, encoding: .utf8)?.contains("FAILED_PRECONDITION") == true
    }

    private static func isBotCheck<T>(_ response: T) -> Bool {
        guard let reason = (response as? PlayerResponse)?.playabilityStatus?.reason else { return false }
        return UnplayableKind(reason: reason) == .botCheck
    }

    // MARK: - Request bodies

    func browseBody(
        browseId: String? = nil,
        params: String? = nil,
        query: String? = nil,
        continuation: String? = nil,
        formData: [String: Any]? = nil,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil,
        poToken: String? = nil
    ) -> [String: Any] {
        var body: [String: Any] = ["context": contextDict(client: client, locale: locale)]
        if let browseId { body["browseId"] = browseId }
        if let params { body["params"] = params }
        if let query { body["query"] = query }
        if let continuation { body["continuation"] = continuation }
        if let formData { body["formData"] = formData }
        if let poToken { body["serviceIntegrityDimensions"] = ["poToken": poToken] }
        return body
    }

    func searchBody(
        query: String,
        params: String? = nil,
        continuation: String? = nil,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) -> [String: Any] {
        var body: [String: Any] = [
            "context": contextDict(client: client, locale: locale),
            "query": query
        ]
        if let params { body["params"] = params }
        if let continuation { body["continuation"] = continuation }
        return body
    }

    func nextBody(
        videoId: String? = nil,
        playlistId: String? = nil,
        index: Int? = nil,
        continuation: String? = nil,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) -> [String: Any] {
        var body: [String: Any] = ["context": contextDict(client: client, locale: locale)]
        if let videoId { body["videoId"] = videoId }
        if let playlistId { body["playlistId"] = playlistId }
        if let index { body["index"] = index }
        // Comments, related rows and transcripts paginate through `next`.
        if let continuation { body["continuation"] = continuation }
        return body
    }

    // MARK: - Core POST

    /// `/player` body.
    private func makePlayerBody(
        videoId: String,
        playlistId: String?,
        client: YouTubeClient,
        locale: YouTubeLocale,
        options: PlayerRequestOptions
    ) -> [String: Any] {
        var body: [String: Any] = [
            "context": contextDict(client: client, locale: locale),
            "videoId": videoId,
            "contentCheckOk": true,
            "racyCheckOk": true
        ]
        if !client.useMusicPlayerEndpoint {
            body["videoCheckOk"] = true
        }
        if let playlistId {
            body["playlistId"] = playlistId
        }
        if let signatureTimestamp = options.signatureTimestamp {
            var contentPlaybackContext: [String: Any] = ["signatureTimestamp": signatureTimestamp]
            if !client.useMusicPlayerEndpoint {
                contentPlaybackContext["html5Preference"] = "HTML5_PREF_WANTS"
            }
            body["playbackContext"] = ["contentPlaybackContext": contentPlaybackContext]
        }
        if let poToken = options.poToken {
            body["serviceIntegrityDimensions"] = ["poToken": poToken]
        }
        if client.isEmbedded {
            body["thirdParty"] = ["embedUrl": "https://www.youtube.com/embed/\(videoId)"]
        }
        // The TV token names its own account, so the cookie session's brand page goes, as its header does
        if options.tvAccessToken != nil, var context = body["context"] as? [String: Any],
           var user = context["user"] as? [String: Any] {
            user["onBehalfOfUser"] = nil
            context["user"] = user
            body["context"] = context
        }
        return body
    }

    func post(
        endpoint: String,
        body: [String: Any],
        client: YouTubeClient?,
        retryPolicy: RetryPolicy = .innerTube,
        bearerToken: String? = nil
    ) async throws -> [String: Any] {
        let data = try await postData(endpoint: endpoint, body: body, client: client, retryPolicy: retryPolicy, bearerToken: bearerToken)
        let json = data.count > Self.offActorParseThreshold
            ? try await Self.parseObjectOffActor(data)
            : try Self.parseObject(data)
        // Every response carries the visitor id; keep the latest for later calls.
        if let responseContext = json["responseContext"] as? [String: Any],
           let visitorData = responseContext["visitorData"] as? String {
            auth.visitorData = visitorData
        }
        return json
    }

    // MARK: - Parsing

    /// Responses larger than this parse off the actor. Home feeds and long
    /// playlists run to megabytes, and parsing one on the actor holds up
    /// every other request on this client (26 ms for 5.5 MB on an M-series
    /// Mac). A `/player` reply is ~70 KB and parses in well under a
    /// millisecond, so it parses in place: the hop to another thread and
    /// back can cost more than that while the app is busy launching.
    static let offActorParseThreshold = 256 * 1024

    static func parseObject(_ data: Data) throws -> [String: Any] {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw InnerTubeError.decodingFailed
        }
        return json
    }

    /// `parseObject` on the global executor, not the actor.
    nonisolated static func parseObjectOffActor(_ data: Data) async throws -> [String: Any] {
        try parseObject(data)
    }

    private static func decode<T: Decodable>(_ data: Data, using decoder: JSONDecoder) throws -> T {
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw InnerTubeError.decodingFailed
        }
    }

    /// `decode` on the global executor, not the actor.
    private nonisolated static func decodeOffActor<T: Decodable>(_ data: Data, using decoder: JSONDecoder) async throws -> T {
        try decode(data, using: decoder)
    }

    func postData(
        endpoint: String,
        body: [String: Any],
        client: YouTubeClient?,
        retryPolicy: RetryPolicy = .innerTube,
        bearerToken: String? = nil
    ) async throws -> Data {
        // Before, as a running read misses the change; after, as one started meanwhile can too
        let isChange = Self.changesAccount(endpoint)
        if isChange { forgetRunningReads() }
        defer { if isChange { forgetRunningReads() } }
        let client = client ?? config.defaultClient
        let requestID = String(UUID().uuidString.prefix(8))
        let request = RequestBuilder.buildRequest(
            config: config,
            endpoint: endpoint,
            body: body,
            client: client,
            auth: auth,
            bearerToken: bearerToken
        )
        let hasCookie = request.value(forHTTPHeaderField: "Cookie") != nil
        let hasAuth = request.value(forHTTPHeaderField: "Authorization") != nil
        let hasAuthUser = request.value(forHTTPHeaderField: "X-Goog-AuthUser") != nil
        let authAvailable = auth.sapisid != nil && !auth.cookies.isEmpty
        let sapisid = auth.sapisid != nil ? "yes" : "no"
        let visitorData = auth.visitorData != nil ? "yes" : "no"
        let dataSyncId = auth.dataSyncId != nil ? "yes" : "no"
        let poToken = body["serviceIntegrityDimensions"] != nil ? "yes" : "no"
        let url = request.url?.absoluteString ?? "?"
        SwiftyTubeLog.debug(
            "[HTTP][\(requestID)] → \(endpoint) url=\(url)"
                + " client=\(client.clientName)/\(client.clientVersion) clientId=\(client.clientId)"
                + " clientLoginSupported=\(client.loginSupported) authAvailable=\(authAvailable)"
                + " cookies=\(auth.cookies.count) sapisid=\(sapisid) visitorData=\(visitorData)"
                + " dataSyncId=\(dataSyncId) hasCookie=\(hasCookie) hasAuth=\(hasAuth)"
                + " hasAuthUser=\(hasAuthUser) poToken=\(poToken)"
                + " body=\(Self.bodyDiagnostics(body))"
        )
        let data = try await retryPolicy.run(
            { try await Self.postOnce(request: request, session: session, requestID: requestID, endpoint: endpoint) },
            isRetryable: Self.isRetryable,
            onRetry: { attempt, error in
                SwiftyTubeLog.debug("[HTTP][\(requestID)] retry=\(attempt + 1) endpoint=\(endpoint) error=\(error.localizedDescription)")
            }
        )
        absorbRotatedCookies(for: request)
        return data
    }

    private nonisolated static func postOnce(
        request: URLRequest,
        session: URLSession,
        requestID: String,
        endpoint: String
    ) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            SwiftyTubeLog.error("[HTTP][\(requestID)] ← endpoint=\(endpoint) invalid response")
            throw InnerTubeError.invalidResponse
        }
        let status = httpResponse.statusCode
        let contentType = httpResponse.value(forHTTPHeaderField: "Content-Type") ?? "none"
        let responseHeaders = httpResponse.allHeaderFields.keys.compactMap { $0 as? String }.sorted().joined(separator: ",")
        SwiftyTubeLog.debug(
            "[HTTP][\(requestID)] ← endpoint=\(endpoint) status=\(status)"
                + " bytes=\(data.count) contentType=\(contentType) headers=[\(responseHeaders)]"
        )
        guard (200 ... 299).contains(httpResponse.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? "<binary>"
            SwiftyTubeLog.error("[HTTP][\(requestID)] errorBody=\(body.prefix(1000))")
            throw InnerTubeError.httpError(statusCode: httpResponse.statusCode, data: data)
        }
        return data
    }

    nonisolated static func bodyDiagnostics(_ body: [String: Any]) -> String {
        let keys = body.keys.sorted().joined(separator: ",")
        let context = body["context"] as? [String: Any]
        let client = context?["client"] as? [String: Any]
        let user = context?["user"] as? [String: Any]
        let clientName = client?["clientName"] as? String ?? "?"
        let clientVersion = client?["clientVersion"] as? String ?? "?"
        let browseID = body["browseId"] as? String ?? "-"
        let onBehalf = user?["onBehalfOfUser"] != nil ? "yes" : "no"
        let continuation = body["continuation"] as? String
        let queryLength = (body["query"] as? String)?.count ?? 0
        return "keys=[\(keys)] contextClient=\(clientName)/\(clientVersion)"
            + " userOnBehalfOfUser=\(onBehalf) browseId=\(browseID)"
            + " continuation=\(continuation == nil ? "no" : "yes") queryLength=\(queryLength)"
    }

    private nonisolated static let isRetryable: @Sendable (Error) -> Bool = { error in
        if case InnerTubeError.httpError(let code, _) = error {
            // 5xx and rate-limits are transient; 4xx (bad request, blocked) are not.
            return code >= 500 || code == 429
        }
        switch error {
        case InnerTubeError.decodingFailed, InnerTubeError.invalidResponse:
            // A 200 with an undecodable body will not recover by retrying.
            return false
        case is CancellationError:
            return false
        case let urlError as URLError:
            return urlError.code != .cancelled
        default:
            return true
        }
    }

    // MARK: - Context

    func contextDict(
        client: YouTubeClient?,
        locale: YouTubeLocale?
    ) -> [String: Any] {
        let client = client ?? config.defaultClient
        let locale = locale ?? config.defaultLocale

        var clientDict: [String: Any] = [
            "clientName": client.clientName,
            "clientVersion": client.clientVersion,
            "gl": locale.gl,
            "hl": locale.hl,
            // youtube.com always sends these; signed-in WEB browse of a podcast playlist 400s without them
            "timeZone": config.timeZone.identifier,
            "utcOffsetMinutes": config.timeZone.secondsFromGMT() / 60
        ]
        if let visitorData = auth.visitorData {
            clientDict["visitorData"] = visitorData
        }
        if client.includeUserAgentInContext {
            clientDict["userAgent"] = client.userAgent
        }
        if let osName = client.osName { clientDict["osName"] = osName }
        if let osVersion = client.osVersion { clientDict["osVersion"] = osVersion }
        if let deviceMake = client.deviceMake { clientDict["deviceMake"] = deviceMake }
        if let deviceModel = client.deviceModel { clientDict["deviceModel"] = deviceModel }
        if let androidSdkVersion = client.androidSdkVersion {
            clientDict["androidSdkVersion"] = androidSdkVersion
        }
        if let platform = client.platform { clientDict["platform"] = platform }
        if let clientScreen = client.clientScreen { clientDict["clientScreen"] = clientScreen }
        if let embedUrl = client.embedUrl {
            clientDict["embedUrl"] = embedUrl
        }

        var context: [String: Any] = [
            "client": clientDict,
            "request": ["internalExperimentFlags": [] as [String], "useSsl": true]
        ]
        // DATASYNC_ID is only needed for explicit delegated/channel sessions.
        // Sending it for the normal signed-in account makes WEB browse and
        // account_menu return a generic backend 500.
        var user: [String: Any] = ["lockedSafetyMode": config.restrictedMode]
        // A brand channel acts through its page id, as youtube.com's delegated sessions do
        if client.loginSupported, let pageId = auth.pageId { user["onBehalfOfUser"] = pageId }
        context["user"] = user
        return context
    }
}
