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
    /// HLS only: bandwidth of the variant matching the requested quality,
    /// for players that pick variants by bitrate (mpv's `hls-bitrate`).
    /// nil lets the player choose.
    public var hlsVariantBandwidth: Int?
    /// The tallest picture the video has for this player, such as 2160; nil when unknown
    public var tallestResolution: Int?
    public var clientName: String
    /// Loudness against YouTube's target in dB for `VolumeNormalization`; nil when unknown, e.g. live streams
    public var loudnessDb: Double?

    public init(
        stream: VideoStream,
        isLive: Bool,
        hlsVariantBandwidth: Int? = nil,
        tallestResolution: Int? = nil,
        clientName: String,
        loudnessDb: Double? = nil
    ) {
        self.stream = stream
        self.isLive = isLive
        self.hlsVariantBandwidth = hlsVariantBandwidth
        self.tallestResolution = tallestResolution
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
            if await isStillUsable(cached, request: request, cache: cache, providers: providers) { return cached }
            await cache.remove(videoId: request.videoId)
        }
        // With a TV sign-in the TV app is asked alongside the chain: a Premium account can get better audio there
        let generation = await cache.signedInGeneration
        let tvLeg = Task { await signedInTVStream(request, using: innerTube, providers: providers) }
        return try await withTaskCancellationHandler {
            let baseline: Result<Resolved, Error>
            do {
                baseline = .success(try await resolveChain(request, using: innerTube, cache: cache, providers: providers))
            } catch {
                baseline = .failure(error)
            }
            // Once the chain has a stream, the TV app gets a short grace period instead of holding playback up
            let chain = try? baseline.get()
            let upgrade = await value(of: tvLeg, within: chain == nil ? tvOnlyLimit : tvUpgradeGrace)
            let chosen: Resolved
            // With no chain stream any TV stream will do, even one that reports no bitrate
            if let upgrade, chain.map({ upgrade.result.bitrate > $0.result.bitrate }) ?? true {
                SwiftyTubeLog.notice("TV sign-in stream chosen: itag \(upgrade.result.itag) at \(upgrade.result.bitrate / 1000) kbps")
                if request.policy.storeInCache {
                    await cache.setSignedIn(videoId: request.videoId, result: upgrade.result, since: generation)
                }
                // The chain's SABR track would otherwise keep downloading for nothing
                if let chain { await discardSabr(chain.result, proxy: providers.sabrProxy) }
                chosen = upgrade
            } else {
                chosen = try baseline.get()
            }
            // Reported once, for the stream that plays, not for every candidate tried
            if let format = chosen.format {
                await providers.resolvedFormatHandler?(format)
            }
            return chosen.result
        } onCancel: {
            tvLeg.cancel()
        }
    }

    /// How long the TV app may take after the chain already has a stream
    static let tvUpgradeGrace: Duration = .seconds(2)

    /// How long the TV app may take when it's the only stream left
    static let tvOnlyLimit: Duration = .seconds(20)

    /// `task`'s value if it comes within `limit` (nil: no limit) and the caller isn't cancelled; otherwise nil and the task is cancelled
    static func value<T: Sendable>(of task: Task<T?, Never>, within limit: Duration?) async -> T? {
        // Returns on the first answer, without waiting for a task that ignores its cancellation
        let first = FirstAnswer<T>()
        Task { first.answer(await task.value) }
        let timer = limit.map { limit in
            Task {
                try? await Task.sleep(for: limit)
                if first.answer(nil) { task.cancel() }
            }
        }
        let value = await withTaskCancellationHandler {
            await withCheckedContinuation { first.wait($0) }
        } onCancel: {
            if first.answer(nil) { task.cancel() }
        }
        timer?.cancel()
        return value
    }

    /// A cached stream plays only while its SABR track is served, and a TV sign-in one only while that sign-in lasts
    private static func isStillUsable(
        _ result: PlaybackResult,
        request: StreamResolveRequest,
        cache: StreamCache,
        providers: StreamResolveProviders
    ) async -> Bool {
        if await isStaleSabr(result, proxy: providers.sabrProxy) { return false }
        if await cache.isSignedInTV(videoId: request.videoId) {
            return await tvSignInToken(for: request, providers: providers) != nil
        }
        return true
    }

    /// A SABR URL only plays while the proxy still knows its track; after that it answers 404
    private static func isStaleSabr(_ result: PlaybackResult, proxy: SabrProxy) async -> Bool {
        guard let url = sabrURL(result) else { return false }
        return !(await proxy.isServing(url))
    }

    /// Stops the proxy track behind a SABR stream nobody will play
    private static func discardSabr(_ result: PlaybackResult, proxy: SabrProxy) async {
        guard let url = sabrURL(result) else { return }
        await proxy.stop(url)
    }

    private static func sabrURL(_ result: PlaybackResult) -> URL? {
        guard let url = URL(string: result.streamUrl), url.host == "127.0.0.1", url.path.hasPrefix("/sabr/") else { return nil }
        return url
    }

    private static func isAAC(_ result: PlaybackResult) -> Bool {
        let mime = result.mimeType.lowercased()
        return mime.contains("mp4a") || mime.contains("aac")
    }

    /// Whether a failure could mean the formats are only reachable through SABR
    private static func isSabrOnlyAnswer(_ error: Error) -> Bool {
        // `noStreams` means no streaming data at all, so no SABR URL either
        if case .noStreamUrl = error as? StreamError { return true }
        return false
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
    ) async -> Resolved? {
        guard let token = await tvSignInToken(for: request, providers: providers) else { return nil }
        var options = request.options
        options.tvAccessToken = token
        let report = FormatReport()
        do {
            let result = try await StreamResolver.resolve(
                videoId: request.videoId, client: .tvHtml5, using: innerTube, options: options,
                providers: report.catching(providers)
            )
            if request.policy.preferAAC, !isAAC(result) { return nil }
            if request.policy.validateStreams, !(await StreamResolver.validateStream(url: result.streamUrl)) {
                SwiftyTubeLog.debug("TV sign-in stream failed the Range check")
                return nil
            }
            return Resolved(result: result, format: report.format)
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
    ) async throws -> Resolved {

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
        var nonAACFallback: Resolved?
        // SABR-only answers wait until no client gives a direct URL: a SABR stream lives on this device's proxy
        var sabrAnswers: [SabrAnswer] = []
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

            let report = FormatReport()
            do {
                let result = try await StreamResolver.resolve(
                    videoId: request.videoId,
                    client: entry.client,
                    using: innerTube,
                    options: options,
                    providers: report.catching(providers)
                )

                if request.policy.validateStreams, !entry.skipValidation {
                    let trusted = innerTube.trustedClients
                    if request.policy.trustRecentlyValidatedClients, trusted.isTrusted(entry.client) {
                        SwiftyTubeLog.debug("\(result.clientName) URLs passed recently, skipping Range validation")
                    } else {
                        let check = await StreamResolver.checkStream(
                            url: result.streamUrl,
                            onStreamRejection: providers.onStreamRejection
                        )
                        guard check == .opens else {
                            trusted.failed(entry.client)
                            failing.failed(entry.client, after: check)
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
                    if !isAAC(result) {
                        SwiftyTubeLog.debug("\(result.clientName) returned non-AAC (\(result.mimeType))")
                        if nonAACFallback == nil {
                            nonAACFallback = Resolved(result: result, format: report.format)
                        }
                        continue
                    }
                } else if request.policy.storeInCache {
                    await cache.set(videoId: request.videoId, result: result)
                }
                return Resolved(result: result, format: report.format)
            } catch {
                lastError = error
                // A web client's answer can be SABR only: formats with neither a URL nor a cipher
                if entry.client.useWebPoTokens, !request.options.forDownload, isSabrOnlyAnswer(error) {
                    SwiftyTubeLog.debug("\(entry.client.clientName) answered SABR only, trying it after the other clients")
                    sabrAnswers.append(SabrAnswer(entry: entry, options: options, error: error))
                    continue
                }
                SwiftyTubeLog.error("\(entry.client.clientName) failed: \(error.localizedDescription)")
                progress.note(error, from: entry.client, failing: failing)
            }
        }

        for answer in sabrAnswers where !progress.shouldSkip(answer.entry.client) {
            let report = FormatReport()
            do {
                guard let sabr = try await resolveSabr(
                    videoId: request.videoId, client: answer.entry.client, using: innerTube, options: answer.options,
                    providers: report.catching(providers), proxy: providers.sabrProxy
                ) else {
                    progress.note(answer.error, from: answer.entry.client, failing: failing)
                    continue
                }
                // The proxy's URL gets the same Range check a direct URL would
                if request.policy.validateStreams, !answer.entry.skipValidation {
                    let check = await StreamResolver.checkStream(url: sabr.streamUrl)
                    guard check == .opens else {
                        await discardSabr(sabr, proxy: providers.sabrProxy)
                        lastError = StreamError.validationFailed(sabr.clientName)
                        failing.failed(answer.entry.client, after: check)
                        SwiftyTubeLog.debug("\(sabr.clientName) SABR stream failed the Range check, trying next")
                        continue
                    }
                }
                failing.succeeded(answer.entry.client)
                // Held back like any other non-AAC stream when AAC is preferred
                if request.policy.preferAAC, !isAAC(sabr) {
                    if nonAACFallback == nil {
                        nonAACFallback = Resolved(result: sabr, format: report.format)
                    } else {
                        await discardSabr(sabr, proxy: providers.sabrProxy)
                    }
                    continue
                }
                if request.policy.storeInCache {
                    await cache.set(videoId: request.videoId, result: sabr)
                }
                return Resolved(result: sabr, format: report.format)
            } catch {
                lastError = error
                SwiftyTubeLog.error("\(answer.entry.client.clientName) SABR failed: \(error.localizedDescription)")
                progress.note(error, from: answer.entry.client, failing: failing)
            }
        }

        if request.policy.preferAAC, let fallback = nonAACFallback {
            SwiftyTubeLog.debug("No AAC stream found - falling back to \(fallback.result.mimeType)")
            return fallback
        }

        if request.policy.expiredCacheFallback,
           let expired = await cache.getExpired(videoId: request.videoId),
           await isStillUsable(expired, request: request, cache: cache, providers: providers) {
            SwiftyTubeLog.notice("All clients failed for \(request.videoId), falling back to expired cache")
            return Resolved(result: expired, format: nil)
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
                    failing.succeeded(entry.client)
                    return hlsStream(hlsURL, playlist: playlist, isLive: true, options: request.options, clientName: clientName)
                }

                let allFormats = (streamingData.formats ?? []) + (streamingData.adaptiveFormats ?? [])
                let videoQuality = request.options.videoQuality
                let tallCodecs = request.options.tallVideoCodecs

                var candidate: VideoCandidate?
                if let muxed = FormatSelector.bestVideoFormat(from: allFormats, preference: videoQuality),
                   let url = muxed.url {
                    candidate = VideoCandidate(stream: .muxed(url), videoURL: url, loudnessDb: response.loudnessDb(of: muxed))
                } else if let video = FormatSelector.bestVideoOnlyFormat(
                    from: allFormats, preference: videoQuality, tallCodecs: tallCodecs
                ),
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
                    let check = await videoCheck(candidate.videoURL, from: entry, request: request, using: innerTube)
                    if check == .opens {
                        failing.succeeded(entry.client)
                        return ResolvedVideoStream(
                            stream: candidate.stream,
                            isLive: false,
                            tallestResolution: FormatSelector.tallestResolution(in: allFormats, tallCodecs: tallCodecs),
                            clientName: clientName,
                            loudnessDb: candidate.loudnessDb
                        )
                    }
                    lastError = StreamError.validationFailed(clientName)
                    // The client still serves when its HLS below plays
                    if hlsURL?.isEmpty != false { failing.failed(entry.client, after: check) }
                }

                if let hlsURL, !hlsURL.isEmpty {
                    // Without the playlist the player picks the variant itself
                    let playlist = try? await HLSMultivariantPlaylist.fetch(url: hlsURL)
                    try Task.checkCancellation()
                    failing.succeeded(entry.client)
                    var resolved = hlsStream(
                        hlsURL, playlist: playlist ?? "", isLive: false, options: request.options, clientName: clientName
                    )
                    resolved.loudnessDb = response.loudnessDb(of: nil)
                    return resolved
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

    /// A multivariant playlist with the variant for the quality asked for
    private static func hlsStream(
        _ url: String,
        playlist: String,
        isLive: Bool,
        options: StreamResolveOptions,
        clientName: String
    ) -> ResolvedVideoStream {
        let variants = HLSMultivariantPlaylist.variants(in: playlist)
        let codecs = options.tallVideoCodecs
        return ResolvedVideoStream(
            stream: .hls(url),
            isLive: isLive,
            hlsVariantBandwidth: options.videoQuality == .auto
                ? nil
                : HLSMultivariantPlaylist.variant(for: options.videoQuality, in: variants, tallCodecs: codecs)?.bandwidth,
            tallestResolution: HLSMultivariantPlaylist.playable(variants, tallCodecs: codecs).compactMap(\.resolution).max(),
            clientName: clientName
        )
    }

    /// A stream to play, and the URL that shows whether it opens
    private struct VideoCandidate {
        let stream: VideoStream
        let videoURL: String
        let loudnessDb: Double?
    }

    /// The Range check `resolveFirstValid` does, on the video URL: some clients
    /// (ANDROID_VR) serve audio that opens and video that is refused with a 403
    private static func videoCheck(
        _ url: String,
        from entry: FallbackClient,
        request: StreamResolveRequest,
        using innerTube: InnerTubeClient
    ) async -> StreamCheck {
        guard request.policy.validateStreams, !entry.skipValidation else { return .opens }
        let trusted = innerTube.trustedVideoClients
        if request.policy.trustRecentlyValidatedClients, trusted.isTrusted(entry.client) {
            return .opens
        }
        let check = await StreamResolver.checkStream(url: url)
        guard check == .opens else {
            trusted.failed(entry.client)
            SwiftyTubeLog.debug("\(entry.client.clientName) video URL failed the Range check, trying next")
            return check
        }
        trusted.passed(entry.client)
        return .opens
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

/// A stream and its format report, held back until it is the stream returned
private struct Resolved: Sendable {
    let result: PlaybackResult
    let format: ResolvedFormatInfo?
}

/// Keeps one resolve's format report instead of passing it straight to the app
private final class FormatReport: Sendable {
    private let caught = OSAllocatedUnfairLock<ResolvedFormatInfo?>(initialState: nil)

    var format: ResolvedFormatInfo? { caught.withLock { $0 } }

    func catching(_ providers: StreamResolveProviders) -> StreamResolveProviders {
        guard providers.resolvedFormatHandler != nil else { return providers }
        var copy = providers
        copy.resolvedFormatHandler = { [caught] info in caught.withLock { $0 = info } }
        return copy
    }
}

/// The first answer of a race; later answers are ignored
private final class FirstAnswer<T: Sendable>: Sendable {
    private struct State: Sendable {
        var waiter: CheckedContinuation<T?, Never>?
        var answered = false
        var answer: T?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func wait(_ continuation: CheckedContinuation<T?, Never>) {
        let early = state.withLock { state -> T?? in
            if state.answered { return .some(state.answer) }
            state.waiter = continuation
            return nil
        }
        if let early { continuation.resume(returning: early) }
    }

    /// True when this was the first answer
    @discardableResult
    func answer(_ value: T?) -> Bool {
        let (first, waiter) = state.withLock { state -> (Bool, CheckedContinuation<T?, Never>?) in
            guard !state.answered else { return (false, nil) }
            state.answered = true
            state.answer = value
            defer { state.waiter = nil }
            return (true, state.waiter)
        }
        waiter?.resume(returning: value)
        return first
    }
}

/// A web client's SABR-only answer, tried once the rest of the chain has no direct URL
private struct SabrAnswer {
    let entry: FallbackClient
    let options: StreamResolveOptions
    let error: Error
}
