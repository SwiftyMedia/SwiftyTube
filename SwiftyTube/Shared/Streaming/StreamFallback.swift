//
//  StreamFallback.swift
//  SwiftyTube
//
//  Created by 686udjie on 03/10/2026.
//

import Foundation
import os

/// Loop behavior for `StreamFallback.resolveFirstValid`.
public struct FallbackPolicy: Sendable {
    /// Return a fresh cache entry, no network.
    public var useCache: Bool
    /// Store hits in the cache.
    public var storeInCache: Bool
    /// Validate URLs (honor `skipValidation`).
    public var validateStreams: Bool
    /// Expired-cache fallback on total failure.
    public var expiredCacheFallback: Bool
    /// Prefer AAC, keep first non-AAC aside.
    public var preferAAC: Bool
    /// Skip the Range check for a client whose URLs passed it in the last
    /// 10 minutes (on the same `InnerTubeClient`). Saves a round trip per
    /// song; an app that opts in must report a URL its player cannot open
    /// with `StreamFallback.streamFailed(videoId:using:cache:)` and resolve
    /// again, which checks again.
    public var trustRecentlyValidatedClients: Bool

    public init(
        useCache: Bool,
        storeInCache: Bool,
        validateStreams: Bool,
        expiredCacheFallback: Bool,
        preferAAC: Bool,
        trustRecentlyValidatedClients: Bool = false
    ) {
        self.useCache = useCache
        self.storeInCache = storeInCache
        self.validateStreams = validateStreams
        self.expiredCacheFallback = expiredCacheFallback
        self.preferAAC = preferAAC
        self.trustRecentlyValidatedClients = trustRecentlyValidatedClients
    }

    /// Playback: cache, validate, expired-cache fallback.
    public static let playback = FallbackPolicy(
        useCache: true,
        storeInCache: true,
        validateStreams: true,
        expiredCacheFallback: true,
        preferAAC: false
    )

    /// Download: no cache, validate, AAC preferred with non-AAC fallback.
    public static let download = FallbackPolicy(
        useCache: false,
        storeInCache: false,
        validateStreams: true,
        expiredCacheFallback: false,
        preferAAC: true
    )
}

/// What to resolve, in what order, how to behave.
public struct StreamResolveRequest: Sendable {
    public var videoId: String
    public var chain: [FallbackClient]
    public var options: StreamResolveOptions
    public var policy: FallbackPolicy

    public init(
        videoId: String,
        chain: [FallbackClient] = ClientFallbackChain.preferred,
        options: StreamResolveOptions = .default,
        policy: FallbackPolicy = .playback
    ) {
        self.videoId = videoId
        self.chain = chain
        self.options = options
        self.policy = policy
    }

    /// Playback request for a video.
    public static func playback(
        videoId: String,
        options: StreamResolveOptions = .default
    ) -> StreamResolveRequest {
        StreamResolveRequest(videoId: videoId, chain: ClientFallbackChain.preferred, options: options, policy: .playback)
    }

    /// Download request for a video.
    public static func download(
        videoId: String,
        options: StreamResolveOptions = .default
    ) -> StreamResolveRequest {
        var options = options
        options.forDownload = true
        return StreamResolveRequest(
            videoId: videoId,
            chain: ClientFallbackChain.forDownload,
            options: options,
            policy: .download
        )
    }
}

/// Muxed URL or video+audio pair.
public enum VideoStream: Sendable {
    case muxed(String)
    case split(video: String, audio: String, duration: Int?)
    case hls(String)
}

/// A resolved video stream plus what the player needs to know about it.
public struct ResolvedVideoStream: Sendable {
    public var stream: VideoStream
    /// Broadcasting right now; `stream` is then the HLS multivariant playlist.
    public var isLive: Bool
    /// Live only: bandwidth of the HLS variant matching the requested
    /// quality, for players that pick variants by bitrate (mpv's
    /// `hls-bitrate`). nil lets the player choose.
    public var hlsVariantBandwidth: Int?
    public var clientName: String
    /// Loudness against YouTube's target in dB for `VolumeNormalization`; nil when unknown, e.g. live streams
    public var loudnessDb: Double?

    public init(
        stream: VideoStream,
        isLive: Bool,
        hlsVariantBandwidth: Int? = nil,
        clientName: String,
        loudnessDb: Double? = nil
    ) {
        self.stream = stream
        self.isLive = isLive
        self.hlsVariantBandwidth = hlsVariantBandwidth
        self.clientName = clientName
        self.loudnessDb = loudnessDb
    }
}

