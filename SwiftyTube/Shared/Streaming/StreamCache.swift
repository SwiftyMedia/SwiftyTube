//
//  StreamCache.swift
//  SwiftyTube
//
//  Created by 686udjie on 03/10/2026.
//

import Foundation

/// Stream URLs with TTL expiry.
public actor StreamCache {
    public static let shared = StreamCache()

    private var cache: [String: Entry] = [:]

    private struct Entry {
        let result: PlaybackResult
        let expiresAt: Date
        /// Got with the TV sign-in, so it belongs to that account
        var signedInTV = false
    }

    /// Bumped whenever the TV sign-in's streams are dropped
    private(set) var signedInGeneration = 0

    public init() {}

    public func get(videoId: String) -> PlaybackResult? {
        guard let entry = cache[videoId], entry.expiresAt > Date() else {
            cache.removeValue(forKey: videoId)
            return nil
        }
        return entry.result
    }

    public func getExpired(videoId: String) -> PlaybackResult? {
        cache[videoId]?.result
    }

    public func set(videoId: String, result: PlaybackResult) {
        store(videoId: videoId, result: result, signedInTV: false)
    }

    /// Caches a TV sign-in stream, unless the sign-in's streams were dropped since `generation`
    func setSignedIn(videoId: String, result: PlaybackResult, since generation: Int) {
        guard generation == signedInGeneration else { return }
        store(videoId: videoId, result: result, signedInTV: true)
    }

    func isSignedInTV(videoId: String) -> Bool {
        cache[videoId]?.signedInTV == true
    }

    /// Drops every stream got with the TV sign-in; call when it signs in, out or changes account
    public func removeSignedInStreams() {
        signedInGeneration += 1
        cache = cache.filter { !$0.value.signedInTV }
    }

    private func store(videoId: String, result: PlaybackResult, signedInTV: Bool) {
        let reported = max(result.expiresInSeconds, 0)
        let ttl = reported > 60 ? max(reported - 60, 60) : 5 * 60
        cache[videoId] = Entry(result: result, expiresAt: Date().addingTimeInterval(TimeInterval(ttl)), signedInTV: signedInTV)
        SwiftyTubeLog.debug("Cached videoId=\(videoId) expires in \(ttl)s")
    }

    public func remove(videoId: String) {
        cache.removeValue(forKey: videoId)
    }

    public func clear() {
        cache.removeAll()
    }
}
