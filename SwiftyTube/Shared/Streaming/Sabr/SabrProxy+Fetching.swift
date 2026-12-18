//
//  SabrProxy+Fetching.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation

extension SabrProxy {
    // MARK: - Fetchers

    /// Starts a SABR session aimed at `targetByte`; `attempt` steps the start time back after a miss
    @discardableResult
    func startFetcher(_ track: Track, targetByte: Int64, attempt: Int) -> Fetcher {
        let running = track.fetchers.values
        if running.count >= settings.maxFetchers, let oldest = running.min(by: { $0.lastUsed < $1.lastUsed }) {
            oldest.task?.cancel()
            drop(oldest.id, from: track, failure: nil)
        }
        let (startMs, expectedStart) = plan(track, targetByte: targetByte, attempt: attempt)
        let id = nextFetcherId
        nextFetcherId += 1
        let fetcher = Fetcher(id: id, targetByte: targetByte, expectedStart: expectedStart)
        track.fetchers[id] = fetcher
        let stream = SabrAudioStream(
            bootstrap: track.bootstrap,
            startTimeMs: startMs,
            session: session,
            maxRequestsWithoutProgress: settings.maxRequestsWithoutProgress,
            latePoToken: track.latePoToken,
            sleep: settings.sleep
        )
        let trackId = track.id
        SwiftyTubeLog.debug("SABR proxy: fetching from \(startMs)ms for byte \(targetByte) (attempt \(attempt))")
        fetcher.task = Task { [weak self] in
            do {
                try await stream.run { chunk in
                    guard let self else { throw CancellationError() }
                    try await self.store(chunk, trackId: trackId, fetcherId: id)
                }
                await self?.fetcherEnded(trackId: trackId, fetcherId: id, failure: nil)
            } catch {
                await self?.fetcherEnded(trackId: trackId, fetcherId: id, failure: error)
            }
        }
        return fetcher
    }

    /// Media time to ask for, and the byte its first segment should start at
    private func plan(_ track: Track, targetByte: Int64, attempt: Int) -> (startMs: Int64, expectedStart: Int64) {
        guard let layout = track.layout, targetByte >= layout.initLength else { return (0, 0) }
        let lastMs = max(0, track.bootstrap.durationMs - 1)
        if let index = layout.index, let position = index.entryIndex(containing: targetByte) {
            let entry = index.entries[max(0, position - attempt)]
            return (min(entry.startMs, lastMs), entry.byteStart)
        }
        // No index: estimate by bitrate, a little early, and skip the bytes before the target
        let media = max(1, layout.totalLength - layout.initLength)
        let fraction = Double(targetByte - layout.initLength) / Double(media)
        let estimate = Double(track.bootstrap.durationMs) * fraction - Double(attempt + 1) * 5000
        // Clamped as a Double: a duration near `Int64.max` would not convert back
        return (estimate.isFinite && estimate < Double(lastMs) ? Int64(max(0, estimate)) : lastMs, targetByte)
    }

    /// Takes one chunk from a fetcher; holds the fetcher while it is far ahead of its readers
    private func store(_ chunk: SabrChunk, trackId: Int, fetcherId: Int) async throws {
        guard let track = tracks[trackId], let fetcher = track.fetchers[fetcherId] else { throw CancellationError() }
        if chunk.isInitialization {
            if track.layout == nil {
                try establishLayout(track, initData: chunk.data)
            } else if Int64(chunk.data.count) != track.layout?.initLength {
                SwiftyTubeLog.notice("SABR proxy: init segment changed size (\(chunk.data.count) bytes)")
            }
            notifyChange(track)
            return
        }
        guard let layout = track.layout else { throw SabrError("SABR media arrived before the init segment") }
        let start = placement(of: chunk, in: layout)
        // Compared without adding to `start`, which the server chose
        guard start >= layout.initLength, Int64(chunk.data.count) <= layout.totalLength - start else {
            throw SabrError("SABR segment \(chunk.sequenceNumber ?? -1) lies outside the file")
        }
        track.cache.insert(chunk.data, at: start)
        if fetcher.firstByte == nil { fetcher.firstByte = start }
        fetcher.frontier = start + Int64(chunk.data.count)
        notifyChange(track)
        while tracks[trackId] === track, track.fetchers[fetcherId] === fetcher,
              let frontier = fetcher.frontier, frontier - fetcher.demand > settings.readaheadBytes {
            try await waitForChange(track)
        }
    }

    /// The chunk's byte offset; segments without one fall back to the index entry of their sequence number
    private func placement(of chunk: SabrChunk, in layout: Layout) -> Int64 {
        if chunk.startRange > 0 { return chunk.startRange }
        guard let sequence = chunk.sequenceNumber, let entries = layout.index?.entries,
              sequence >= 1, sequence <= entries.count else { return chunk.startRange }
        return entries[sequence - 1].byteStart
    }

    private func establishLayout(_ track: Track, initData: Data) throws {
        let index = SabrSegmentIndex.parse(initSegment: initData, container: track.bootstrap.audioFormat.container)
        guard let total = track.bootstrap.audioFormat.contentLength ?? index?.endByte, total > Int64(initData.count) else {
            throw SabrError("SABR audio has no known length")
        }
        track.layout = Layout(initData: initData, totalLength: total, index: index)
        track.initDeadline?.cancel()
        track.initDeadline = nil
        let first = index?.entries.first?.byteStart
        SwiftyTubeLog.debug(
            "SABR proxy: init \(initData.count) bytes, index \(index?.entries.count ?? 0) entries from byte \(first ?? -1), length \(total)"
        )
        if index == nil {
            SwiftyTubeLog.notice("SABR proxy: no segment index in the init segment; seeking by estimate")
        } else if let first, first != Int64(initData.count) {
            SwiftyTubeLog.notice("SABR proxy: index starts at byte \(first) but the init segment ends at \(initData.count)")
        }
    }

