//
//  StreamResolver.swift
//  SwiftyTube
//
//  Created by 686udjie on 03/10/2026.
//

import Foundation

/// Per-call knobs for `StreamResolver.resolve`.
public struct StreamResolveOptions: Sendable {
    /// PoToken for web clients (playerRequestPoToken).
    public var poToken: String?
    /// Set by the TV sign-in upgrade only; the player request then uses the TV account
    public var tvAccessToken: String?
    /// PoToken appended to stream URLs (`&pot=`).
    public var streamingDataPoToken: String?
    /// Caller-preferred format (used when still present in the response).
    public var preferredFormat: Format?
    public var forDownload: Bool
    public var audioQuality: AudioQuality
    public var downloadQuality: DownloadQuality
    /// Resolution cap for the returned muxed stream, and for the video-only
    /// half of a split stream in `StreamFallback.resolveVideoStream`.
    public var videoQuality: VideoQuality
    /// Codecs besides H.264 the player decodes in hardware, for 1440p and
    /// 2160p in `StreamFallback.resolveVideoStream`; empty stays with H.264
    /// and other MP4 streams
    public var tallVideoCodecs: Set<VideoCodec>
    /// Prefer a video-bearing format when resolving video playback.
    public var preferVideo: Bool
    /// Language for videos with dubs; the original by default
    public var audioTrack: AudioTrackPreference
    /// Set by `StreamFallback` while the PoToken is still being minted.
    /// Replaces `streamingDataPoToken` and is awaited only once the stream
    /// URL is known, so the mint overlaps the /player request and cipher.
    var pendingStreamingDataPoToken: (@Sendable () async -> String?)?

    public init(
        poToken: String? = nil,
        streamingDataPoToken: String? = nil,
        preferredFormat: Format? = nil,
        forDownload: Bool = false,
        audioQuality: AudioQuality = .auto,
        downloadQuality: DownloadQuality = .high,
        videoQuality: VideoQuality = .auto,
        tallVideoCodecs: Set<VideoCodec> = [],
        preferVideo: Bool = false,
        audioTrack: AudioTrackPreference = .original
    ) {
        self.poToken = poToken
        self.streamingDataPoToken = streamingDataPoToken
        self.preferredFormat = preferredFormat
        self.forDownload = forDownload
        self.audioQuality = audioQuality
        self.downloadQuality = downloadQuality
        self.videoQuality = videoQuality
        self.tallVideoCodecs = tallVideoCodecs
        self.preferVideo = preferVideo
        self.audioTrack = audioTrack
    }

    public static let `default` = StreamResolveOptions()
}

/// Optional cipher/PoToken hooks; nil steps are skipped.
public struct StreamResolveProviders: Sendable {
    /// Player.js signature timestamp for clients with `useSignatureTimestamp`.
    public var signatureTimestamp: (@Sendable () async -> Int?)?
    /// (cipherText, playerJs) → URL.
    public var cipherURL: (@Sendable (String, String) async throws -> String)?
    /// Fetches player.js content for cipher resolution.
    public var playerJs: (@Sendable () async throws -> String)?
    /// Called when a stream URL gets HTTP 403 during validation.
    public var onStreamRejection: (@Sendable () async -> Void)?
    /// Tokens per videoId; nil proceeds tokenless.
    public var poTokenProvider: (@Sendable (String) async -> PoTokenResult?)?
    /// Persist hook per resolve. Never throws.
    public var resolvedFormatHandler: (@Sendable (ResolvedFormatInfo) async -> Void)?
    /// Fired (not awaited) once per fallback resolve, when the chain reaches
    /// the first client that signs its streams (`useSignatureTimestamp`), so
    /// slow setup such as compiling player.js overlaps that client's PoToken
    /// wait and InnerTube request. Resolves that a direct client answers
    /// never fire it.
    public var prepare: (@Sendable () async -> Void)?
    /// A current TV sign-in access token, or nil when signed out; see `StreamFallback.resolveFirstValid`
    public var tvAccessToken: (@Sendable () async -> String?)?
    /// Where SABR streams are served from; tests swap in their own
    var sabrProxy: SabrProxy = .shared

