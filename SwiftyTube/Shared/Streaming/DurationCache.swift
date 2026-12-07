//
//  DurationCache.swift
//  SwiftyTube
//
//  Created by 686udjie on 03/10/2026.
//

import Foundation

public extension Notification.Name {
    /// Posted on the main queue whenever a duration is stored.
    static let durationDidUpdate = Notification.Name("SwiftyTubeDurationDidUpdate")
}

/// Thread-safe video durations with in-flight marking. Optionally kept on
/// disk (`persist(to:)`), since a video's length never changes and every
/// lookup it saves is a `/player` request.
public enum DurationCache: Sendable {
    // All guarded by `lock`.
    private nonisolated(unsafe) static var cache: [String: Int] = [:]
    /// Ids in the order they were first stored, oldest first, for trimming.
    private nonisolated(unsafe) static var order: [String] = []
    private nonisolated(unsafe) static var pending: Set<String> = []
    private nonisolated(unsafe) static var storeURL: URL?
    private nonisolated(unsafe) static var saveScheduled = false
    private static let lock = NSLock()

    /// Most durations kept on disk; the oldest go first.
    public static let maxStoredEntries = 5_000
    /// Delay between a change and the write that saves it, so a screenful
    /// of new durations costs one write.
    static let saveDelay: TimeInterval = 2

    private struct Entry: Codable {
        let id: String
        let seconds: Int
    }

    public static func isPending(_ videoId: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return pending.contains(videoId)
    }

    public static func get(_ videoId: String) -> Int? {
        lock.lock(); defer { lock.unlock() }
        return cache[videoId]
    }

    public static func set(_ videoId: String, _ duration: Int) {
        lock.lock()
        if cache.updateValue(duration, forKey: videoId) == nil {
            order.append(videoId)
        }
        pending.remove(videoId)
        let scheduleSave = storeURL != nil && !saveScheduled
        if scheduleSave { saveScheduled = true }
        lock.unlock()
        if scheduleSave {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + saveDelay) { save() }
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: .durationDidUpdate,
                object: nil,
                userInfo: ["videoId": videoId]
            )
        }
    }

    public static func markPending(_ videoId: String) {
        lock.lock(); defer { lock.unlock() }
        pending.insert(videoId)
    }

    public static func clearPending(_ videoId: String) {
        lock.lock(); defer { lock.unlock() }
        pending.remove(videoId)
    }

    // MARK: - Disk

    /// Loads durations saved at `url` and saves new ones there from now on
    /// (a JSON file; a cache folder suits it). Call once at launch, before
    /// the first lookups. A missing or unreadable file starts empty.
    public static func persist(to url: URL) {
        let stored = (try? Data(contentsOf: url))
            .flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
        lock.lock()
        var loaded: [String] = []
        for entry in stored where entry.seconds > 0 && cache[entry.id] == nil {
            cache[entry.id] = entry.seconds
            loaded.append(entry.id)
        }
        order = loaded + order
        storeURL = url
        lock.unlock()
        SwiftyTubeLog.debug("DurationCache loaded \(loaded.count) durations from disk")
    }

    /// Writes the durations to the `persist(to:)` file now.
    static func save() {
        lock.lock()
        saveScheduled = false
        guard let url = storeURL else {
            lock.unlock()
            return
        }
        if order.count > maxStoredEntries {
            let dropped = order.prefix(order.count - maxStoredEntries)
            for id in dropped { cache.removeValue(forKey: id) }
            order.removeFirst(dropped.count)
        }
        let entries = order.compactMap { id in cache[id].map { Entry(id: id, seconds: $0) } }
        lock.unlock()
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            try encoder.encode(entries).write(to: url, options: .atomic)
        } catch {
            SwiftyTubeLog.error("DurationCache save failed: \(error.localizedDescription)")
        }
    }

    /// Stops saving to disk (tests).
    static func stopPersisting() {
        lock.lock(); defer { lock.unlock() }
        storeURL = nil
    }
}
