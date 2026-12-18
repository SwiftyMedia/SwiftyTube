//
//  SabrProxy.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation
import Network

/// Serves SABR audio to a local player such as mpv as one ordinary file on 127.0.0.1, with its full
/// `Content-Length` and Range support, so the player can seek anywhere. A Range request becomes SABR
/// requests through the format's own index (MP4 `sidx`, WebM `Cues`, both inside SABR's init segment):
/// the index gives the media time of the segment holding the byte asked for, SABR streams from that
/// time, and each segment lands at the byte offset its media header names
public actor SabrProxy {
    public static let shared = SabrProxy()

    struct Settings {
        /// Media kept in memory per track
        var cacheLimit = 32 * 1024 * 1024
        /// How far a fetcher may run ahead of the furthest byte its readers asked for
        var readaheadBytes: Int64 = 16 * 1024 * 1024
        /// A reader this close past a fetcher's progress waits for it instead of starting another
        var fetchWindowBytes: Int64 = 1024 * 1024
        /// SABR sessions per track at once (mpv probes the end of a file while it plays the start)
        var maxFetchers = 2
        /// Tracks with live sessions and caches; older ones restart on their next request
        var maxLiveTracks = 4
        /// Loaded tracks whose URLs keep working
        var maxKnownTracks = 64
        /// Fetcher restarts for one byte before its request fails
        var maxAttempts = 3
        var loadTimeoutMs: Int64 = 20_000
        var maxRequestsWithoutProgress = 3
        var sleep: @Sendable (Int64) async throws -> Void = { try await Task.sleep(for: .milliseconds($0)) }
    }

    struct Layout {
        let initData: Data
        let totalLength: Int64
        let index: SabrSegmentIndex?
        var initLength: Int64 { Int64(initData.count) }
    }

    final class Fetcher {
        let id: Int
        let targetByte: Int64
        /// Where its first media byte should land; readers before it need another fetcher
        let expectedStart: Int64
        var task: Task<Void, Never>?
        var firstByte: Int64?
        var frontier: Int64?
        var demand: Int64
        var lastUsed = ContinuousClock.now

        init(id: Int, targetByte: Int64, expectedStart: Int64) {
            self.id = id
            self.targetByte = targetByte
            self.expectedStart = expectedStart
            demand = targetByte
        }
    }

    struct Reader {
        var fetcherId: Int?
        var position: Int64 = -1
        var attempts = 0
        var lastFailure: Error?
    }

    final class Track {
        let id: Int
        let bootstrap: SabrBootstrap
        let latePoToken: (@Sendable () async -> Data?)?
        var layout: Layout?
        /// Why the init segment never came
        var failure: Error?
        var cache: SabrByteCache
        var fetchers: [Int: Fetcher] = [:]
        var readers: [Int: Reader] = [:]
        var waiters: [Int: CheckedContinuation<Void, Error>] = [:]
        var nextReaderId = 1
        var lastAccess = ContinuousClock.now

        init(id: Int, bootstrap: SabrBootstrap, latePoToken: (@Sendable () async -> Data?)?, cacheLimit: Int) {
            self.id = id
            self.bootstrap = bootstrap
            self.latePoToken = latePoToken
            cache = SabrByteCache(limit: cacheLimit)
        }
    }

    private struct Known {
        let bootstrap: SabrBootstrap
        let latePoToken: (@Sendable () async -> Data?)?
    }

    let session: URLSession
    let settings: Settings
    let queue = DispatchQueue(label: "SwiftyTube.SabrProxy")
    private var listener: NWListener?
    private var port: UInt16?
    /// The listener start every concurrent `load` shares
    private var listening: Task<UInt16, Error>?
    private var known: [Int: Known] = [:]
    var tracks: [Int: Track] = [:]
    private var nextTrackId = 1
    private var nextWaiterId = 1
    /// Unique across tracks, so a retired track's fetcher never matches its restart's
    var nextFetcherId = 1

    public init(session: URLSession = SabrAudioStream.defaultSession) {
        self.init(session: session, settings: Settings())
    }

    init(session: URLSession, settings: Settings) {
        self.session = session
        self.settings = settings
    }

    /// Starts streaming `bootstrap` and returns its local URL once the init segment has arrived.
    /// `latePoToken` (base64url) is asked only if googlevideo demands attestation. Earlier URLs keep working
    public func load(_ bootstrap: SabrBootstrap, latePoToken: (@Sendable () async -> String?)? = nil) async throws -> URL {
        let port = try await startListening()
        let id = nextTrackId
        nextTrackId += 1
        let provider = latePoToken.map { provider in
            { @Sendable () async -> Data? in
                await provider().flatMap { SabrBootstrap.decodeBase64URL($0, maxBytes: SabrBootstrap.maxPoTokenBytes) }
            }
        }
        known[id] = Known(bootstrap: bootstrap, latePoToken: provider)
        if known.count > settings.maxKnownTracks, let oldest = known.keys.min() {
            known.removeValue(forKey: oldest)
            retire(oldest)
        }
        guard let track = revive(id) else { throw CancellationError() }
        let timeout = Task { [loadTimeoutMs = settings.loadTimeoutMs] in
            try await Task.sleep(for: .milliseconds(loadTimeoutMs))
            self.loadTimedOut(id)
        }
        defer { timeout.cancel() }
        do {
            while track.layout == nil {
                if let failure = track.failure { throw failure }
                guard tracks[id] === track else { throw CancellationError() }
                try await waitForChange(track)
            }
            guard let url = URL(string: "http://127.0.0.1:\(port)/sabr/\(id)/\(bootstrap.videoId).\(bootstrap.audioFormat.container)") else {
                throw StreamError.noStreamUrl
            }
            SwiftyTubeLog.debug("SABR proxy: serving \(bootstrap)")
            return url
        } catch {
            // Its URL was never handed out, so nothing else would stop it
            stop(trackId: id)
            throw error
        }
    }

    /// True while a request for `url`, from `load`, would not answer 404: its track is live or can restart
    public func isServing(_ url: URL) -> Bool {
        guard let port, url.scheme == "http", url.host == "127.0.0.1", url.port == Int(port) else { return false }
        let parts = url.path.split(separator: "/")
        guard parts.count == 3, parts[0] == "sabr", let id = Int(parts[1]) else { return false }
        return known[id] != nil
    }

    /// Stops every track; their URLs answer 404 from now on
    public func stop() {
        for id in Array(tracks.keys) { retire(id) }
        known = [:]
    }

    /// Stops the track behind `url`, from `load`
    public func stop(_ url: URL) {
        let parts = url.path.split(separator: "/")
        guard parts.count >= 2, parts[0] == "sabr", let id = Int(parts[1]) else { return }
        stop(trackId: id)
    }

    private func stop(trackId id: Int) {
        retire(id)
        known.removeValue(forKey: id)
    }

    // MARK: - Tracks

    /// The live state of track `id`, restarting it from its bootstrap if it was retired; nil once stopped
    func revive(_ id: Int) -> Track? {
        if let track = tracks[id] {
            track.lastAccess = .now
            return track
        }
        guard let entry = known[id] else { return nil }
        if tracks.count >= settings.maxLiveTracks,
           let oldest = tracks.values.filter({ $0.readers.isEmpty }).min(by: { $0.lastAccess < $1.lastAccess }) {
            retire(oldest.id)
        }
        let track = Track(id: id, bootstrap: entry.bootstrap, latePoToken: entry.latePoToken, cacheLimit: settings.cacheLimit)
        tracks[id] = track
        startFetcher(track, targetByte: 0, attempt: 0)
        return track
    }

    /// Drops a track's sessions and cache; waiting readers fail
    func retire(_ id: Int) {
        guard let track = tracks.removeValue(forKey: id) else { return }
        for fetcher in track.fetchers.values { fetcher.task?.cancel() }
        track.fetchers = [:]
        let waiters = track.waiters
        track.waiters = [:]
        for waiter in waiters.values { waiter.resume(throwing: CancellationError()) }
    }

    private func loadTimedOut(_ id: Int) {
        guard let track = tracks[id], track.layout == nil, track.failure == nil else { return }
        track.failure = SabrError("SABR init segment did not arrive in time", kind: .transport)
        notifyChange(track)
    }

    // MARK: - Waiting

    /// Suspends until the track changes: a chunk lands, a fetcher ends or a reader moves on
    func waitForChange(_ track: Track) async throws {
        let id = nextWaiterId
        nextWaiterId += 1
        let trackId = track.id
        // Both closures go through `self`: one that does not capture it is nonisolated and runs off the actor
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                self.addWaiter(continuation, id: id, trackId: trackId)
            }
        } onCancel: {
            Task { await self.cancelWaiter(id, trackId: trackId) }
        }
    }

    private func addWaiter(_ continuation: CheckedContinuation<Void, Error>, id: Int, trackId: Int) {
        guard !Task.isCancelled, let track = tracks[trackId] else {
            continuation.resume(throwing: CancellationError())
            return
        }
        track.waiters[id] = continuation
    }

    private func cancelWaiter(_ id: Int, trackId: Int) {
        tracks[trackId]?.waiters.removeValue(forKey: id)?.resume(throwing: CancellationError())
    }

    func notifyChange(_ track: Track) {
        let waiters = track.waiters
        track.waiters = [:]
        for waiter in waiters.values { waiter.resume() }
    }

    // MARK: - Listening

    /// The listening port; concurrent callers share one start, and a failed start is retried by the next caller
    private func startListening() async throws -> UInt16 {
        if let port { return port }
        if let listening { return try await listening.value }
        let start = Task { try await self.openListener() }
        listening = start
        do {
            return try await start.value
        } catch {
            if listening == start { listening = nil }
            throw error
        }
    }

    private func openListener() async throws -> UInt16 {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            self?.serve(connection)
        }
        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            // Answers once: the handler goes as soon as the listener is ready or has failed
            listener.stateUpdateHandler = { [weak listener] state in
                switch state {
                case .ready:
                    listener?.stateUpdateHandler = nil
                    continuation.resume(returning: listener?.port?.rawValue ?? 0)
                case .failed(let error):
                    listener?.stateUpdateHandler = nil
                    // The next `load` starts a fresh one
                    listener?.cancel()
                    continuation.resume(throwing: error)
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
        self.listener = listener
        self.port = port
        return port
    }
}
