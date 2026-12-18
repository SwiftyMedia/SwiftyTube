//
//  SabrBootstrap.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation

/// Everything a SABR audio session needs, taken from one `/player` response
public struct SabrBootstrap: Sendable {
    /// The audio format SABR streams
    public struct AudioFormat: Sendable, Hashable {
        public let itag: Int
        public let lastModified: Int64
        public let xtags: String?
        /// Full MIME type with codecs, e.g. `audio/webm; codecs="opus"`
        public let mimeType: String
        public let contentLength: Int64?
        public let approxDurationMs: Int64?
        public let bitrate: Int
        public let audioQuality: String?
        public let audioTrackId: String?
        public let isDrc: Bool
        public let loudnessDb: Double?

        /// `webm` or `mp4`
        public var container: String {
            mimeType.lowercased().hasPrefix("audio/mp4") ? "mp4" : "webm"
        }
    }

    /// The smallest video format, reported as fully buffered so googlevideo sends audio only
    struct DiscardVideo: Sendable, Hashable {
        let formatId: SabrFormatId
        let height: Int
    }

    public let videoId: String
    /// googlevideo's SABR endpoint; run its `n` through the player before streaming
    public private(set) var serverAbrStreamingUrl: String
    /// `videoPlaybackUstreamerConfig`, decoded
    public let ustreamerConfig: Data
    /// InnerTube's numeric client name, e.g. 67 for WEB_REMIX
    public let clientId: Int
    public let clientName: String
    public let clientVersion: String
    public let userAgent: String?
    /// Origin and Referer for googlevideo, as the web player sends them
    public let origin: String?
    /// The visitor the `/player` request ran as; PoTokens bound to the session must be minted for it. Never log it
    public let visitorData: String?
    /// GVS PoToken (content-bound to the video ID), decoded from base64url
    public private(set) var poToken: Data?
    public let audioFormat: AudioFormat
    let discardVideo: DiscardVideo?
    public let durationMs: Int64
    public let expiresInSeconds: Int?

    var audioFormatId: SabrFormatId {
        SabrFormatId(itag: audioFormat.itag, lastModified: audioFormat.lastModified, xtags: audioFormat.xtags)
    }

    /// The streaming URL still carries an `n` that the player script must rewrite
    public var needsNTransform: Bool {
        URLComponents(string: serverAbrStreamingUrl)?.queryItems?.contains { $0.name == "n" } == true
    }

    /// A copy streaming from `url`, e.g. after the `n` rewrite; nil unless it is an HTTPS googlevideo `/videoplayback` URL
    public func withStreamingURL(_ url: String) -> SabrBootstrap? {
        guard Self.isAllowedStreamingURL(url) else { return nil }
        var copy = self
        copy.serverAbrStreamingUrl = url
        return copy
    }

    /// A copy carrying `poToken` (base64url); an unreadable token is dropped
    public func withPoToken(_ poToken: String?) -> SabrBootstrap {
        var copy = self
        copy.poToken = poToken.flatMap { Self.decodeBase64URL($0, maxBytes: Self.maxPoTokenBytes) }
        return copy
    }

    /// Reads a raw `/player` response, taking `preferredFormat` while it is eligible; nil when it has no SABR stream SwiftyTube can play
    public static func from(
        playerResponse: [String: Any],
        client: YouTubeClient,
        poToken: String? = nil,
        audioQuality: AudioQuality = .auto,
        audioTrack: AudioTrackPreference = .original,
        preferredFormat: Format? = nil
    ) -> SabrBootstrap? {
        guard let streaming = playerResponse["streamingData"] as? [String: Any],
              let url = streaming["serverAbrStreamingUrl"] as? String, !url.isEmpty else { return nil }
        func reject(_ reason: String) -> SabrBootstrap? {
            SwiftyTubeLog.debug("SABR bootstrap rejected (\(client.clientName)): \(reason)")
            return nil
        }
        guard isAllowedStreamingURL(url) else { return reject("streaming URL is not a googlevideo endpoint") }

        let details = playerResponse["videoDetails"] as? [String: Any]
        guard let videoId = details?["videoId"] as? String, !videoId.isEmpty else { return reject("no video ID") }
        // Out of range counts as absent
        let lengthMs = (details?["lengthSeconds"] as? String).flatMap(Int64.init).flatMap { seconds -> Int64? in
            let (ms, overflow) = seconds.multipliedReportingOverflow(by: 1000)
            return overflow || ms <= 0 ? nil : ms
        }

        let configPath = ["playerConfig", "mediaCommonConfig", "mediaUstreamerRequestConfig", "videoPlaybackUstreamerConfig"]
        guard let encodedConfig = value(at: configPath, in: playerResponse) as? String,
              let ustreamerConfig = decodeBase64URL(encodedConfig, maxBytes: maxUstreamerConfigBytes) else {
            return reject("no videoPlaybackUstreamerConfig")
        }

        // One by one, so a null or malformed entry drops only itself
        let formats = ((streaming["adaptiveFormats"] as? [Any]) ?? []).compactMap { ($0 as? [String: Any]).flatMap(decodeFormat) }
        // The proxy sends the MIME type as a header, so one with a line break could add header lines
        let candidates = formats.filter { format in
            let mime = format.mimeType?.lowercased() ?? ""
            return format.isAudioOnly && (mime.hasPrefix("audio/webm") || mime.hasPrefix("audio/mp4")) && isPlainHeaderValue(mime)
                && (format.itag ?? 0) > 0 && lastModified(format) > 0
                && (approxDuration(format) ?? lengthMs ?? 0) > 0
        }
        guard let audio = preferred(preferredFormat, in: candidates)
            ?? FormatSelector.bestAudioFormat(from: candidates, preference: audioQuality, track: audioTrack),
              let itag = audio.itag, let mimeType = audio.mimeType else {
            return reject("no audio format with a SABR identity")
        }
        guard let durationMs = approxDuration(audio) ?? lengthMs, durationMs > 0 else { return reject("no duration") }

        let discard = formats
            .filter { !$0.isAudioOnly && ($0.itag ?? 0) > 0 && ($0.height ?? 0) > 0 && lastModified($0) > 0 }
            .min { ($0.height ?? 0, $0.bitrate ?? 0) < ($1.height ?? 0, $1.bitrate ?? 0) }
            .flatMap { format in
                format.itag.map { itag in
                    DiscardVideo(
                        formatId: SabrFormatId(itag: itag, lastModified: lastModified(format), xtags: format.xtags),
                        height: format.height ?? 144
                    )
                }
            }

        let visitorData = (playerResponse["responseContext"] as? [String: Any])?["visitorData"] as? String
        return SabrBootstrap(
            videoId: videoId,
            serverAbrStreamingUrl: url,
            ustreamerConfig: ustreamerConfig,
            clientId: client.clientId,
            clientName: client.clientName,
            clientVersion: client.clientVersion,
            userAgent: client.userAgent,
            origin: origin(forClientName: client.clientName),
            visitorData: visitorData,
            poToken: poToken.flatMap { decodeBase64URL($0, maxBytes: maxPoTokenBytes) },
            audioFormat: AudioFormat(
                itag: itag,
                lastModified: lastModified(audio),
                xtags: audio.xtags,
                mimeType: mimeType,
                contentLength: audio.contentLength.flatMap(Int64.init).flatMap { $0 > 0 ? $0 : nil },
                approxDurationMs: approxDuration(audio),
                bitrate: audio.bitrate ?? 0,
                audioQuality: audio.audioQuality,
                audioTrackId: audio.audioTrack?.id,
                isDrc: audio.isDrc == true,
                loudnessDb: audio.loudnessDb
            ),
            discardVideo: discard,
            durationMs: durationMs,
            expiresInSeconds: (streaming["expiresInSeconds"] as? String).flatMap(Int.init)
        )
    }