/// A scheduled live stream or premiere that hasn't started yet.
public struct UpcomingLiveStreamError: Error, LocalizedError, Sendable {
    /// YouTube's message, e.g. "This live event will begin in 3 hours."
    public var reason: String?
    public var scheduledStartTime: Date?

    public init(reason: String?, scheduledStartTime: Date?) {
        self.reason = reason
        self.scheduledStartTime = scheduledStartTime
    }

    public var errorDescription: String? {
        reason ?? "This live stream hasn’t started yet."
    }
}

/// PoTokens minted for one resolve, started before the loop reaches a web
/// client so the mint overlaps the clients tried first.
final class PoTokenPrefetch: Sendable {
    private let task: Task<PoTokenResult?, Never>
    /// nil while minting; then the provider's answer (itself nil on failure).
    private let finished: OSAllocatedUnfairLock<PoTokenResult??>

    init(videoId: String, provider: @escaping @Sendable (String) async -> PoTokenResult?) {
        let finished = OSAllocatedUnfairLock<PoTokenResult??>(initialState: nil)
        self.finished = finished
        task = Task {
            let minted = await provider(videoId)
            finished.withLock { $0 = .some(minted) }
            return minted
        }
    }

    /// The tokens if minting has already finished; never waits.
    var ready: PoTokenResult? {
        finished.withLock { $0 ?? nil }
    }

    /// Waits for minting to finish.
    var value: PoTokenResult? {
        get async { await task.value }
    }

    func cancel() {
        task.cancel()
    }
}

/// Shared fallback loops (player wiring stays in apps).
public enum StreamFallback: Sendable {
    /// First valid stream across the chain. PoTokens minted lazily.
    public static func resolveFirstValid(
        _ request: StreamResolveRequest,
        using innerTube: InnerTubeClient,
        cache: StreamCache = .shared,
        providers: StreamResolveProviders = .none
    ) async throws -> PlaybackResult {
        if request.policy.useCache, let cached = await cache.get(videoId: request.videoId) {
            return cached
        }
        // With a TV sign-in the TV app is asked alongside the chain: a Premium account can get better audio there
        async let tvStream = signedInTVStream(request, using: innerTube, providers: providers)
        let baseline: Result<PlaybackResult, Error>
        do {
            baseline = .success(try await resolveChain(request, using: innerTube, cache: cache, providers: providers))
        } catch {
            baseline = .failure(error)
        }
        guard let upgrade = await tvStream,
              upgrade.bitrate > (try? baseline.get())?.bitrate ?? 0
        else { return try baseline.get() }
        SwiftyTubeLog.notice("TV sign-in has a better stream: itag \(upgrade.itag) at \(upgrade.bitrate / 1000) kbps")
        if request.policy.storeInCache {
            await cache.set(videoId: request.videoId, result: upgrade)
        }
        return upgrade
    }

    /// Whether a failure could mean the formats are only reachable through SABR
    private static func isSabrOnlyAnswer(_ error: Error) -> Bool {
        switch error as? StreamError {
        case .noStreamUrl, .noStreams: true
        default: false
        }
    }

    /// The token, for songs the TV app can play at the quality the user asked for
    private static func tvSignInToken(for request: StreamResolveRequest, providers: StreamResolveProviders) async -> String? {
        guard let source = providers.tvAccessToken,
              !request.options.forDownload, !request.options.preferVideo,
              [.auto, .high].contains(request.options.audioQuality),
              request.chain.contains(where: { $0.client == .tvHtml5 }) else { return nil }
        return await source()
    }

    /// The TV app's stream for the signed-in account, or nil when signed out or it has none that opens
    private static func signedInTVStream(
        _ request: StreamResolveRequest,
        using innerTube: InnerTubeClient,
        providers: StreamResolveProviders
    ) async -> PlaybackResult? {
        guard let token = await tvSignInToken(for: request, providers: providers) else { return nil }
        var options = request.options
        options.tvAccessToken = token
        do {
            let result = try await StreamResolver.resolve(
                videoId: request.videoId, client: .tvHtml5, using: innerTube, options: options, providers: providers
            )
            let mime = result.mimeType.lowercased()
            if request.policy.preferAAC, !(mime.contains("mp4a") || mime.contains("aac")) { return nil }
            if request.policy.validateStreams, !(await StreamResolver.validateStream(url: result.streamUrl)) {
                SwiftyTubeLog.debug("TV sign-in stream failed the Range check")
                return nil
            }
            return result
        } catch {
            SwiftyTubeLog.debug("TV sign-in stream unavailable: \(error.localizedDescription)")
            return nil
        }
    }