    public init(
        signatureTimestamp: (@Sendable () async -> Int?)? = nil,
        cipherURL: (@Sendable (String, String) async throws -> String)? = nil,
        playerJs: (@Sendable () async throws -> String)? = nil,
        onStreamRejection: (@Sendable () async -> Void)? = nil,
        poTokenProvider: (@Sendable (String) async -> PoTokenResult?)? = nil,
        resolvedFormatHandler: (@Sendable (ResolvedFormatInfo) async -> Void)? = nil,
        prepare: (@Sendable () async -> Void)? = nil
    ) {
        self.signatureTimestamp = signatureTimestamp
        self.cipherURL = cipherURL
        self.playerJs = playerJs
        self.onStreamRejection = onStreamRejection
        self.poTokenProvider = poTokenProvider
        self.resolvedFormatHandler = resolvedFormatHandler
        self.prepare = prepare
    }

    /// Fires `prepare` at most once per fallback loop.
    func preparer() -> Preparer {
        Preparer(prepare: prepare)
    }

    /// Fires `prepare` the first time the loop reaches a signing client.
    struct Preparer {
        private var prepare: (@Sendable () async -> Void)?

        init(prepare: (@Sendable () async -> Void)?) {
            self.prepare = prepare
        }

        /// The caller is about to wait on this client, so the setup is on the
        /// critical path: the task inherits the caller's priority.
        mutating func start(for client: YouTubeClient) {
            guard client.useSignatureTimestamp, let prepare else { return }
            self.prepare = nil
            Task { await prepare() }
        }
    }

    public static let none = StreamResolveProviders()
}

/// Format facts for app persistence.
public struct ResolvedFormatInfo: Sendable {
    public var videoId: String
    public var itag: Int
    public var mimeType: String
    public var codecs: String
    public var bitrate: Int
    public var contentLength: Int64
    public var loudnessDb: Double?
    public var playbackUrl: String?

    public init(
        videoId: String,
        itag: Int,
        mimeType: String,
        codecs: String,
        bitrate: Int,
        contentLength: Int64,
        loudnessDb: Double?,
        playbackUrl: String?
    ) {
        self.videoId = videoId
        self.itag = itag
        self.mimeType = mimeType
        self.codecs = codecs
        self.bitrate = bitrate
        self.contentLength = contentLength
        self.loudnessDb = loudnessDb
        self.playbackUrl = playbackUrl
    }
}

