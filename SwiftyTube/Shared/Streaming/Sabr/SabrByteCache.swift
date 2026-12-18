//
//  SabrByteCache.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation

/// Media segments by their byte offset in the file, least recently used out first
struct SabrByteCache {
    private struct Piece {
        let data: Data
        var lastUsed: UInt64
    }

    let limit: Int
    private var starts: [Int64] = []
    private var pieces: [Int64: Piece] = [:]
    private(set) var byteCount = 0
    private var tick: UInt64 = 0

    init(limit: Int) {
        self.limit = limit
    }

    mutating func insert(_ data: Data, at start: Int64) {
        guard !data.isEmpty else { return }
        tick += 1
        if let existing = pieces[start] {
            if existing.data.count >= data.count {
                pieces[start]?.lastUsed = tick
                return
            }
            byteCount -= existing.data.count
        } else {
            starts.insert(start, at: insertionIndex(for: start))
        }
        pieces[start] = Piece(data: data, lastUsed: tick)
        byteCount += data.count
        evict(keeping: start)
    }

    /// Up to `max` bytes from `position` within one piece, or nil when not cached
    mutating func read(at position: Int64, max: Int) -> Data? {
        let index = insertionIndex(for: position + 1) - 1
        guard index >= 0, let piece = pieces[starts[index]] else { return nil }
        let start = starts[index]
        let offset = Int(position - start)
        guard offset < piece.data.count else { return nil }
        tick += 1
        pieces[start]?.lastUsed = tick
        let base = piece.data.startIndex
        return piece.data.subdata(in: base + offset ..< base + min(piece.data.count, offset + max))
    }

    /// First index whose start is not below `value`
    private func insertionIndex(for value: Int64) -> Int {
        var low = 0
        var high = starts.count
        while low < high {
            let mid = (low + high) / 2
            if starts[mid] < value { low = mid + 1 } else { high = mid }
        }
        return low
    }

    private mutating func evict(keeping kept: Int64) {
        while byteCount > limit {
            guard let oldest = pieces.filter({ $0.key != kept }).min(by: { $0.value.lastUsed < $1.value.lastUsed })?.key,
                  let removed = pieces.removeValue(forKey: oldest) else { return }
            byteCount -= removed.data.count
            starts.remove(at: insertionIndex(for: oldest))
        }
    }
}