    /// The fallback chain itself, first valid URL wins
    private static func resolveChain(
        _ request: StreamResolveRequest,
        using innerTube: InnerTubeClient,
        cache: StreamCache,
        providers: StreamResolveProviders
    ) async throws -> PlaybackResult {

        var poTokens: PoTokenPrefetch?
        if let provider = providers.poTokenProvider,
           request.chain.contains(where: { $0.client.useWebPoTokens }) {
            poTokens = PoTokenPrefetch(videoId: request.videoId, provider: provider)
        }
        defer { poTokens?.cancel() }

        // Direct clients need visitor data: VISIONOS returns no streams
        // without it and its replies never carry one, so an unprimed guest
        // would fall through to WEB_REMIX on every song.
        if request.chain.needsVisitorData {
            await innerTube.primeVisitorData()
        }
        let isGuest = await innerTube.auth.sapisid == nil

        var lastError: Error?
        var nonAACFallback: PlaybackResult?
        var preparer = providers.preparer()
        var progress = ChainProgress(retired: innerTube.retiredClients)
        let failing = innerTube.failingClients

        for entry in failing.ordered(request.chain) {
            if progress.shouldSkip(entry.client) { continue }
            preparer.start(for: entry.client)
            var options = request.options
            if entry.client.useWebPoTokens, let poTokens {
                // Only the stream URL needs a token (yt-dlp sends web_music's
                // /player request without one), so the request goes out now
                // and carries the player token only if minting has finished.
                options.poToken = poTokens.ready?.playerRequestPoToken ?? options.poToken
                let given = options.streamingDataPoToken
                options.pendingStreamingDataPoToken = {
                    await poTokens.value?.streamingDataPoToken ?? given
                }
            }

            do {
                let result = try await StreamResolver.resolve(
                    videoId: request.videoId,
                    client: entry.client,
                    using: innerTube,
                    options: options,
                    providers: providers
                )

                if request.policy.validateStreams, !entry.skipValidation {
                    let trusted = innerTube.trustedClients
                    if request.policy.trustRecentlyValidatedClients, trusted.isTrusted(entry.client) {
                        SwiftyTubeLog.debug("\(result.clientName) URLs passed recently, skipping Range validation")
                    } else {
                        let valid = await StreamResolver.validateStream(
                            url: result.streamUrl,
                            onStreamRejection: providers.onStreamRejection
                        )
                        guard valid else {
                            trusted.failed(entry.client)
                            failing.failed(entry.client, urlRejected: true)
                            lastError = StreamError.validationFailed(result.clientName)
                            SwiftyTubeLog.debug("\(result.clientName) Range validation failed, trying next")
                            continue
                        }
                        trusted.passed(entry.client)
                    }
                } else if request.policy.validateStreams, isGuest, entry.client.useWebPoTokens,
                          let tail = StreamResolver.tailRange(of: result.streamUrl) {
                    // Not a cipher failure, so no onStreamRejection.
                    guard await StreamResolver.validateStream(url: result.streamUrl, range: tail) else {
                        lastError = StreamError.validationFailed(result.clientName)
                        SwiftyTubeLog.notice("\(result.clientName) stream stops after the first MB signed out (PoToken not accepted)")
                        continue
                    }
                }

                failing.succeeded(entry.client)
                if request.policy.preferAAC {
                    let mime = result.mimeType.lowercased()
                    if !(mime.contains("mp4a") || mime.contains("aac")) {
                        SwiftyTubeLog.debug("\(result.clientName) returned non-AAC (\(result.mimeType))")
                        if nonAACFallback == nil {
                            nonAACFallback = result
                        }
                        continue
                    }
                } else if request.policy.storeInCache {
                    await cache.set(videoId: request.videoId, result: result)
                }
                return result
            } catch {
                // A web client's answer can be SABR only: formats with neither a URL nor a cipher
                if entry.client.useWebPoTokens, !request.options.forDownload, isSabrOnlyAnswer(error) {
                    do {
                        if let sabr = try await resolveSabr(
                            videoId: request.videoId, client: entry.client, using: innerTube, options: options, providers: providers
                        ) {
                            failing.succeeded(entry.client)
                            if request.policy.storeInCache {
                                await cache.set(videoId: request.videoId, result: sabr)
                            }
                            return sabr
                        }
                    } catch {
                        lastError = error
                        SwiftyTubeLog.error("\(entry.client.clientName) SABR failed: \(error.localizedDescription)")
                        progress.note(error, from: entry.client, failing: failing)
                        continue
                    }
                }
                lastError = error
                SwiftyTubeLog.error("\(entry.client.clientName) failed: \(error.localizedDescription)")
                progress.note(error, from: entry.client, failing: failing)
            }
        }

        if request.policy.preferAAC, let fallback = nonAACFallback {
            SwiftyTubeLog.debug("No AAC stream found - falling back to \(fallback.mimeType)")
            return fallback
        }

        if request.policy.expiredCacheFallback,
           let expired = await cache.getExpired(videoId: request.videoId) {
            SwiftyTubeLog.notice("All clients failed for \(request.videoId), falling back to expired cache")
            return expired
        }
        throw lastError ?? StreamError.allClientsFailed
    }

