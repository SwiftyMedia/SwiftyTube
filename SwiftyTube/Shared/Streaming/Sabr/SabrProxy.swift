//
//  SabrProxy.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation
import Network
import os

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
        /// Fails the track if its init segment is late; armed on every start
        var initDeadline: Task<Void, Never>?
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
        /// The URL's percent-encoded path, which a request must match whole
        let path: String
    }

    let session: URLSession
    let settings: Settings
    let queue = DispatchQueue(label: "SwiftyTube.SabrProxy")
    private var listener: NWListener?
    private var port: UInt16?
    /// The listener start every concurrent `load` shares
    private var listening: Task<UInt16, Error>?
    private var known: [Int: Known] = [:]
    /// Track IDs by URL path; the paths carry a random token, so other local processes cannot guess them
    private var idsByPath: [String: Int] = [:]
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
        let file = "\(bootstrap.videoId).\(bootstrap.audioFormat.container)"
        guard let url = URL(string: "http://127.0.0.1:\(port)/sabr/\(Self.makeToken())/\(file)"),
              let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath else {
            throw StreamError.noStreamUrl
        }
        let id = nextTrackId
        nextTrackId += 1
        let provider = latePoToken.map { provider in
            { @Sendable () async -> Data? in
                await provider().flatMap { SabrBootstrap.decodeBase64URL($0, maxBytes: SabrBootstrap.maxPoTokenBytes) }
            }
        }
        known[id] = Known(bootstrap: bootstrap, latePoToken: provider, path: path)
        idsByPath[path] = id
        if known.count > settings.maxKnownTracks, let oldest = known.keys.min() {
            forget(oldest)
            retire(oldest)
        }
        // `revive` bounds the wait for the init segment by `loadTimeoutMs`
        guard let track = revive(id) else { throw CancellationError() }
        do {
            while track.layout == nil {
                if let failure = track.failure { throw failure }
                guard tracks[id] === track else { throw CancellationError() }
                try await waitForChange(track)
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
        return trackId(for: url) != nil
    }

    /// Stops every track; their URLs answer 404 from now on
    public func stop() {
        for id in Array(tracks.keys) { retire(id) }
        known = [:]
        idsByPath = [:]
    }

    /// Stops the track behind `url`, from `load`
    public func stop(_ url: URL) {
        guard let id = trackId(for: url) else { return }
        stop(trackId: id)
    }

    private func stop(trackId id: Int) {
        retire(id)
        forget(id)
    }

    private func forget(_ id: Int) {
        guard let entry = known.removeValue(forKey: id) else { return }
        idsByPath.removeValue(forKey: entry.path)
    }

    /// The track a request path names: token and file name must both match; a query is ignored
    func trackId(forPath path: String) -> Int? {
        let path = path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? path
        return idsByPath[path]
    }

    func trackId(for url: URL) -> Int? {
        URLComponents(url: url, resolvingAgainstBaseURL: false).flatMap { trackId(forPath: $0.percentEncodedPath) }
    }

    /// 128 random bits as hex, from the system's cryptographic generator
    static func makeToken() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0 ..< 2).map { _ in
            let hex = String(generator.next() as UInt64, radix: 16)
            return String(repeating: "0", count: 16 - hex.count) + hex
        }.joined()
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
        // A restart for a later request waits no longer than `load` does: upstream can hold a response open without media
        track.initDeadline = Task { [weak track, loadTimeoutMs = settings.loadTimeoutMs] in
            guard (try? await Task.sleep(for: .milliseconds(loadTimeoutMs))) != nil, let track else { return }
            self.initTimedOut(track)
        }
        startFetcher(track, targetByte: 0, attempt: 0)
        return track
    }

    /// Drops a track's sessions and cache; waiting readers fail
    func retire(_ id: Int) {
        guard let track = tracks.removeValue(forKey: id) else { return }
        track.initDeadline?.cancel()
        for fetcher in track.fetchers.values { fetcher.task?.cancel() }
        track.fetchers = [:]
        let waiters = track.waiters
        track.waiters = [:]
        for waiter in waiters.values { waiter.resume(throwing: CancellationError()) }
    }

    /// Only for `track` itself: a later restart of the same ID has a deadline of its own
    private func initTimedOut(_ track: Track) {
        guard tracks[track.id] === track, track.layout == nil, track.failure == nil else { return }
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
            // Answers the start once; after that it only watches for the listener dying
            let started = OSAllocatedUnfairLock(initialState: false)
            let firstAnswer = { started.withLock { done in defer { done = true }; return !done } }
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                switch state {
                case .ready:
                    if firstAnswer() { continuation.resume(returning: listener?.port?.rawValue ?? 0) }
                case .waiting(let error), .failed(let error):
                    // A loopback listener that can't start now won't; the next `load` starts a fresh one
                    listener?.cancel()
                    if firstAnswer() { continuation.resume(throwing: error) }
                case .cancelled:
                    if firstAnswer() {
                        continuation.resume(throwing: CancellationError())
                    } else if let listener {
                        Task { await self?.listenerEnded(listener) }
                    }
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

    /// A listener that died (iOS can reclaim a suspended app's socket) is forgotten, so the next `load` opens a new one
    private func listenerEnded(_ ended: NWListener) {
        guard listener === ended else { return }
        SwiftyTubeLog.notice("SABR proxy stopped listening; the next track starts a new listener")
        listener = nil
        port = nil
        listening = nil
    }

    /// Closes the listening socket, as iOS may while the app is suspended
    func closeListener() {
        listener?.cancel()
    }
}
