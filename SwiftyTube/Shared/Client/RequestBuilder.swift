//
//  RequestBuilder.swift
//  SwiftyTube
//
//  Created by 686udjie on 03/10/2026.
//

import Foundation

/// URLRequests from config + client + auth. No app singletons.
enum RequestBuilder: Sendable {
    static func buildRequest(
        config: SwiftyTubeConfig,
        endpoint: String,
        body: [String: Any],
        client: YouTubeClient,
        auth: AuthState,
        bearerToken: String? = nil
    ) -> URLRequest {
        let url = config.service.baseURL.appendingPathComponent(endpoint)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "X-Goog-Api-Format-Version")
        request.setValue("\(client.clientId)", forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(client.clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
        request.setValue(config.service.origin, forHTTPHeaderField: "X-Origin")
        request.setValue(config.service.origin + "/", forHTTPHeaderField: "Referer")
        request.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(config.acceptLanguage, forHTTPHeaderField: "Accept-Language")

        if let visitorData = auth.visitorData {
            request.setValue(visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id")
        }

        if let bearerToken {
            // The TV sign-in stands in for the cookies, which would name a different session
            request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
            // Nor may the session's cookie jar add them, or take this reply's cookies
            request.httpShouldHandleCookies = false
        } else if client.loginSupported {
            // YouTube's web client expects the active Google account index on
            // authenticated InnerTube requests. Must match the account the
            // cookies belong to in multi-login profiles, else mutations 401.
            request.setValue("\(auth.authUserIndex ?? 0)", forHTTPHeaderField: "X-Goog-AuthUser")
            if let pageId = auth.pageId { request.setValue(pageId, forHTTPHeaderField: "X-Goog-PageId") }
            request.setValue("true", forHTTPHeaderField: "X-Youtube-Bootstrap-Logged-In")
            if !auth.cookies.isEmpty {
                let cookieString = auth.cookies
                    .map { "\($0.key)=\($0.value)" }
                    .joined(separator: "; ")
                request.setValue(cookieString, forHTTPHeaderField: "Cookie")
            }
            if let authorization = Self.authorizationHeader(auth: auth, origin: config.service.origin) {
                request.setValue(authorization, forHTTPHeaderField: "Authorization")
            }
        }

        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return request
    }

    /// Prefers the modern `_u` triple-hash form when the session carries a
    /// `DATASYNC_ID` user id; falls back to the legacy single hash.
    static func authorizationHeader(auth: AuthState, origin: String) -> String? {
        if let dataSyncId = auth.dataSyncId,
           let userSessionId = SAPISIDAuth.userSessionId(fromDataSyncId: dataSyncId) {
            return SAPISIDAuth.authorizationHeader(
                sapisid: auth.cookies["SAPISID"],
                sapisid1p: auth.cookies["__Secure-1PAPISID"],
                sapisid3p: auth.cookies["__Secure-3PAPISID"],
                userSessionId: userSessionId,
                origin: origin
            )
        }
        guard let sapisid = auth.sapisid else { return nil }
        return SAPISIDAuth.authorizationHeader(sapisid: sapisid, origin: origin)
    }

    static func buildPlaybackTrackingRequest(
        config: SwiftyTubeConfig,
        trackingUrl: String,
        client: YouTubeClient,
        auth: AuthState,
        playlistId: String? = nil,
        cpn: String? = nil
    ) -> URLRequest? {
        guard var components = URLComponents(string: trackingUrl) else { return nil }

        var queryItems = components.queryItems ?? []
        queryItems.append(URLQueryItem(name: "c", value: client.clientName))
        queryItems.append(URLQueryItem(name: "cpn", value: cpn ?? Self.randomCpn()))
        queryItems.append(URLQueryItem(name: "ver", value: "2"))
        if let playlistId {
            queryItems.append(URLQueryItem(name: "list", value: playlistId))
            queryItems.append(URLQueryItem(
                name: "referrer",
                value: "\(config.service.origin)/playlist?list=\(playlistId)"
            ))
        }
        components.queryItems = queryItems

        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15

        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "X-Goog-Api-Format-Version")
        request.setValue("\(client.clientId)", forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(client.clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
        request.setValue(config.service.origin, forHTTPHeaderField: "X-Origin")
        request.setValue(config.service.origin + "/", forHTTPHeaderField: "Referer")
        request.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")

        if let visitorData = auth.visitorData {
            request.setValue(visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id")
        }

        if client.loginSupported {
            request.setValue("\(auth.authUserIndex ?? 0)", forHTTPHeaderField: "X-Goog-AuthUser")
            if let pageId = auth.pageId { request.setValue(pageId, forHTTPHeaderField: "X-Goog-PageId") }
            if !auth.cookies.isEmpty {
                let cookieString = auth.cookies
                    .map { "\($0.key)=\($0.value)" }
                    .joined(separator: "; ")
                request.setValue(cookieString, forHTTPHeaderField: "Cookie")
            }
            if let sapisid = auth.sapisid {
                request.setValue(
                    SAPISIDAuth.authorizationHeader(sapisid: sapisid, origin: config.service.origin),
                    forHTTPHeaderField: "Authorization"
                )
            }
        }

        return request
    }

    /// Everything needed to build one `api/stats/watchtime` beacon POST.
    struct WatchtimeBeacon {
        var config: SwiftyTubeConfig
        var trackingUrl: String
        var xsrfToken: String
        var cfg: YouTubeYtcfg
        var client: YouTubeClient
        var auth: AuthState
        var videoId: String
        var watchedSeconds: Int
        var durationSeconds: Int
        var playlistId: String?
        /// The playback's nonce, shared with its playback ping; random when nil.
        var cpn: String?
        /// Stretches watched since the last ping (`st`/`et`); nil reports
        /// 0 to `watchedSeconds`.
        var segments: [ClosedRange<Double>]?
        /// Where playback is now, in seconds (`cmt`).
        var mediaTime: Double?
        var state = "playing"
        /// Seconds since the playback started (`rt`).
        var realTime: Double?
        /// The playback's last ping (`final=1`).
        var isFinal = false
    }

    /// `api/stats/watchtime` beacon — POST form `session_token` plus the
    /// `x-youtube-*` headers the WEB_REMIX client sends. Playback-state
    /// params (`st`/`et`/`len`/`state`) are forced; signed params already
    /// baked into the player-minted URL (`of`, `vm`, `plid`, `ei`, `fexp`)
    /// are preserved.
    static func buildWatchtimeRequest(_ beacon: WatchtimeBeacon) -> URLRequest? {
        let config = beacon.config
        let client = beacon.client
        let cfg = beacon.cfg
        let auth = beacon.auth
        let videoId = beacon.videoId
        let watchedSeconds = beacon.watchedSeconds
        let durationSeconds = beacon.durationSeconds
        let playlistId = beacon.playlistId
        guard var components = URLComponents(string: beacon.trackingUrl) else { return nil }

        var items: [String: String] = [:]
        for item in components.queryItems ?? [] {
            if let value = item.value { items[item.name] = value }
        }
        let locale = config.defaultLocale
        let nowMs = Int(Date().timeIntervalSince1970 * 1000)
        let defaults: [String: String] = [
            "ns": "yt",
            "ver": "2",
            "cmt": "\(watchedSeconds * 1000)",
            "fmt": "247",
            "fs": "0",
            "state": "playing",
            "volume": "100",
            "muted": "0",
            "vis": "10",
            "c": client.clientName,
            "cver": client.clientVersion,
            "cplayer": "UNIPLAYER",
            "cbrand": "apple",
            "cbr": "Chrome",
            "cbrver": "131.0.0.0",
            "ceng": "WebKit",
            "cengver": "537.36",
            "cos": "Macintosh",
            "cosver": "10_15_7",
            "cplatform": "DESKTOP",
            "hl": locale.hl.replacingOccurrences(of: "-", with: "_"),
            "cr": locale.gl.uppercased(),
            "len": String(format: "%.3f", Double(durationSeconds)),
            "rtn": "1",
            "rti": "3",
            "afmt": "251",
            "idpj": "-9",
            "ldpj": "-32",
            "docid": videoId,
            "st": "0",
            "et": String(format: "%.3f", Double(watchedSeconds)),
            "ei": randomEventId(),
            "cpn": randomCpn(),
            "referrer": "\(config.service.origin)/watch?v=\(videoId)",
            "el": "detailpage"
        ]
        for (key, value) in defaults where items[key] == nil {
            items[key] = value
        }
        // Playback state is authoritative — always reflect what we send.
        if let segments = beacon.segments, !segments.isEmpty {
            items["st"] = segments.map { seconds($0.lowerBound) }.joined(separator: ",")
            items["et"] = segments.map { seconds($0.upperBound) }.joined(separator: ",")
        } else {
            items["st"] = "0"
            items["et"] = seconds(Double(watchedSeconds))
        }
        items["len"] = seconds(Double(durationSeconds))
        items["state"] = beacon.state
        if let cpn = beacon.cpn { items["cpn"] = cpn }
        if let mediaTime = beacon.mediaTime { items["cmt"] = seconds(mediaTime) }
        if let realTime = beacon.realTime { items["rt"] = seconds(realTime) }
        if beacon.isFinal { items["final"] = "1" }
        items["docid"] = videoId
        items["c"] = client.clientName
        items["cver"] = client.clientVersion
        // `plid` is already baked into the player-minted URL in its encoded
        // form — don't overwrite it with the raw playlist id.
        if let playlistId {
            items["list"] = playlistId
            items["referrer"] = "\(config.service.origin)/watch?v=\(videoId)&list=\(playlistId)"
        }
        if let pageCL = cfg.pageCL, let cl = Int(pageCL) {
            items["cl"] = "\(cl)"
        }
        components.queryItems = items
            .sorted { $0.key < $1.key }
            .map { URLQueryItem(name: $0.key, value: $0.value) }

        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        request.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(config.service.origin, forHTTPHeaderField: "Origin")
        request.setValue("\(config.service.origin)/watch?v=\(videoId)", forHTTPHeaderField: "Referer")
        request.setValue(config.acceptLanguage, forHTTPHeaderField: "Accept-Language")
        request.setValue("\(client.clientId)", forHTTPHeaderField: "x-youtube-client-name")
        request.setValue(client.clientVersion, forHTTPHeaderField: "x-youtube-client-version")
        if let visitorData = auth.visitorData ?? cfg.visitorData {
            request.setValue(visitorData, forHTTPHeaderField: "x-goog-visitor-id")
        }
        if let dataSyncId = cfg.dataSyncId {
            request.setValue(dataSyncId, forHTTPHeaderField: "x-youtube-datasync-id")
        }
        if let identityToken = cfg.identityToken {
            request.setValue(identityToken, forHTTPHeaderField: "x-youtube-identity-token")
        }
        if let pageCL = cfg.pageCL {
            request.setValue(pageCL, forHTTPHeaderField: "x-youtube-page-cl")
        }
        if let pageLabel = cfg.pageBuildLabel {
            request.setValue(pageLabel, forHTTPHeaderField: "x-youtube-page-label")
        }
        if let timeZone = cfg.timeZone {
            request.setValue(timeZone, forHTTPHeaderField: "x-youtube-time-zone")
        }
        if let offset = cfg.utcOffsetMinutes {
            request.setValue("\(offset)", forHTTPHeaderField: "x-youtube-utc-offset")
        }
        request.setValue(
            "cbr=Chrome&cbrand=apple&cbrver=131.0.0.0&ceng=WebKit&cengver=537.36"
                + "&cos=Macintosh&cosver=10_15_7&cplatform=DESKTOP",
            forHTTPHeaderField: "x-youtube-device"
        )
        request.setValue(
            "dt=\(nowMs)&flash=0&frm&vis=1&wgl=true&ca_type=image",
            forHTTPHeaderField: "x-youtube-ad-signals"
        )
        if client.loginSupported, !auth.cookies.isEmpty {
            request.setValue("\(auth.authUserIndex ?? 0)", forHTTPHeaderField: "x-goog-authuser")
            if let pageId = auth.pageId { request.setValue(pageId, forHTTPHeaderField: "x-goog-pageid") }
            request.setValue(
                auth.cookies.map { "\($0.key)=\($0.value)" }.joined(separator: "; "),
                forHTTPHeaderField: "Cookie"
            )
        }
        var form = URLComponents()
        form.queryItems = [URLQueryItem(name: "session_token", value: beacon.xsrfToken)]
        request.httpBody = form.percentEncodedQuery?.data(using: .utf8)
        return request
    }

    /// Stats params give seconds with three decimals.
    private static func seconds(_ value: Double) -> String {
        String(format: "%.3f", value)
    }

    private static func randomEventId() -> String {
        let chars = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"
        return (0 ..< 22).map { _ in chars.randomElement()! }.map(String.init).joined()
    }

    private static let cpnChars = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"

    /// A client playback nonce: 16 URL-safe characters.
    static func randomCpn() -> String {
        (0 ..< 16).map { _ in cpnChars.randomElement()! }.map(String.init).joined()
    }
}