    // MARK: - Helpers

    static let maxPoTokenBytes = 16 * 1024
    private static let maxUstreamerConfigBytes = 64 * 1024

    /// Only HTTPS googlevideo `/videoplayback` URLs, so a server redirect cannot point SABR elsewhere
    static func isAllowedStreamingURL(_ value: String) -> Bool {
        guard let components = URLComponents(string: value),
              components.scheme?.lowercased() == "https",
              let host = components.host?.lowercased(),
              host == "googlevideo.com" || host.hasSuffix(".googlevideo.com"),
              components.port == nil || components.port == 443,
              components.percentEncodedPath == "/videoplayback",
              components.user == nil, components.password == nil else { return false }
        return true
    }

    /// Printable ASCII only, so it cannot end a header line or start another
    static func isPlainHeaderValue(_ value: String) -> Bool {
        value.utf8.allSatisfy { (0x20 ... 0x7E).contains($0) }
    }

    static func origin(forClientName name: String) -> String? {
        switch name {
        case "WEB_REMIX": return "https://music.youtube.com"
        case "MWEB": return "https://m.youtube.com"
        case "WEB", "WEB_EMBEDDED_PLAYER", "WEB_CREATOR": return "https://www.youtube.com"
        default: return nil
        }
    }

    static func decodeBase64URL(_ value: String, maxBytes: Int) -> Data? {
        guard !value.isEmpty, value.count <= (maxBytes + 2) / 3 * 4 + 4 else { return nil }
        var standard = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        standard += String(repeating: "=", count: (4 - standard.count % 4) % 4)
        guard let data = Data(base64Encoded: standard), !data.isEmpty, data.count <= maxBytes else { return nil }
        return data
    }

    private static func value(at path: [String], in object: [String: Any]) -> Any? {
        var current: Any? = object
        for key in path {
            current = (current as? [String: Any])?[key]
        }
        return current
    }

    private static func decodeFormat(_ raw: [String: Any]) -> Format? {
        guard JSONSerialization.isValidJSONObject(raw), let data = try? JSONSerialization.data(withJSONObject: raw) else { return nil }
        return try? JSONDecoder().decode(Format.self, from: data)
    }

    /// The candidate with the preferred itag, language and Stable volume setting, as the URL resolver matches it
    private static func preferred(_ preferred: Format?, in candidates: [Format]) -> Format? {
        guard let preferred, let itag = preferred.itag else { return nil }
        return candidates.first {
            $0.itag == itag && $0.audioTrack?.id == preferred.audioTrack?.id && ($0.isDrc == true) == (preferred.isDrc == true)
        }
    }

    private static func lastModified(_ format: Format) -> Int64 {
        format.lastModified.flatMap(Int64.init) ?? 0
    }

    private static func approxDuration(_ format: Format) -> Int64? {
        format.approxDurationMs.flatMap(Int64.init).flatMap { $0 > 0 ? $0 : nil }
    }
}

extension SabrBootstrap: CustomStringConvertible {
    /// Safe to log: no URL, config or token
    public var description: String {
        "SabrBootstrap(itag=\(audioFormat.itag), client=\(clientName)/\(clientVersion), duration=\(durationMs)ms, "
            + "config=\(ustreamerConfig.count)B, poToken=\(poToken == nil ? "missing" : "present"))"
    }
}