    private func fetcherEnded(trackId: Int, fetcherId: Int, failure: Error?) {
        guard let track = tracks[trackId], track.fetchers[fetcherId] != nil else { return }
        if let failure, !(failure is CancellationError) {
            SwiftyTubeLog.notice("SABR proxy: fetcher stopped: \(failure.localizedDescription)")
        }
        if track.layout == nil, track.failure == nil {
            track.failure = failure ?? SabrError("SABR stream ended before its init segment")
        }
        drop(fetcherId, from: track, failure: failure)
        notifyChange(track)
    }

    private func drop(_ fetcherId: Int, from track: Track, failure: Error?) {
        track.fetchers.removeValue(forKey: fetcherId)
        for (id, var reader) in track.readers where reader.fetcherId == fetcherId {
            reader.fetcherId = nil
            reader.lastFailure = failure ?? reader.lastFailure
            track.readers[id] = reader
        }
    }

    // MARK: - Readers

    func addReader(trackId: Int) -> Int? {
        guard let track = revive(trackId) else { return nil }
        let id = track.nextReaderId
        track.nextReaderId += 1
        track.readers[id] = Reader()
        return id
    }

    func removeReader(trackId: Int, readerId: Int) {
        guard let track = tracks[trackId] else { return }
        track.readers.removeValue(forKey: readerId)
        track.lastAccess = .now
    }

    /// The headers a request for track `id` needs, waiting for its init segment if it was restarted
    func describe(trackId: Int) async throws -> (totalLength: Int64, mimeType: String)? {
        while let track = revive(trackId) {
            if let layout = track.layout {
                let mime = track.bootstrap.audioFormat.mimeType.split(separator: ";").first.map(String.init) ?? "audio/webm"
                return (layout.totalLength, mime)
            }
            if let failure = track.failure {
                retire(trackId)
                throw failure
            }
            try await waitForChange(track)
        }
        return nil
    }

    /// Up to `limit` bytes at `position`, waiting for a fetcher to bring them
    func read(trackId: Int, readerId: Int, at position: Int64, limit: Int) async throws -> Data {
        while true {
            guard let track = tracks[trackId], track.readers[readerId] != nil else { throw CancellationError() }
            track.lastAccess = .now
            guard let layout = track.layout else {
                if let failure = track.failure { throw failure }
                try await waitForChange(track)
                continue
            }
            if position < layout.initLength {
                let end = Int(min(layout.initLength, position + Int64(limit)))
                return layout.initData.subdata(in: layout.initData.startIndex + Int(position) ..< layout.initData.startIndex + end)
            }
            if let data = track.cache.read(at: position, max: limit) {
                advance(track, readerId: readerId, to: position + Int64(data.count))
                return data
            }
            try await ensureFetcher(track, readerId: readerId, position: position)
            try await waitForChange(track)
        }
    }

    private func advance(_ track: Track, readerId: Int, to position: Int64) {
        guard var reader = track.readers[readerId] else { return }
        reader.position = position
        reader.attempts = 0
        reader.lastFailure = nil
        track.readers[readerId] = reader
        if let id = reader.fetcherId, let fetcher = track.fetchers[id], position > fetcher.demand {
            fetcher.demand = position
            notifyChange(track)
        }
    }

    /// Makes sure some fetcher will bring `position`, starting one if none will
    private func ensureFetcher(_ track: Track, readerId: Int, position: Int64) async throws {
        guard var reader = track.readers[readerId] else { throw CancellationError() }
        if reader.position != position {
            reader.position = position
            reader.attempts = 0
        }
        if let fetcher = track.fetchers.values.first(where: { Self.serves($0, position, window: settings.fetchWindowBytes) }) {
            fetcher.lastUsed = .now
            if fetcher.demand < position {
                fetcher.demand = position
                notifyChange(track)
            }
            reader.fetcherId = fetcher.id
            track.readers[readerId] = reader
            return
        }
        guard reader.attempts < settings.maxAttempts else {
            track.readers[readerId] = reader
            throw reader.lastFailure.map(SabrStreamSession.sanitized) ?? SabrError("SABR could not reach byte \(position)")
        }
        let fetcher = startFetcher(track, targetByte: position, attempt: reader.attempts)
        reader.attempts += 1
        reader.fetcherId = fetcher.id
        track.readers[readerId] = reader
    }

    /// A running fetcher brings `position` soon if the byte lies just past its progress; the window ends at `Int64.max`,
    /// since a server-given length can reach it
    static func serves(_ fetcher: Fetcher, _ position: Int64, window: Int64) -> Bool {
        if let first = fetcher.firstByte, let frontier = fetcher.frontier {
            return first <= position && frontier <= position && position <= frontier.saturatingAdd(window)
        }
        return fetcher.expectedStart <= position && position <= fetcher.targetByte.saturatingAdd(window)
    }
}

extension Int64 {
    /// The sum, held at the bounds instead of overflowing
    func saturatingAdd(_ other: Int64) -> Int64 {
        let (sum, overflow) = addingReportingOverflow(other)
        guard overflow else { return sum }
        return other > 0 ? .max : .min
    }
}

extension SabrSegmentIndex {
    /// Index of the entry holding `byte`, or nil before the first one
    func entryIndex(containing byte: Int64) -> Int? {
        var low = 0
        var high = entries.count
        while low < high {
            let mid = (low + high) / 2
            if entries[mid].byteStart <= byte { low = mid + 1 } else { high = mid }
        }
        return low == 0 ? nil : low - 1
    }
}
