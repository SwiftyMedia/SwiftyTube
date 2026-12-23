//
//  InnerTubeClient+Actions.swift
//  SwiftyTube
//
//  Created by 686udjie on 03/10/2026.
//

import Foundation

// Account, library and queue endpoints. Parsing stays in apps.
public extension InnerTubeClient {
    // MARK: - Auth state

    /// Loads persisted session fields from the app's store.
    func loadState(from store: any AuthStateProvider) async {
        let cookies = await store.cookies()
        let sapisid = await store.sapisid()
        let visitorData = await store.visitorData()
        let dataSyncId = await store.dataSyncId()
        let authUserIndex = await store.authUserIndex()
        let pageId = await store.pageId()
        SwiftyTubeLog.debug(
            "[Auth] loadState: cookies=\(cookies.count)"
                + " sapisid=\(sapisid != nil ? "yes" : "no")"
                + " visitorData=\(visitorData != nil ? "yes" : "no")"
                + " dataSyncId=\(dataSyncId != nil ? "yes" : "no")"
                + " brandChannel=\(pageId != nil ? "yes" : "no")"
        )
        auth = AuthState(
            cookies: cookies,
            sapisid: sapisid,
            visitorData: visitorData,
            dataSyncId: dataSyncId,
            authUserIndex: authUserIndex,
            pageId: pageId
        )
        forgetRunningReads()
    }

