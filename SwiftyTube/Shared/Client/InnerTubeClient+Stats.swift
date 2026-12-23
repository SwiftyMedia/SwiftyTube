//
//  InnerTubeClient+Stats.swift
//  SwiftyTube
//
//  Created by 686udjie on 30/11/2026.
//

import Foundation

public extension InnerTubeClient {
    /// Watch-page `ytcfg` tokens for the stats endpoints. Fetched from
    /// `<origin>/watch?v=…` HTML and cached for 10 minutes — the tokens
    /// (`XSRF_TOKEN`, `ID_TOKEN`, `DATASYNC_ID`, page labels) rotate slowly
    /// and are shared across videos on the same host.
    ///
    /// Pass a web client (`.web`/`.webRemix`): the returned page labels and
    /// identity token must match the client that minted the stats URL.
    func ytcfg(
        videoId: String? = nil,
        client: YouTubeClient? = nil,
        useCache: Bool = true
    ) async throws -> YouTubeYtcfg {
        let origin = config.service.origin
        if useCache,
           let cached = statsYtcfg,
           cached.origin == origin,
           Date().timeIntervalSince(cached.fetchedAt) < 600 {
            return cached.value
        }

        var components = URLComponents(string: origin + "/watch")
        if let videoId, !videoId.isEmpty {
            components?.queryItems = [URLQueryItem(name: "v", value: videoId)]
        }
        guard let url = components?.url else { throw InnerTubeError.invalidResponse }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        let client = client ?? config.defaultClient
        request.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(config.acceptLanguage, forHTTPHeaderField: "Accept-Language")
        if !auth.cookies.isEmpty {
            request.setValue(
                auth.cookies.map { "\($0.key)=\($0.value)" }.joined(separator: "; "),
                forHTTPHeaderField: "Cookie"
            )
        }
        if let visitorData = auth.visitorData {
            request.setValue(visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id")
        }

        let (data, http) = try await HttpClient.data(for: request, session: session)
        guard (200 ... 299).contains(http.statusCode),
              let cfg = await Self.ytcfg(fromWatchPage: data) else {
            throw InnerTubeError.httpError(statusCode: http.statusCode, data: data)
        }
        statsYtcfg = InnerTubeClient.StatsYtcfgCache(origin: origin, value: cfg, fetchedAt: Date())
        return cfg
    }

    /// Engagement-attestation challenge (`att/get`). Returns the raw
    /// response; feed `attestation.program` + the interpreter JS into
    /// `PoTokenGenerator.runAttestation` to mint the snapshot token.
    func attestation(
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> [String: Any] {
        try await post(endpoint: "att/get", body: ["context": contextDict(client: client, locale: locale)], client: client)
    }

    /// Records a watch in YouTube history without playing: pulls
    /// `videostatsPlaybackUrl` out of `/player` and fires the playback
    /// beacon — the same signal the web player sends on play.
    /// Pass a web client (`.web`/`.webRemix`): stats URLs minted by
    /// mobile clients are accepted but never recorded.
    func recordWatch(
        videoId: String,
        playlistId: String? = nil,
        client: YouTubeClient? = nil
    ) async throws {
        let response = try await statsPlayerResponse(videoId: videoId, playlistId: playlistId, client: client)
        guard let tracking = response.playbackTracking?.videostatsPlaybackUrl?.baseUrl else {
            throw InnerTubeError.decodingFailed
        }
        try await registerPlayback(trackingUrl: tracking, playlistId: playlistId, client: client)
    }

    /// Fires the `api/stats/watchtime` beacon — the signal YouTube Music's
    /// web client sends for real play-time tracking. Note: verified live
    /// that this beacon alone does **not** create a `FEmusic_history` row —
    /// pair it with `recordWatch` (or use `recordWatchAndTime`) for history.
    ///
    /// - Parameters:
    ///   - videoId: the song/video to report.
    ///   - watchedSeconds: seconds actually played (`et`); defaults to the
    ///     full duration from `/player`.
    ///   - playlistId: optional playlist context (`plid`/`list`).
    ///   - client: pass `.web`/`.webRemix` — stats URLs minted by mobile
    ///     clients are accepted but never recorded.
    func recordWatchTime(
        videoId: String,
        watchedSeconds: Int? = nil,
        playlistId: String? = nil,
        client: YouTubeClient? = nil
    ) async throws {
        let client = client ?? .webRemix
        let response = try await statsPlayerResponse(videoId: videoId, playlistId: playlistId, client: client)
        guard let tracking = response.playbackTracking?.videostatsWatchtimeUrl?.baseUrl else {
            throw InnerTubeError.decodingFailed
        }
        let cfg = try await ytcfg(videoId: videoId, client: client)
        guard let xsrf = cfg.xsrfToken, !xsrf.isEmpty else {
            throw InnerTubeError.decodingFailed
        }
        let duration = (response.videoDetails?.lengthSeconds).flatMap(Int.init) ?? 0
        let watched = watchedSeconds ?? duration
        try await sendWatchtimeBeacon(
            RequestBuilder.WatchtimeBeacon(
                config: config,
                trackingUrl: tracking,
                xsrfToken: xsrf,
                cfg: cfg,
                client: client,
                auth: auth,
                videoId: videoId,
                watchedSeconds: watched,
                durationSeconds: duration,
                playlistId: playlistId
            )
        )
    }

    /// Records a watch the way the web music client does: fires **both**
    /// stats signals from a single `/player` fetch —
    /// `api/stats/playback` (writes the `FEmusic_history` row) and
    /// `api/stats/watchtime` (real play-time tracking). Verified live:
    /// the watchtime beacon alone returns 204 but never lands in history.
    ///
    /// - Parameters:
    ///   - videoId: the song/video to report.
    ///   - watchedSeconds: seconds actually played; `nil` reports the full
    ///     duration from `/player`.
    ///   - playlistId: optional playlist context (`plid`/`list`).
    ///   - client: pass `.web`/`.webRemix` — stats URLs minted by mobile
    ///     clients are accepted but never recorded.
    func recordWatchAndTime(
        videoId: String,
        watchedSeconds: Int? = nil,
        playlistId: String? = nil,
        client: YouTubeClient? = nil
    ) async throws {
        let client = client ?? .webRemix
        let response = try await statsPlayerResponse(videoId: videoId, playlistId: playlistId, client: client)
        let tracking = response.playbackTracking

        if let playbackUrl = tracking?.videostatsPlaybackUrl?.baseUrl {
            try await registerPlayback(
                trackingUrl: playbackUrl, playlistId: playlistId, client: client
            )
        }

        guard let watchtimeUrl = tracking?.videostatsWatchtimeUrl?.baseUrl else {
            if tracking?.videostatsPlaybackUrl?.baseUrl == nil {
                throw InnerTubeError.decodingFailed
            }
            return
        }
        let cfg = try await ytcfg(videoId: videoId, client: client)
        guard let xsrf = cfg.xsrfToken, !xsrf.isEmpty else {
            throw InnerTubeError.decodingFailed
        }
        let duration = (response.videoDetails?.lengthSeconds).flatMap(Int.init) ?? 0
        try await sendWatchtimeBeacon(
            RequestBuilder.WatchtimeBeacon(
                config: config,
                trackingUrl: watchtimeUrl,
                xsrfToken: xsrf,
                cfg: cfg,
                client: client,
                auth: auth,
                videoId: videoId,
                watchedSeconds: watchedSeconds ?? duration,
                durationSeconds: duration,
                playlistId: playlistId
            )
        )
    }

    // Web clients answer UNPLAYABLE, with no tracking URLs, unless /player carries the signatureTimestamp
    private func statsPlayerResponse(
        videoId: String,
        playlistId: String?,
        client: YouTubeClient?
    ) async throws -> PlayerResponse {
        let client = client ?? config.defaultClient
        let signatureTimestamp = client.useSignatureTimestamp
            ? try? await PlayerJsFetcher.shared.getSignatureTimestamp()
            : nil
        let response = try await playerResponse(
            videoId: videoId, playlistId: playlistId, client: client,
            options: PlayerRequestOptions(signatureTimestamp: signatureTimestamp),
            as: PlayerResponse.self
        )
        if response.playbackTracking == nil {
            let status = response.playabilityStatus
            SwiftyTubeLog.notice(
                "No stats URLs for \(videoId): \(status?.status ?? "-") \(status?.reason ?? "")"
            )
        }
        return response
    }

    /// Watch pages are ~1 MB of HTML; scan them off the actor.
    private nonisolated static func ytcfg(fromWatchPage data: Data) async -> YouTubeYtcfg? {
        guard let html = String(data: data, encoding: .utf8) else { return nil }
        return YouTubeYtcfg.fromWatchPageHTML(html)
    }
}

extension InnerTubeClient {
    /// POSTs `session_token=<XSRF>` to a `videostatsWatchtimeUrl` with the
    /// `x-youtube-*` headers the web client's watchtime beacon carries.
    func sendWatchtimeBeacon(_ beacon: RequestBuilder.WatchtimeBeacon) async throws {
        guard let request = RequestBuilder.buildWatchtimeRequest(beacon) else {
            throw InnerTubeError.invalidResponse
        }
        // Watch progress shows in the history and feeds
        forgetRunningReads()
        defer { forgetRunningReads() }
        let (data, http) = try await HttpClient.data(for: request, session: session)
        // Stats endpoints answer 204/200 with an empty body on success.
        guard (200 ... 299).contains(http.statusCode) else {
            throw InnerTubeError.httpError(statusCode: http.statusCode, data: data)
        }
        SwiftyTubeLog.debug("Watchtime beacon recorded - status=\(http.statusCode) videoId=\(beacon.videoId)")
    }
}
