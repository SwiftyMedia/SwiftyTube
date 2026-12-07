//
//  PlayerJsFetcher.swift
//  SwiftyTube
//
//  Created by 686udjie on 03/10/2026.
//

import Foundation

/// player.js on disk, with the current player hash re-checked every 6 h.
/// The ~3 MB player itself is downloaded only when that hash changes, and
/// concurrent callers share one check and one download.
public actor PlayerJsFetcher {
    public static let shared = PlayerJsFetcher()

    private let cacheLifetime: TimeInterval = 6 * 60 * 60
    private let cacheDirectory: URL?
    private let session: URLSession
    private let configStore: PlayerConfigStore
    private var stsMemo: (hash: String, sts: Int)?
    /// The current player kept in memory, so each cipher resolve does not
    /// re-read and re-decode ~3 MB from disk.
    private var memoryPlayer: (hash: String, js: String)?
    /// The hash check (and download, if the hash changed) in progress.
    private var refresh: Task<(hash: String, js: String), Error>?

    public init(
        cacheDirectory: URL? = nil,
        session: URLSession = .shared,
        configStore: PlayerConfigStore = .shared
    ) {
        self.cacheDirectory = cacheDirectory ?? Self.defaultCacheDirectory()
        self.session = session
        self.configStore = configStore
    }

    public static func defaultCacheDirectory() -> URL? {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        return documents?.appendingPathComponent("Player", isDirectory: true)
    }

    // Returns the current player hash.
    public func getPlayerHash() async throws -> String {
        try ensureCacheDir()
        if let cached = try? loadCachedHash() {
            return cached
        }
        return try await refreshPlayer().hash
    }

    // Returns the current player.js content, fetching if needed.
    public func getPlayerJs() async throws -> String {
        try ensureCacheDir()
        if let cached = try loadCachedPlayerJs() {
            return cached
        }
        return try await refreshPlayer().js
    }

    /// Current hash and player.js together, so they never come from two
    /// different players across a rotation.
    public func getPlayer() async throws -> (hash: String, js: String) {
        try ensureCacheDir()
        if let info = try? loadHashInfo(), let js = try loadCachedPlayerJs() {
            return (info.hash, js)
        }
        return try await refreshPlayer()
    }

    /// The cached player if it is still fresh. Never touches the network.
    public func cachedPlayer() -> (hash: String, js: String)? {
        guard let info = try? loadHashInfo(), let js = try? loadCachedPlayerJs() else { return nil }
        return (info.hash, js)
    }

    // Returns the signature timestamp from the current player.js,
    // falling back to the player config's sts when extraction fails.
    // Memoised per hash: the scan covers ~3 MB of source.
    public func getSignatureTimestamp() async throws -> Int {
        let player = try await getPlayer()
        if let memo = stsMemo, memo.hash == player.hash {
            return memo.sts
        }
        if let timestamp = try? Self.extractSignatureTimestamp(from: player.js) {
            stsMemo = (player.hash, timestamp)
            return timestamp
        }
        let hash = player.hash
        if let config = await configStore.config(for: hash), let sts = config.sts {
            SwiftyTubeLog.debug("signatureTimestamp from config: \(sts)")
            return sts
        }
        throw CipherError.signatureTimestampNotFound
    }

    // MARK: - Fetch Pipeline

    /// Checks the current hash, sharing one check between concurrent callers.
    private func refreshPlayer() async throws -> (hash: String, js: String) {
        if let refresh {
            return try await refresh.value
        }
        let task = Task { try await fetchCurrentPlayer() }
        refresh = task
        defer { refresh = nil }
        return try await task.value
    }

    /// Fetches the current hash and downloads player.js only when that
    /// player is not on disk already. Players change every few days, so most
    /// checks cost one small request instead of a ~3 MB download.
    private func fetchCurrentPlayer() async throws -> (hash: String, js: String) {
        try ensureCacheDir()
        let hash = try await fetchPlayerHash()
        if let js = storedPlayerJs(hash: hash) {
            memoryPlayer = (hash, js)
            try saveHashInfo(hash)
            SwiftyTubeLog.debug("player.js unchanged (hash=\(hash)), keeping the cached copy")
            return (hash, js)
        }
        let js = try await downloadPlayerJs(hash: hash)
        try saveCache(hash: hash, js: js)
        return (hash, js)
    }

    private func fetchPlayerHash() async throws -> String {
        let url = URL(string: "https://www.youtube.com/iframe_api")!
        let (data, _) = try await HttpClient.validatedData(for: URLRequest(url: url), session: session)
        guard let text = String(data: data, encoding: .utf8) else {
            throw CipherError.invalidResponse("iframe_api not UTF-8")
        }
        let nsText = text as NSString
        guard let pattern = try? NSRegularExpression(pattern: #"\\?/s\\?/player\\?/([\w-]+)\\?/"#, options: []) else {
            throw CipherError.hashNotFound
        }
        guard let match = pattern.firstMatch(in: text, range: NSRange(location: 0, length: nsText.length)) else {
            throw CipherError.hashNotFound
        }
        return nsText.substring(with: match.range(at: 1))
    }

    // Downloads player.js for a given hash.
    private func downloadPlayerJs(hash: String) async throws -> String {
        let url = URL(string: "https://www.youtube.com/s/player/\(hash)/player_ias.vflset/en_GB/base.js")!
        // Validated: an error page must never be cached as the player.
        let (data, _) = try await HttpClient.validatedData(for: URLRequest(url: url), session: session)
        guard let js = String(data: data, encoding: .utf8) else {
            throw CipherError.invalidResponse("player.js not UTF-8")
        }
        return js
    }

    // MARK: - Cache

    private func ensureCacheDir() throws {
        guard let dir = cacheDirectory else { throw CipherError.cacheUnavailable }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    private func cachePath(hash: String) -> URL? {
        cacheDirectory?.appendingPathComponent("player_\(hash).js")
    }

    private var hashInfoPath: URL? {
        cacheDirectory?.appendingPathComponent("current_hash.txt")
    }

    private func loadCachedHash() throws -> String? {
        guard let info = try? loadHashInfo() else { return nil }
        return info.hash
    }

    private func loadHashInfo() throws -> (hash: String, timestamp: TimeInterval)? {
        guard let infoPath = hashInfoPath,
              let infoData = try? Data(contentsOf: infoPath),
              let info = String(data: infoData, encoding: .utf8) else {
            return nil
        }
        let lines = info.split(separator: "\n", maxSplits: 1)
        guard lines.count == 2,
              let timestamp = TimeInterval(lines[1]) else {
            return nil
        }
        return (String(lines[0]), timestamp)
    }

    private func loadCachedPlayerJs() throws -> String? {
        guard let info = try? loadHashInfo() else { return nil }
        // Check TTL.
        guard Date().timeIntervalSince1970 - info.timestamp < cacheLifetime else {
            return nil
        }
        if let memoryPlayer, memoryPlayer.hash == info.hash {
            return memoryPlayer.js
        }
        guard let js = storedPlayerJs(hash: info.hash) else { return nil }
        SwiftyTubeLog.debug("Using cached player.js (hash=\(info.hash))")
        memoryPlayer = (info.hash, js)
        return js
    }

    /// player.js for `hash` from memory or disk, whatever the hash check's age.
    private func storedPlayerJs(hash: String) -> String? {
        if let memoryPlayer, memoryPlayer.hash == hash {
            return memoryPlayer.js
        }
        guard let jsPath = cachePath(hash: hash) else { return nil }
        return try? String(contentsOf: jsPath, encoding: .utf8)
    }

    private func saveCache(hash: String, js: String) throws {
        memoryPlayer = (hash, js)
        // Save JS file.
        if let jsPath = cachePath(hash: hash) {
            try js.write(to: jsPath, atomically: true, encoding: .utf8)
        }
        // Remove stale player JS files so the cache dir only holds the current player.
        if let dir = cacheDirectory {
            let currentName = "player_\(hash).js"
            let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            for url in files where url.lastPathComponent.hasPrefix("player_") && url.lastPathComponent != currentName {
                try? FileManager.default.removeItem(at: url)
            }
        }
        try saveHashInfo(hash)
        SwiftyTubeLog.debug("Cached player.js (hash=\(hash))")
    }

    /// Records `hash` as current, checked now.
    private func saveHashInfo(_ hash: String) throws {
        let info = "\(hash)\n\(Date().timeIntervalSince1970)"
        if let infoPath = hashInfoPath {
            try info.write(to: infoPath, atomically: true, encoding: .utf8)
        }
    }

    // MARK: - Signature Timestamp Extraction

    static func extractSignatureTimestamp(from js: String) throws -> Int {
        let nsJs = js as NSString
        guard let pattern = try? NSRegularExpression(pattern: #"signatureTimestamp["':\s]+(\d+)"#, options: []) else {
            throw CipherError.signatureTimestampNotFound
        }
        guard let match = pattern.firstMatch(in: js, range: NSRange(location: 0, length: nsJs.length)) else {
            throw CipherError.signatureTimestampNotFound
        }
        let value = nsJs.substring(with: match.range(at: 1))
        return Int(value) ?? 0
    }
}