// One client, one /player call.
public enum StreamResolver: Sendable {
    /// Resolves the best stream URL for a video with a specific client.
    public static func resolve(
        videoId: String,
        client: YouTubeClient,
        using innerTube: InnerTubeClient,
        options: StreamResolveOptions = .default,
        providers: StreamResolveProviders = .none
    ) async throws -> PlaybackResult {
        SwiftyTubeLog.debug("Resolving videoId=\(videoId) client=\(client.clientName) v\(client.clientVersion)")

        let signatureTimestamp: Int?
        if client.useSignatureTimestamp {
            signatureTimestamp = await providers.signatureTimestamp?()
            if let timestamp = signatureTimestamp {
                SwiftyTubeLog.debug("Using signatureTimestamp=\(timestamp)")
            }
        } else {
            signatureTimestamp = nil
        }

        let response: PlayerResponse = try await innerTube.playerResponse(
            videoId: videoId,
            client: client,
            options: PlayerRequestOptions(
                signatureTimestamp: signatureTimestamp,
                poToken: options.poToken,
                tvAccessToken: options.tvAccessToken
            )
        )

        guard let playabilityStatus = response.playabilityStatus else {
            throw StreamError.unplayable(reason: "No playability status in response")
        }

        var toleratedReason: String?
        if playabilityStatus.status != "OK" {
            let reason = playabilityStatus.reason ?? "Unknown"
            // Tolerate non-OK clients that still return formats.
            guard client.skipPlayerResponseValidation else {
                SwiftyTubeLog.error("Not playable: status=\(playabilityStatus.status ?? "?") reason=\(reason)")
                throw StreamError.unplayable(reason: reason)
            }
            SwiftyTubeLog.notice("Status=\(playabilityStatus.status ?? "?") (\(reason)) - attempting formats anyway")
            toleratedReason = reason
        } else {
            SwiftyTubeLog.debug("Playable: status=OK")
        }

        guard let streamingData = response.streamingData else {
            // Nothing to try after all: report YouTube's reason so the
            // fallback loop can tell a rate limit from a missing format.
            throw toleratedReason.map { StreamError.unplayable(reason: $0) } ?? StreamError.noStreams
        }

        let adaptiveFormats = streamingData.adaptiveFormats ?? []
        SwiftyTubeLog.debug(
            "Got \(adaptiveFormats.count) adaptive formats, expiresIn=\(streamingData.expiresInSeconds ?? "?")s"
        )

        let allFormats = (streamingData.formats ?? []) + adaptiveFormats
        let maxVideoHeight = allFormats.compactMap { $0.height }.max() ?? 0
        let hasVideoContent = maxVideoHeight >= 480
        SwiftyTubeLog.debug(
            "hasVideoContent=\(hasVideoContent) (maxVideoHeight=\(maxVideoHeight), " +
                "video formats: \(allFormats.filter { $0.width != nil }.count))"
        )

        if response.videoDetails?.isLive == true {
            return try await liveResult(response, videoId: videoId, client: client, using: innerTube, options: options)
        }

        let selectedFormat: Format
        if let preferred = options.preferredFormat,
           let fresh = adaptiveFormats.first(where: {
               // Every dub shares the itag: match the language too
               $0.itag == preferred.itag && $0.audioTrack?.id == preferred.audioTrack?.id
           }) {
            selectedFormat = fresh
            SwiftyTubeLog.debug("Using preferred format itag=\(preferred.itag ?? 0)")
        } else if options.forDownload,
                  let downloadFormat = FormatSelector.bestDownloadFormat(
                      from: allFormats,
                      downloadQuality: options.downloadQuality,
                      track: options.audioTrack
                  ) {
            selectedFormat = downloadFormat
        } else if options.preferVideo,
                  let best = FormatSelector.bestVideoFormat(
                    from: allFormats,
                    preference: options.videoQuality
                  ) {
            selectedFormat = best
            SwiftyTubeLog.debug("Selecting video-bearing format for playback")
        } else if let best = FormatSelector.bestAudioFormat(
            from: allFormats,
            preference: options.audioQuality,
            track: options.audioTrack
        ) {
            selectedFormat = best
        } else {
            let formatInfos = allFormats.map { format in
                "itag=\(format.itag ?? 0) mime=\(format.mimeType ?? "?") audio=\(format.audioChannels != nil) " +
                    "url=\(format.url != nil) cipher=\(format.signatureCipher != nil || format.cipher != nil)"
            }
            SwiftyTubeLog.error("No suitable format. Formats: \(formatInfos.joined(separator: ", "))")
            throw StreamError.noSuitableFormat
        }

        let streamUrl: String
        if let url = selectedFormat.url, !url.isEmpty {
            streamUrl = url
            SwiftyTubeLog.debug("Direct URL: \(streamUrl.prefix(120))...")
        } else if let cipherText = selectedFormat.signatureCipher ?? selectedFormat.cipher {
            SwiftyTubeLog.debug("Format requires cipher deobfuscation")
            guard let cipherURL = providers.cipherURL, let playerJs = providers.playerJs else {
                throw StreamError.noStreamUrl
            }
            let playerJsContent = try await playerJs()
            streamUrl = try await cipherURL(cipherText, playerJsContent)
            SwiftyTubeLog.debug("Resolved cipher URL: \(streamUrl.prefix(120))...")
        } else {
            throw StreamError.noStreamUrl
        }

        var streamingPoToken: String?
        if client.useWebPoTokens {
            if let pending = options.pendingStreamingDataPoToken {
                streamingPoToken = await pending()
            } else {
                streamingPoToken = options.streamingDataPoToken
            }
        }
        var finalStreamUrl = streamUrl
        if let pot = streamingPoToken {
            finalStreamUrl = Self.appendingPoToken(to: finalStreamUrl, pot: pot)
            SwiftyTubeLog.debug("Appended &pot= to stream URL")
        }

        let videoDetails = response.videoDetails
        let duration = videoDetails?.lengthSeconds.flatMap(Int.init)
        let musicVideoType = videoDetails?.musicVideoType

        let muxedFormat = FormatSelector.bestVideoFormat(from: allFormats, preference: options.videoQuality)
        let muxedStreamUrl: String? = {
            guard let videoFormat = muxedFormat,
                  let url = videoFormat.url, !url.isEmpty else {
                return nil
            }
            guard let pot = streamingPoToken else {
                return url
            }
            return Self.appendingPoToken(to: url, pot: pot)
        }()

        let result = PlaybackResult(
            streamUrl: finalStreamUrl,
            itag: selectedFormat.itag ?? 0,
            mimeType: selectedFormat.mimeType ?? "",
            bitrate: selectedFormat.bitrate ?? 0,
            audioQuality: selectedFormat.audioQuality ?? "",
            videoId: videoDetails?.videoId ?? videoId,
            title: videoDetails?.title,
            author: videoDetails?.author,
            duration: duration,
            expiresInSeconds: streamingData.expiresInSeconds.flatMap(Int.init) ?? 0,
            clientName: client.clientName,
            musicVideoType: musicVideoType,
            hasVideoContent: hasVideoContent,
            muxedStreamUrl: muxedStreamUrl,
            muxedWidth: muxedFormat?.width,
            muxedHeight: muxedFormat?.height,
            loudnessDb: response.loudnessDb(of: selectedFormat)
        )
        SwiftyTubeLog.debug("musicVideoType=\(musicVideoType ?? "nil")")

        if let duration, let resolvedVideoId = videoDetails?.videoId {
            DurationCache.set(resolvedVideoId, duration)
        }

        await providers.resolvedFormatHandler?(ResolvedFormatInfo(
            videoId: result.videoId,
            itag: result.itag,
            mimeType: result.mimeType,
            codecs: selectedFormat.codec,
            bitrate: result.bitrate,
            contentLength: (selectedFormat.contentLength as NSString?)?.longLongValue ?? 0,
            loudnessDb: result.loudnessDb,
            playbackUrl: response.playbackTracking?.videostatsPlaybackUrl?.baseUrl
        ))

        SwiftyTubeLog.debug(
            "Result: title=\"\(result.title ?? "?")\" author=\"\(result.author ?? "?")\" " +
                "itag=\(result.itag) quality=\(result.audioQuality) bitrate=\(result.bitrate)"
        )

        return result
    }

