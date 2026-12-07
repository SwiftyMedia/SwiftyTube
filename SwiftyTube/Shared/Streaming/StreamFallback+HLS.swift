//
//  StreamFallback+HLS.swift
//  SwiftyTube
//
//  Created by 686udjie on 04/12/2026.
//

import Foundation

extension StreamFallback {
    /// Clients whose `/player` responses carry an HLS manifest for every
    /// video, not just live streams, that plays without a PO token
    /// (checked Dec 2026).
    public static let hlsManifestClients: [YouTubeClient] = [.iOS, .visionOS]

    /// The video's HLS multivariant playlist URL, for players that only take
    /// HLS, such as AVPlayer for picture in picture and AirPlay. The variants
    /// reference separate audio renditions, so load the playlist itself.
    ///
    /// Each client is tried in turn, and its manifest is fetched once to
    /// check it works. Throws `UpcomingLiveStreamError` for streams that
    /// haven't started, else the last client's error.
    public static func resolveHLSManifest(
        videoId: String,
        using innerTube: InnerTubeClient,
        clients: [YouTubeClient] = hlsManifestClients
    ) async throws -> String {
        var lastError: Error = StreamError.noSuitableFormat
        if clients.contains(where: { !$0.useWebPoTokens }) {
            await innerTube.primeVisitorData()
        }
        var progress = ChainProgress(retired: innerTube.retiredClients)
        for client in clients {
            if progress.shouldSkip(client) { continue }
            do {
                let response: PlayerResponse = try await innerTube.playerResponse(videoId: videoId, client: client)
                let playability = response.playabilityStatus
                if playability?.status == "LIVE_STREAM_OFFLINE" || response.videoDetails?.isUpcoming == true {
                    throw UpcomingLiveStreamError(
                        reason: playability?.reason,
                        scheduledStartTime: playability?.scheduledStartTime
                    )
                }
                if let status = playability?.status, status != "OK" {
                    lastError = StreamError.unplayable(reason: playability?.reason ?? status)
                    progress.note(lastError, from: client)
                    continue
                }
                guard let url = response.streamingData?.hlsManifestUrl, !url.isEmpty else {
                    lastError = StreamError.noSuitableFormat
                    continue
                }
                _ = try await HLSMultivariantPlaylist.fetch(url: url)
                return url
            } catch let upcoming as UpcomingLiveStreamError {
                throw upcoming
            } catch {
                lastError = error
                SwiftyTubeLog.debug("\(client.clientName) HLS manifest failed: \(error)")
            }
        }
        throw lastError
    }
}
