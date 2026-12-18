//
//  StreamFallback+Sabr.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation

public extension StreamFallback {
    /// Plays `videoId` through SABR: asks `client` (a web client; WEB_REMIX for Music) for `/player`,
    /// rewrites the streaming URL's `n` with the cipher providers, and serves the audio from `proxy`.
    /// Returns nil when the response has no SABR stream, and for downloads, which need a real URL. The GVS PoToken
    /// is `options.streamingDataPoToken` if already minted, else the pending prefetch, then `providers.poTokenProvider`,
    /// asked only when googlevideo wants one
    static func resolveSabr(
        videoId: String,
        client: YouTubeClient = .webRemix,
        using innerTube: InnerTubeClient,
        options: StreamResolveOptions = .default,
        providers: StreamResolveProviders = .none,
        proxy: SabrProxy = .shared
    ) async throws -> PlaybackResult? {
        guard !options.forDownload else { return nil }
        let signatureTimestamp = client.useSignatureTimestamp ? await providers.signatureTimestamp?() : nil
        let raw = try await innerTube.player(
            videoId: videoId,
            client: client,
            options: PlayerRequestOptions(signatureTimestamp: signatureTimestamp, poToken: options.poToken)
        )
        let response = (try? JSONSerialization.data(withJSONObject: raw))
            .flatMap { try? JSONDecoder().decode(PlayerResponse.self, from: $0) }
        if let status = response?.playabilityStatus, status.status != "OK" {
            throw StreamError.unplayable(reason: status.reason ?? status.status ?? "Unknown")
        }
        guard var bootstrap = SabrBootstrap.from(
            playerResponse: raw,
            client: client,
            poToken: options.streamingDataPoToken,
            audioQuality: options.audioQuality,
            audioTrack: options.audioTrack,
            preferredFormat: options.preferredFormat
        ) else { return nil }

        if bootstrap.needsNTransform {
            // A cipher blob with no `s` only gets its URL's `n` rewritten
            guard let cipherURL = providers.cipherURL, let playerJs = providers.playerJs else { throw StreamError.noStreamUrl }
            let cipherText = "url=\(StreamResolver.encodeQueryValue(bootstrap.serverAbrStreamingUrl))"
            guard let rewritten = bootstrap.withStreamingURL(try await cipherURL(cipherText, try await playerJs())) else {
                throw StreamError.noStreamUrl
            }
            bootstrap = rewritten
        }

        let latePoToken = sabrLatePoToken(
            videoId: videoId, pending: options.pendingStreamingDataPoToken, provider: providers.poTokenProvider
        )
        let url = try await proxy.load(bootstrap, latePoToken: latePoToken)

        let details = response?.videoDetails
        let formats = (response?.streamingData?.formats ?? []) + (response?.streamingData?.adaptiveFormats ?? [])
        let duration = details?.lengthSeconds.flatMap(Int.init)
        if let duration, let resolvedId = details?.videoId {
            DurationCache.set(resolvedId, duration)
        }
        let format = bootstrap.audioFormat
        let result = PlaybackResult(
            streamUrl: url.absoluteString,
            itag: format.itag,
            mimeType: format.mimeType,
            bitrate: format.bitrate,
            audioQuality: format.audioQuality ?? "",
            videoId: details?.videoId ?? videoId,
            title: details?.title,
            author: details?.author,
            duration: duration,
            expiresInSeconds: bootstrap.expiresInSeconds ?? 0,
            clientName: client.clientName,
            musicVideoType: details?.musicVideoType,
            hasVideoContent: (formats.compactMap(\.height).max() ?? 0) >= 480,
            muxedStreamUrl: nil,
            loudnessDb: format.loudnessDb ?? response?.playerConfig?.audioConfig?.loudnessDb
        )
        await providers.resolvedFormatHandler?(ResolvedFormatInfo(
            videoId: result.videoId,
            itag: format.itag,
            mimeType: format.mimeType,
            codecs: Format.codec(of: format.mimeType),
            bitrate: format.bitrate,
            contentLength: format.contentLength ?? 0,
            loudnessDb: result.loudnessDb,
            playbackUrl: response?.playbackTracking?.videostatsPlaybackUrl?.baseUrl
        ))
        SwiftyTubeLog.debug("SABR: \(client.clientName) itag=\(format.itag) served from the local proxy")
        return result
    }
}

extension StreamFallback {
    /// The pending prefetch's token, or one minted by `provider` once the chain has cancelled that prefetch
    static func sabrLatePoToken(
        videoId: String,
        pending: (@Sendable () async -> String?)?,
        provider: (@Sendable (String) async -> PoTokenResult?)?
    ) -> (@Sendable () async -> String?)? {
        guard pending != nil || provider != nil else { return nil }
        return {
            if let pending, let token = await pending() { return token }
            guard let provider else { return nil }
            return await provider(videoId)?.streamingDataPoToken
        }
    }
}

private extension Format {
    /// The `codecs` value of a MIME type, as `Format.codec` reads it
    static func codec(of mimeType: String) -> String {
        guard let start = mimeType.range(of: "codecs=\""),
              let end = mimeType[start.upperBound...].firstIndex(of: "\"") else { return mimeType }
        return String(mimeType[start.upperBound ..< end])
    }
}