    /// Ensures visitorData is set, fetching it via the home tab if needed.
    func ensureVisitorData(
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws {
        if auth.visitorData != nil { return }
        let homeId = config.service == .music ? "FEmusic_home" : "FEwhat_to_watch"
        _ = try await browseNode(browseId: homeId, client: client, locale: locale)
    }

    /// Playback-grade visitor data for a client that has none, via the
    /// `guide` endpoint (about 150 ms) and the home browse if that comes
    /// back without one. `visitor_id` is not enough: VISIONOS still returns
    /// no streams with the visitor data it hands out. No-op once set;
    /// concurrent callers share one request; failures are ignored.
    func primeVisitorData() async {
        if auth.visitorData != nil { return }
        if let visitorPrimeTask {
            await visitorPrimeTask.value
            return
        }
        let task = Task { [self] in
            let body: [String: Any] = ["context": contextDict(client: nil, locale: nil)]
            _ = try? await post(endpoint: "guide", body: body, client: nil, retryPolicy: .singleAttempt)
            if auth.visitorData == nil {
                try? await ensureVisitorData()
            }
        }
        visitorPrimeTask = task
        await task.value
        visitorPrimeTask = nil
    }

    /// Duration only, via the iOS client.
    func fetchDuration(videoId: String) async throws -> Int {
        let response: PlayerResponse = try await playerResponse(videoId: videoId, client: .iOS)
        guard let lengthSeconds = response.videoDetails?.lengthSeconds,
              let duration = Int(lengthSeconds) else {
            throw InnerTubeError.decodingFailed
        }
        DurationCache.set(videoId, duration)
        return duration
    }

    /// Resolves a channel avatar when a feed/search renderer omits it.
    /// Search lockups can contain the channel name but neither channel ID nor
    /// avatar; `/player` provides the ID and the channel header provides the
    /// canonical avatar image.
    func resolveChannelAvatar(videoId: String) async -> String? {
        do {
            let playerJSON = try await player(videoId: videoId, client: .iOS)
            guard let videoDetails = playerJSON["videoDetails"] as? [String: Any],
                  let channelId = videoDetails["channelId"] as? String,
                  channelId.hasPrefix("UC") else {
                SwiftyTubeLog.debug("[AvatarResolve] no channelId videoId=\(videoId)")
                return nil
            }
            return YouTubeChannelParser.avatarURL(in: try await browseNode(browseId: channelId, client: .web))
        } catch {
            SwiftyTubeLog.debug("[AvatarResolve] failed videoId=\(videoId) error=\(error)")
            return nil
        }
    }

    /// Most `/player` requests `resolveDuration` keeps in flight. A screen of
    /// song rows asks for a dozen or more durations at once; the rest wait
    /// so they don't crowd out the request that starts playback.
    static let maxDurationFetches = 4

    /// Cached duration, else fetch. Nil while another task fetches, or if
    /// the caller is cancelled (a row scrolled away) before its turn.
    func resolveDuration(videoId: String) async -> Int? {
        if let cached = DurationCache.get(videoId), cached > 0 {
            return cached
        }
        guard !DurationCache.isPending(videoId) else { return nil }
        DurationCache.markPending(videoId)
        await acquireDurationSlot()
        defer { releaseDurationSlot() }
        guard !Task.isCancelled else {
            DurationCache.clearPending(videoId)
            return nil
        }
        do {
            return try await fetchDuration(videoId: videoId)
        } catch {
            DurationCache.clearPending(videoId)
            return nil
        }
    }

    private func acquireDurationSlot() async {
        if durationFetches < Self.maxDurationFetches {
            durationFetches += 1
            return
        }
        await withCheckedContinuation { durationWaiters.append($0) }
    }

    /// Hands the slot straight to the next waiter, if any.
    private func releaseDurationSlot() {
        if durationWaiters.isEmpty {
            durationFetches -= 1
        } else {
            durationWaiters.removeFirst().resume()
        }
    }

    // MARK: - Pagination

    /// All pages via continuations. Throws on repeats/cap instead of
    /// returning partial data: callers sweep remote state against the result,
    /// so a truncated page must fail the section, not corrupt the library.
    func paginateNodes<T>(
        browseId: String,
        params: String? = nil,
        maxPages: Int = 50,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil,
        parse: @escaping (JSONNode) -> [T],
        continuation: @escaping (JSONNode) -> String?
    ) async throws -> [T] {
        var allItems: [T] = []
        var token: String?
        var seenTokens = Set<String>()
        var pages = 0
        repeat {
            let page: JSONNode
            if let token {
                page = try await browseNode(continuation: token)
            } else {
                page = try await browseNode(browseId: browseId, params: params, client: client, locale: locale)
            }
            allItems.append(contentsOf: parse(page))
            token = continuation(page)
            pages += 1
            if let token, !seenTokens.insert(token).inserted {
                throw InnerTubeError.truncatedResponse("paginate \(browseId): repeated continuation token")
            }
            if pages >= maxPages {
                throw InnerTubeError.truncatedResponse("paginate \(browseId): hit \(maxPages)-page cap")
            }
        } while token != nil
        return allItems
    }

    /// `paginateNodes` for dictionary parsers
    @available(*, deprecated, renamed: "paginateNodes")
    func paginate<T>(
        browseId: String,
        params: String? = nil,
        maxPages: Int = 50,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil,
        parse: @escaping ([String: Any]) -> [T],
        continuation: @escaping ([String: Any]) -> String?
    ) async throws -> [T] {
        try await paginateNodes(
            browseId: browseId, params: params, maxPages: maxPages, client: client, locale: locale,
            parse: { parse($0.dictionary ?? [:]) }, continuation: { continuation($0.dictionary ?? [:]) }
        )
    }

    // MARK: - Account

    /// Account menu (verifies signed-in state).
    @available(*, deprecated, renamed: "accountMenuNode")
    func accountMenu(
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil,
        poToken: String? = nil
    ) async throws -> [String: Any] {
        try await accountMenuNode(client: client, locale: locale, poToken: poToken).dictionary ?? [:]
    }

    /// `accountMenu`, read as a `JSONNode`
    func accountMenuNode(
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil,
        poToken: String? = nil
    ) async throws -> JSONNode {
        var body: [String: Any] = ["context": contextDict(client: client, locale: locale)]
        if let poToken { body["serviceIntegrityDimensions"] = ["poToken": poToken] }
        return try await postNode(endpoint: "account/account_menu", body: body, client: client)
    }

    /// Probes `account/account_menu` to confirm the session is still valid.
    func verifySession(
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> Bool {
        let menu = try await accountMenuNode(client: client, locale: locale)
        if let runs = BrowseLens.accountNameRuns(menu), !runs.isEmpty {
            return true
        }
        guard let identity = BrowseLens.signedInAccount(menu) else {
            if let dumpPath = PlaylistDetailService.dumpDiagnosticJSON(playlistId: "account_menu", page: menu) {
                SwiftyTubeLog.notice("verifySession: no account header in menu — dumped response to \(dumpPath)")
            } else {
                SwiftyTubeLog.error("verifySession: empty account menu response")
            }
            return false
        }
        SwiftyTubeLog.debug(
            "verifySession: signed in as \(identity.name ?? "?")"
                + " email=\(identity.email != nil ? "yes" : "no")"
                + " photo=\(identity.hasPhoto ? "yes" : "no")"
        )
        return true
    }

    /// Account menu info — name plus optional email, handle, avatar, channelId.
    func accountInfo(
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> AccountInfo {
        let menu = try await accountMenuNode(client: client, locale: locale)
        let info = Self.extractAccountInfo(from: menu)
        if info.name.isEmpty || info.name == "Guest" {
            SwiftyTubeLog.notice("accountInfo: guest-shaped menu — no active account header")
        } else {
            SwiftyTubeLog.notice(
                "accountInfo: name=\(info.name) photo=\(info.thumbnailUrl != nil ? "yes" : "no") email=\(info.email != nil ? "yes" : "no")"
            )
        }
        return info
    }

    static func extractAccountInfo(from menu: JSONNode) -> AccountInfo {
        let popup = menu["actions"].elements.first?.at("openPopupAction", "popup")
        guard let header = (popup?["multiPageMenuRenderer"] ?? popup?["musicMultiPageMenuRenderer"])?
            .at("header", "activeAccountHeaderRenderer") else { return AccountInfo(name: "Guest") }
        return AccountInfo(
            name: header["accountName"]?.text ?? "Guest",
            email: header["email"]?.text,
            channelHandle: header["channelHandle"]?.text,
            thumbnailUrl: header["accountPhoto"]?.thumbnailURL,
            channelId: channelId(in: header)
        )
    }

    /// The viewer's own channel, which the header links by id or by URL, at varying depths
    private static func channelId(in node: JSONNode) -> String? {
        if let id = node["browseId"]?.string, id.hasPrefix("UC") { return id }
        if let url = node["url"]?.string, let range = url.range(of: "/channel/UC") {
            return "UC" + url[range.upperBound...].prefix { $0 != "/" }
        }
        return node.members.lazy.compactMap { channelId(in: $0.value) }.first ?? node.elements.lazy.compactMap(channelId).first
    }

    // MARK: - Likes

    func like(
        videoId: String,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> [String: Any] {
        let body: [String: Any] = [
            "context": contextDict(client: client, locale: locale),
            "target": ["videoId": videoId]
        ]
        return try await post(endpoint: "like/like", body: body, client: client)
    }

    func unlike(
        videoId: String,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> [String: Any] {
        let body: [String: Any] = [
            "context": contextDict(client: client, locale: locale),
            "target": ["videoId": videoId]
        ]
        return try await post(endpoint: "like/removelike", body: body, client: client)
    }

    func dislike(
        videoId: String,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> [String: Any] {
        let body: [String: Any] = [
            "context": contextDict(client: client, locale: locale),
            "target": ["videoId": videoId]
        ]
        return try await post(endpoint: "like/dislike", body: body, client: client)
    }

    /// Rates a playlist/album — this is what YouTube Music's
    /// "Save to library" / "Remove from library" actions call.
    /// `rating` is `LIKE` (save), `INDIFFERENT` (remove), or `DISLIKE`.
    func ratePlaylist(
        playlistId: String,
        rating: String,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> [String: Any] {
        let endpoint: String
        switch rating {
        case "INDIFFERENT": endpoint = "like/removelike"
        case "DISLIKE": endpoint = "like/dislike"
        default: endpoint = "like/like"
        }
        let body: [String: Any] = [
            "context": contextDict(client: client, locale: locale),
            "target": ["playlistId": playlistId]
        ]
        return try await post(endpoint: endpoint, body: body, client: client)
    }

    // MARK: - Library mutations

    /// Library add/remove tokens.
    func feedback(
        tokens: [String],
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> [String: Any] {
        let body: [String: Any] = [
            "context": contextDict(client: client, locale: locale),
            "feedbackTokens": tokens
        ]
        return try await post(endpoint: "feedback", body: body, client: client)
    }

    /// Add, remove, or reorder playlist videos.
    func editPlaylist(
        playlistId: String,
        actions: [[String: Any]],
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> [String: Any] {
        let body: [String: Any] = [
            "context": contextDict(client: client, locale: locale),
            "playlistId": playlistId,
            "actions": actions
        ]
        return try await post(endpoint: "browse/edit_playlist", body: body, client: client)
    }

    /// Create a new playlist. Without `privacy`, YouTube picks who can see it.
    func createPlaylist(
        title: String,
        description: String? = nil,
        privacy: YouTubePlaylistPrivacy? = nil,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> [String: Any] {
        var body: [String: Any] = [
            "context": contextDict(client: client, locale: locale),
            "title": title
        ]
        if let description { body["description"] = description }
        if let privacy { body["privacyStatus"] = privacy.rawValue }
        return try await post(endpoint: "playlist/create", body: body, client: client)
    }

    /// Delete a playlist.
    func deletePlaylist(
        playlistId: String,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> [String: Any] {
        let body: [String: Any] = [
            "context": contextDict(client: client, locale: locale),
            "playlistId": playlistId
        ]
        return try await post(endpoint: "playlist/delete", body: body, client: client)
    }

    // MARK: - Subscriptions

    func subscribe(
        channelId: String,
        params: String? = nil,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> [String: Any] {
        // The subscribeEndpoint params minted by the channel page mark the
        // subscription as notification-enabled; without them
        // `notification/modify_channel_preference` rejects `.all`/`.personalized`.
        var resolvedParams = params
        if resolvedParams == nil {
            resolvedParams = try? await subscribeParams(channelId: channelId, client: client, locale: locale)
            if resolvedParams == nil, (client ?? config.defaultClient) != .web {
                resolvedParams = try? await subscribeParams(channelId: channelId, client: .web, locale: locale)
            }
        }
        var body: [String: Any] = [
            "context": contextDict(client: client, locale: locale),
            "channelIds": [channelId]
        ]
        if let resolvedParams { body["params"] = resolvedParams }
        return try await post(endpoint: "subscription/subscribe", body: body, client: client)
    }

    /// `params` from the channel page's `subscribeEndpoint`, or nil when the
    /// account is already subscribed (the page then only offers unsubscribe).
    private func subscribeParams(
        channelId: String,
        client: YouTubeClient?,
        locale: YouTubeLocale?
    ) async throws -> String? {
        try await browseNode(browseId: channelId, client: client, locale: locale)
            .first("subscribeEndpoint") { $0["params"]?.string != nil }?["params"]?.string
    }

    func unsubscribe(
        channelId: String,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> [String: Any] {
        let body: [String: Any] = [
            "context": contextDict(client: client, locale: locale),
            "channelIds": [channelId]
        ]
        return try await post(endpoint: "subscription/unsubscribe", body: body, client: client)
    }

    // MARK: - Playback tracking

    func registerPlayback(
        trackingUrl: String,
        playlistId: String? = nil,
        client: YouTubeClient? = nil
    ) async throws {
        try await sendPlaybackPing(trackingUrl: trackingUrl, playlistId: playlistId, client: client, cpn: nil)
    }
}

extension InnerTubeClient {
    /// Stats URLs come back on the `s.` host; canonicalize to this client's
    /// service host — beacons sent to `s.` with web Origin/Referer headers
    /// are accepted (204) but not recorded.
    func canonicalStatsURL(_ trackingUrl: String) -> String {
        guard var components = URLComponents(string: trackingUrl),
              components.host?.hasPrefix("s.") == true,
              let serviceHost = URLComponents(string: config.service.origin)?.host else { return trackingUrl }
        components.host = serviceHost
        return components.url?.absoluteString ?? trackingUrl
    }

    /// The `api/stats/playback` ping; `cpn` ties it to the watchtime pings
    /// that follow (random when nil).
    func sendPlaybackPing(
        trackingUrl: String,
        playlistId: String?,
        client: YouTubeClient?,
        cpn: String?
    ) async throws {
        let client = client ?? config.defaultClient
        guard let request = RequestBuilder.buildPlaybackTrackingRequest(
            config: config,
            trackingUrl: canonicalStatsURL(trackingUrl),
            client: client,
            auth: auth,
            playlistId: playlistId,
            cpn: cpn
        ) else {
            SwiftyTubeLog.error("Failed to build playback tracking request")
            throw InnerTubeError.invalidResponse
        }
        // The play lands in the watch history
        forgetRunningReads()
        defer { forgetRunningReads() }
        let (data, http) = try await HttpClient.data(for: request, session: session)
        guard (200 ... 299).contains(http.statusCode) else {
            SwiftyTubeLog.error("Playback tracking HTTP \(http.statusCode)")
            throw InnerTubeError.httpError(statusCode: http.statusCode, data: data)
        }
        SwiftyTubeLog.debug("Playback registered - status=\(http.statusCode) bytes=\(data.count)")
    }
}