    /// Tells SwiftyTube the player could not open (or lost) a stream from
    /// `resolveFirstValid` or `resolveVideoStream`: drops the cached URL and
    /// stops trusting recently validated clients, so the next resolve checks
    /// its URL again.
    public static func streamFailed(
        videoId: String,
        using innerTube: InnerTubeClient,
        cache: StreamCache = .shared
    ) async {
        innerTube.trustedClients.removeAll()
        innerTube.trustedVideoClients.removeAll()
        await cache.remove(videoId: videoId)
    }

    /// Muxed URL or split pair. Throws `noSuitableFormat`.
    public static func resolveVideo(
        _ request: StreamResolveRequest,
        using innerTube: InnerTubeClient,
        providers: StreamResolveProviders = .none
    ) async throws -> VideoStream {
        try await resolveVideoStream(request, using: innerTube, providers: providers).stream
    }

    /// Like `resolveVideo`, and also reports whether the video is live.
    /// Live streams always resolve to their HLS multivariant playlist: their
    /// direct format URLs are single segments no player can follow.
    /// Throws `UpcomingLiveStreamError` for streams that haven't started.
    public static func resolveVideoStream(
        _ request: StreamResolveRequest,
        using innerTube: InnerTubeClient,
        providers: StreamResolveProviders = .none
    ) async throws -> ResolvedVideoStream {
        var lastError: Error?
        var preparer = providers.preparer()
        var progress = ChainProgress(retired: innerTube.retiredClients)
        let failing = innerTube.failingClients
        if request.chain.needsVisitorData {
            await innerTube.primeVisitorData()
        }

        for entry in failing.ordered(request.chain) {
            if progress.shouldSkip(entry.client) { continue }
            preparer.start(for: entry.client)
            let clientName = entry.client.clientName
            do {
                let signatureTimestamp: Int?
                if entry.client.useSignatureTimestamp {
                    signatureTimestamp = await providers.signatureTimestamp?()
                } else {
                    signatureTimestamp = nil
                }

                let response: PlayerResponse = try await innerTube.playerResponse(
                    videoId: request.videoId,
                    client: entry.client,
                    options: PlayerRequestOptions(
                        signatureTimestamp: signatureTimestamp,
                        poToken: request.options.poToken
                    )
                )

                let playability = response.playabilityStatus
                // Every client reports a scheduled stream the same way, so
                // stop here instead of walking the rest of the chain.
                if playability?.status == "LIVE_STREAM_OFFLINE" || response.videoDetails?.isUpcoming == true {
                    throw UpcomingLiveStreamError(
                        reason: playability?.reason,
                        scheduledStartTime: playability?.scheduledStartTime
                    )
                }

                if let status = playability?.status, status != "OK" {
                    let error = StreamError.unplayable(reason: playability?.reason ?? status)
                    lastError = error
                    progress.note(error, from: entry.client)
                    continue
                }

                guard let streamingData = response.streamingData else {
                    lastError = StreamError.noStreams
                    continue
                }

                // Keep HLS as a fallback. VOD responses can expose both an
                // HLS manifest and direct formats; direct URLs start much
                // faster in embedded players.
                let hlsURL = streamingData.hlsManifestUrl

                if response.videoDetails?.isLive == true {
                    guard let hlsURL, !hlsURL.isEmpty else {
                        lastError = StreamError.noSuitableFormat
                        SwiftyTubeLog.debug("\(clientName) returned no HLS manifest for a live stream")
                        continue
                    }
                    // Fetching the manifest also checks this client's URL works.
                    let playlist = try await HLSMultivariantPlaylist.fetch(url: hlsURL)
                    let quality = request.options.videoQuality
                    let bandwidth = quality == .auto
                        ? nil
                        : HLSMultivariantPlaylist.variant(
                            for: quality,
                            in: HLSMultivariantPlaylist.variants(in: playlist)
                        )?.bandwidth
                    return ResolvedVideoStream(
                        stream: .hls(hlsURL),
                        isLive: true,
                        hlsVariantBandwidth: bandwidth,
                        clientName: clientName
                    )
                }

                let allFormats = (streamingData.formats ?? []) + (streamingData.adaptiveFormats ?? [])
                let videoQuality = request.options.videoQuality

                var candidate: VideoCandidate?
                if let muxed = FormatSelector.bestVideoFormat(from: allFormats, preference: videoQuality),
                   let url = muxed.url {
                    candidate = VideoCandidate(stream: .muxed(url), videoURL: url, loudnessDb: response.loudnessDb(of: muxed))
                } else if let video = FormatSelector.bestVideoOnlyFormat(from: allFormats, preference: videoQuality),
                          let videoURL = video.url,
                          let audio = FormatSelector.bestAudioFormat(
                              from: allFormats,
                              preference: request.options.audioQuality,
                              track: request.options.audioTrack
                          ) {
                    do {
                        let audioURL = try await resolveFormatURL(audio, providers: providers)
                        let duration = response.videoDetails?.lengthSeconds.flatMap(Int.init)
                        candidate = VideoCandidate(
                            stream: .split(video: videoURL, audio: audioURL, duration: duration),
                            videoURL: videoURL,
                            loudnessDb: response.loudnessDb(of: audio)
                        )
                    } catch {
                        lastError = error
                    }
                }

                if let candidate {
                    if await videoOpens(candidate.videoURL, from: entry, request: request, using: innerTube) {
                        failing.succeeded(entry.client)
                        return ResolvedVideoStream(
                            stream: candidate.stream,
                            isLive: false,
                            clientName: clientName,
                            loudnessDb: candidate.loudnessDb
                        )
                    }
                    lastError = StreamError.validationFailed(clientName)
                    failing.failed(entry.client, urlRejected: true)
                }

                if let hlsURL, !hlsURL.isEmpty {
                    return ResolvedVideoStream(
                        stream: .hls(hlsURL),
                        isLive: false,
                        clientName: clientName,
                        loudnessDb: response.loudnessDb(of: nil)
                    )
                }
            } catch let upcoming as UpcomingLiveStreamError {
                throw upcoming
            } catch {
                lastError = error
                SwiftyTubeLog.error("Video resolution failed for \(clientName): \(error)")
                progress.note(error, from: entry.client, failing: failing)
            }
        }

        throw lastError ?? StreamError.noSuitableFormat
    }

