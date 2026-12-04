//
//  YouTubeWatchTimeReporter.swift
//  SwiftyTube
//
//  Created by 686udjie on 04/12/2026.
//

import Foundation

/// Reports one playback to YouTube the way the web player does, so history
/// shows how far you got and other devices can resume there.
///
/// Build it from a WEB `/player` response (stats URLs minted by other
/// clients are accepted but never recorded), then call `update` about once
/// a second while the video is open and `finish` when it closes:
///
/// - The first `update` that sees playback running sends the
///   `api/stats/playback` ping (the history entry).
/// - `api/stats/watchtime` pings follow after 10, 20 and 30 seconds of
///   playback, then every 40, and when playback pauses. Each carries the
///   stretches watched since the last one and the current position.
///
/// Both kinds share one client playback nonce (`cpn`), which is how YouTube
/// ties them to the same playback. Live streams get the playback ping only.
public actor YouTubeWatchTimeReporter {
    public nonisolated let videoId: String

    private let client: InnerTubeClient
    private let statsClient: YouTubeClient
    private let playbackUrl: String?
    private let watchtimeUrl: String?
    private let durationSeconds: Int
    private let isLive: Bool
    private let playlistId: String?
    private let cpn = RequestBuilder.randomCpn()

    private var tracker = WatchTimeTracker()
    private var startedAt: Date?
    private var isFinished = false

    /// Nil when the response carries no stats URLs (signed out, or an
    /// unplayable video).
    ///
    /// - Parameters:
    ///   - playerResponse: the raw WEB `/player` JSON for this video.
    ///   - playlistId: the playlist being played through, if any.
    ///   - statsClient: the client that fetched `playerResponse`.
    public init?(
        client: InnerTubeClient,
        playerResponse json: [String: Any],
        playlistId: String? = nil,
        statsClient: YouTubeClient = .web
    ) {
        let playbackUrl = InnerTubeDecode.string(
            at: ["playbackTracking", "videostatsPlaybackUrl", "baseUrl"], in: json
        )
        let watchtimeUrl = InnerTubeDecode.string(
            at: ["playbackTracking", "videostatsWatchtimeUrl", "baseUrl"], in: json
        )
        guard let videoId = InnerTubeDecode.string(at: ["videoDetails", "videoId"], in: json),
              playbackUrl != nil || watchtimeUrl != nil else { return nil }
        self.videoId = videoId
        self.client = client
        self.statsClient = statsClient
        self.playbackUrl = playbackUrl
        self.watchtimeUrl = watchtimeUrl
        self.durationSeconds = InnerTubeDecode.intFromStringOrInt(
            InnerTubeDecode.dict(at: ["videoDetails"], in: json)?["lengthSeconds"]
        ) ?? 0
        self.isLive = InnerTubeDecode.dict(at: ["videoDetails"], in: json)?["isLive"] as? Bool ?? false
        self.playlistId = playlistId
    }

    /// Feeds where playback is. Call about once a second; a jump bigger than
    /// playback could have covered counts as a seek.
    ///
    /// - Parameters:
    ///   - position: the current position in seconds.
    ///   - isPlaying: whether playback is running (not paused or buffering).
    ///   - speed: the playback rate, so 2× playback isn't taken for seeking.
    public func update(position: Double, isPlaying: Bool, speed: Double = 1) async {
        guard !isFinished, position.isFinite else { return }
        if startedAt == nil {
            guard isPlaying else { return }
            startedAt = Date()
            await sendPlaybackPing()
        }
        guard !isLive else { return }
        if let state = tracker.update(position: position, isPlaying: isPlaying, speed: speed, now: Date()) {
            await sendWatchtimePing(position: position, state: state, isFinal: false)
        }
    }

    /// Sends the last ping. `position` nil uses the last one `update` saw.
    /// Nothing is sent when playback never started.
    public func finish(position: Double? = nil) async {
        guard !isFinished else { return }
        isFinished = true
        guard startedAt != nil, !isLive, let position = position ?? tracker.lastPosition else { return }
        _ = tracker.update(position: position, isPlaying: false, speed: 1, now: Date())
        await sendWatchtimePing(position: position, state: .paused, isFinal: true)
    }

    private func sendPlaybackPing() async {
        guard let playbackUrl else { return }
        do {
            try await client.sendPlaybackPing(
                trackingUrl: playbackUrl, playlistId: playlistId, client: statsClient, cpn: cpn
            )
        } catch {
            SwiftyTubeLog.error("Playback ping failed for \(videoId): \(error)")
        }
    }

    private func sendWatchtimePing(position: Double, state: WatchTimeTracker.State, isFinal: Bool) async {
        let segments = tracker.takeSegments(endingAt: position)
        guard let watchtimeUrl, !segments.isEmpty || isFinal else { return }
        let ping = WatchtimePing(
            trackingUrl: watchtimeUrl,
            videoId: videoId,
            durationSeconds: durationSeconds,
            playlistId: playlistId,
            cpn: cpn,
            segments: segments.isEmpty ? [position...position] : segments,
            mediaTime: position,
            state: state.rawValue,
            realTime: startedAt.map { Date().timeIntervalSince($0) } ?? 0,
            isFinal: isFinal
        )
        do {
            try await client.sendWatchtimePing(ping, client: statsClient)
        } catch {
            SwiftyTubeLog.error("Watchtime ping failed for \(videoId): \(error)")
        }
    }
}