    /// A live stream's adaptive URLs serve one 5-second segment, so it plays from its HLS manifest: the audio rendition, or the whole manifest for video
    private static func liveResult(
        _ response: PlayerResponse,
        videoId: String,
        client: YouTubeClient,
        using innerTube: InnerTubeClient,
        options: StreamResolveOptions
    ) async throws -> PlaybackResult {
        guard !options.forDownload else { throw StreamError.unplayable(reason: "Live streams can't be downloaded") }
        guard let manifest = response.streamingData?.hlsManifestUrl, !manifest.isEmpty, let baseURL = URL(string: manifest) else {
            SwiftyTubeLog.debug("\(client.clientName) returned no HLS manifest for a live stream")
            throw StreamError.noSuitableFormat
        }
        // Fetching the manifest also checks this client's URL works
        let playlist = try await HLSMultivariantPlaylist.fetch(url: manifest, session: innerTube.session)
        let audio = options.preferVideo ? nil : HLSMultivariantPlaylist.bestAudioRendition(in: playlist, baseURL: baseURL)
        let hasVideoContent = HLSMultivariantPlaylist.variants(in: playlist).contains { ($0.height ?? 0) >= 480 }
        let details = response.videoDetails
        let result = PlaybackResult(
            streamUrl: audio?.uri ?? manifest,
            itag: 0,
            mimeType: "application/x-mpegURL" + (audio?.codec.map { "; codecs=\"\($0)\"" } ?? ""),
            bitrate: 0,
            audioQuality: "",
            videoId: details?.videoId ?? videoId,
            title: details?.title,
            author: details?.author,
            duration: nil,
            expiresInSeconds: response.streamingData?.expiresInSeconds.flatMap(Int.init) ?? 0,
            clientName: client.clientName,
            musicVideoType: details?.musicVideoType,
            hasVideoContent: hasVideoContent,
            muxedStreamUrl: hasVideoContent ? manifest : nil,
            loudnessDb: nil,
            isLive: true
        )
        SwiftyTubeLog.debug(
            "Live stream: playing HLS \(audio == nil ? "manifest" : "audio rendition \(audio?.codec ?? "?")") " +
                "title=\"\(result.title ?? "?")\" author=\"\(result.author ?? "?")\""
        )
        return result
    }