    /// A stream to play, and the URL that shows whether it opens
    private struct VideoCandidate {
        let stream: VideoStream
        let videoURL: String
        let loudnessDb: Double?
    }

    /// The Range check `resolveFirstValid` does, on the video URL: some clients
    /// (ANDROID_VR) serve audio that opens and video that is refused with a 403
    private static func videoOpens(
        _ url: String,
        from entry: FallbackClient,
        request: StreamResolveRequest,
        using innerTube: InnerTubeClient
    ) async -> Bool {
        guard request.policy.validateStreams, !entry.skipValidation else { return true }
        let trusted = innerTube.trustedVideoClients
        if request.policy.trustRecentlyValidatedClients, trusted.isTrusted(entry.client) {
            return true
        }
        guard await StreamResolver.validateStream(url: url) else {
            trusted.failed(entry.client)
            SwiftyTubeLog.debug("\(entry.client.clientName) video URL failed the Range check, trying next")
            return false
        }
        trusted.passed(entry.client)
        return true
    }

    /// Resolves a single format's stream URL, going through the cipher if needed.
    public static func resolveFormatURL(
        _ format: Format,
        providers: StreamResolveProviders = .none
    ) async throws -> String {
        if let url = format.url, !url.isEmpty { return url }
        if let cipherText = format.signatureCipher ?? format.cipher,
           let cipherURL = providers.cipherURL,
           let playerJs = providers.playerJs {
            return try await cipherURL(cipherText, await playerJs())
        }
        throw StreamError.noStreamUrl
    }

    /// mpv EDL for separate DASH tracks.
    public static func combineVideoAndAudio(videoURL: String, audioURL: String, duration: Int?) -> String {
        let lengthParam = duration.map { ",length=\($0)" } ?? ""
        let video = "%\(videoURL.utf8.count)%\(videoURL)\(lengthParam)"
        let audio = "%\(audioURL.utf8.count)%\(audioURL)\(lengthParam)"
        return "edl://!new_stream;!no_clip;!no_chapters;\(video);!new_stream;!no_clip;!no_chapters;\(audio)"
    }
}