/// One `api/stats/watchtime` ping of a playback a reporter is tracking.
struct WatchtimePing: Sendable {
    var trackingUrl: String
    var videoId: String
    var durationSeconds: Int
    var playlistId: String?
    var cpn: String
    var segments: [ClosedRange<Double>]
    var mediaTime: Double
    var state: String
    var realTime: Double
    var isFinal: Bool
}

extension InnerTubeClient {
    /// Sends a reporter's watchtime ping with this client's session.
    func sendWatchtimePing(_ ping: WatchtimePing, client: YouTubeClient) async throws {
        let cfg = try await ytcfg(videoId: ping.videoId, client: client)
        guard let xsrf = cfg.xsrfToken, !xsrf.isEmpty else { throw InnerTubeError.decodingFailed }
        try await sendWatchtimeBeacon(
            RequestBuilder.WatchtimeBeacon(
                config: config,
                trackingUrl: canonicalStatsURL(ping.trackingUrl),
                xsrfToken: xsrf,
                cfg: cfg,
                client: client,
                auth: auth,
                videoId: ping.videoId,
                watchedSeconds: Int(ping.mediaTime),
                durationSeconds: ping.durationSeconds,
                playlistId: ping.playlistId,
                cpn: ping.cpn,
                segments: ping.segments,
                mediaTime: ping.mediaTime,
                state: ping.state,
                realTime: ping.realTime,
                isFinal: ping.isFinal
            )
        )
    }
}

/// Which stretches of a video were watched since the last watchtime ping,
/// and when the next ping is due. No networking: `YouTubeWatchTimeReporter`
/// feeds it positions and sends what it hands back.
struct WatchTimeTracker {
    enum State: String {
        case playing
        case paused
    }

    /// Seconds of playback before each scheduled ping: 10, 20, 30, then
    /// every 40, like the web player.
    private(set) var nextPingAfter: Double = 10
    /// Seconds actually played, seeks excluded.
    private(set) var playedSeconds: Double = 0
    private(set) var lastPosition: Double?

    private var closedSegments: [ClosedRange<Double>] = []
    private var openStart: Double?
    private var lastUpdate: Date?
    private var wasPlaying = false

    /// Records where playback is; returns the state to ping with when a
    /// ping is due now.
    mutating func update(position: Double, isPlaying: Bool, speed: Double, now: Date) -> State? {
        let elapsed = lastUpdate.map { max(now.timeIntervalSince($0), 0) } ?? 0
        defer {
            lastUpdate = now
            lastPosition = position
            wasPlaying = isPlaying
        }

        guard isPlaying else {
            if let start = openStart, let last = lastPosition {
                // Paused where it stopped, unless it also jumped while paused.
                let end = abs(position - last) <= 2 ? position : last
                close(start, end)
                openStart = nil
            }
            return wasPlaying && !closedSegments.isEmpty ? .paused : nil
        }

        if let start = openStart, let last = lastPosition {
            let expected = last + elapsed * max(speed, 0.1)
            if abs(position - expected) > max(2, elapsed * speed * 0.5) {
                close(start, last)
                openStart = position
            } else {
                playedSeconds += max(position - last, 0)
            }
        } else {
            openStart = position
        }

        guard playedSeconds >= nextPingAfter else { return nil }
        nextPingAfter += nextPingAfter < 30 ? 10 : 40
        return .playing
    }

    /// The stretches to report, the one playing now cut at `position`;
    /// clears them so the next ping starts afresh.
    mutating func takeSegments(endingAt position: Double) -> [ClosedRange<Double>] {
        if let start = openStart {
            close(start, position)
            openStart = position
        }
        defer { closedSegments = [] }
        return closedSegments
    }

    private mutating func close(_ start: Double, _ end: Double) {
        guard end - start > 0.001 else { return }
        closedSegments.append(start...end)
    }
}