    /// Query-escape incl. +, =, &, /.
    static func encodeQueryValue(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? value
    }

    /// Appends the po_token with the right separator (cipher-resolved URLs
    /// don't always carry a query string).
    static func appendingPoToken(to url: String, pot: String) -> String {
        url.contains("?") ? "\(url)&pot=\(encodeQueryValue(pot))" : "\(url)?pot=\(encodeQueryValue(pot))"
    }

    /// 1 KiB Range GET check, at the stream's end: ANDROID_VR URLs can serve only the first minute, which no player can open
    public static func validateStream(
        url urlString: String,
        session: URLSession = .shared,
        range: String? = nil,
        onStreamRejection: (@Sendable () async -> Void)? = nil
    ) async -> Bool {
        await checkStream(url: urlString, session: session, range: range, onStreamRejection: onStreamRejection) == .opens
    }

    /// The same check, telling a URL googlevideo refused from one it never answered for
    public static func checkStream(
        url urlString: String,
        session: URLSession = .shared,
        range: String? = nil,
        onStreamRejection: (@Sendable () async -> Void)? = nil
    ) async -> StreamCheck {
        guard let url = URL(string: urlString) else {
            SwiftyTubeLog.error("Invalid URL for validation")
            return .refused(status: 0)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 5
        let checked = range ?? tailRange(of: urlString, minimumLength: 1024) ?? "bytes=0-1023"
        request.setValue(checked, forHTTPHeaderField: "Range")

        do {
            let (_, httpResponse) = try await HttpClient.data(for: request, session: session)
            let valid = (200 ... 299).contains(httpResponse.statusCode)
            if !valid {
                SwiftyTubeLog.debug("Range validation: status=\(httpResponse.statusCode) valid=false")
            }
            if httpResponse.statusCode == 403 {
                await onStreamRejection?()
            }
            return valid ? .opens : .refused(status: httpResponse.statusCode)
        } catch {
            SwiftyTubeLog.error("Range validation failed: \(error.localizedDescription)")
            return .unreachable
        }
    }

    /// Range covering the last KiB of a stream longer than about 1 MB, or
    /// nil for shorter streams. Signed out, googlevideo serves a web-client
    /// URL past roughly the first MB only when it accepts the GVS PoToken,
    /// and mpv's open-ended first request (`bytes=0-`) gets 403 otherwise,
    /// so a `bytes=0-1023` check alone passes URLs that will not play.
    static func tailRange(of url: String, minimumLength: Int = 1_100_000) -> String? {
        guard let clen = URLComponents(string: url)?.queryItems?
            .first(where: { $0.name == "clen" })?.value
            .flatMap(Int.init),
            clen > minimumLength else { return nil }
        return "bytes=\(clen - 1024)-\(clen - 1)"
    }
}

/// What a stream URL's Range check found
public enum StreamCheck: Sendable, Equatable {
    case opens
    /// googlevideo answered and refused it (status 0: not a valid URL)
    case refused(status: Int)
    /// No answer: offline, timed out or cancelled
    case unreachable
}
