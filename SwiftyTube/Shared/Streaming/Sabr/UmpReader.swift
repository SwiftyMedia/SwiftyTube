//
//  UmpReader.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation

struct UmpPart: Equatable {
    let type: Int
    let data: [UInt8]
}

/// Incremental reader for YouTube's UMP framing: parts and their varint headers may split across chunks
final class UmpReader {
    static let defaultMaxPartSize = 8 * 1024 * 1024
    private static let maxRetainedBufferSize = 128 * 1024
    private static let maxHeaderBytes = 10
    private static let maxPendingBytes = 16 * 1024 * 1024

    private let maxPartSize: Int
    private let maxPartSizeForType: (Int) -> Int
    /// Bytes of an unfinished header or part; the live ones are `pending[start...]`
    private var pending: [UInt8] = []
    private var start = 0
    private var streamingPartType = -1
    private var streamingRemainingBytes = 0

    init(maxPartSize: Int = UmpReader.defaultMaxPartSize, maxPartSizeForType: ((Int) -> Int)? = nil) {
        self.maxPartSize = maxPartSize
        self.maxPartSizeForType = maxPartSizeForType ?? { _ in maxPartSize }
    }

    private var pendingSize: Int { pending.count - start }

    func reset() {
        if pending.capacity > Self.maxRetainedBufferSize {
            pending = []
        } else {
            pending.removeAll(keepingCapacity: true)
        }
        start = 0
        streamingPartType = -1
        streamingRemainingBytes = 0
    }

    /// Every part completed by `chunk`, copied out
    func feed(_ chunk: [UInt8]) throws -> [UmpPart] {
        var parts: [UmpPart] = []
        try feed(chunk) { type, data, from, to in
            parts.append(UmpPart(type: type, data: Array(data[from ..< to])))
            return true
        }
        return parts
    }

    /// A streamed part's progress: its start (type, size), a piece of its payload as `data[from..<to]`, its end
    enum StreamEvent {
        case start(type: Int, size: Int)
        case chunk(data: [UInt8], from: Int, to: Int)
        case end
    }

    /// Calls `onPart` with each complete part as `data[from..<to]`; return false to stop
    func feed(_ chunk: [UInt8], onPart: (Int, [UInt8], Int, Int) throws -> Bool) throws {
        try feedStreaming(chunk, streamPartType: -1, onStream: { _ in true }, onPart: onPart)
    }

    /// Like `feed`, but parts of `streamPartType` pass through `onStream` in pieces instead of being buffered whole
    func feedStreaming(
        _ chunk: [UInt8],
        streamPartType: Int,
        onStream: (StreamEvent) throws -> Bool,
        onPart: (Int, [UInt8], Int, Int) throws -> Bool
    ) throws {
        var chunkPos = 0
        let chunkEnd = chunk.count

        while true {
            // Drain a streamed part, from buffered bytes first, then straight from the chunk
            if streamingPartType >= 0 {
                if streamingRemainingBytes == 0 {
                    streamingPartType = -1
                    if try !onStream(.end) { return }
                    continue
                }
                let fromPending = pendingSize > 0
                let source = fromPending ? pending : chunk
                let payloadStart = fromPending ? start : chunkPos
                let available = fromPending ? pendingSize : chunkEnd - chunkPos
                if available == 0 { return }
                let take = min(streamingRemainingBytes, available)
                streamingRemainingBytes -= take
                let keepGoing = try onStream(.chunk(data: source, from: payloadStart, to: payloadStart + take))
                if fromPending { consume(to: start + take) } else { chunkPos += take }
                if !keepGoing { return }
                if streamingRemainingBytes == 0 {
                    streamingPartType = -1
                    if try !onStream(.end) { return }
                }
                continue
            }

            if pendingSize == 0 {
                if chunkPos >= chunkEnd { return }
                guard let type = try Self.readVarint(chunk, chunkPos, chunkEnd),
                      let size = try Self.readVarint(chunk, type.next, chunkEnd) else {
                    try append(chunk, chunkPos, chunkEnd - chunkPos)
                    return
                }
                try validatePartSize(type.value, size.value)
                if type.value == streamPartType {
                    chunkPos = size.next
                    if try !beginStreaming(type.value, size.value, onStream) { return }
                    continue
                }
                let partEnd = size.next + size.value
                if partEnd <= chunkEnd {
                    chunkPos = partEnd
                    if try !onPart(type.value, chunk, size.next, partEnd) { return }
                    continue
                }
                try append(chunk, chunkPos, chunkEnd - chunkPos)
                return
            }

            // A header or part started in an earlier chunk: complete it from this one
            guard let type = try Self.readVarint(pending, start, pending.count),
                  let size = try Self.readVarint(pending, type.next, pending.count) else {
                if chunkPos >= chunkEnd { return }
                let copy = min(Self.maxHeaderBytes - min(pendingSize, Self.maxHeaderBytes - 1), chunkEnd - chunkPos)
                try append(chunk, chunkPos, copy)
                chunkPos += copy
                continue
            }
            try validatePartSize(type.value, size.value)
            if type.value == streamPartType {
                consume(to: size.next)
                if try !beginStreaming(type.value, size.value, onStream) { return }
                continue
            }
            let partEnd = size.next + size.value
            if partEnd <= pending.count {
                let keepGoing = try onPart(type.value, pending, size.next, partEnd)
                consume(to: partEnd)
                if !keepGoing { return }
                continue
            }
            if chunkPos >= chunkEnd { return }
            let copy = min(partEnd - pending.count, chunkEnd - chunkPos)
            try append(chunk, chunkPos, copy)
            chunkPos += copy
        }
    }

    /// Throws when the response ended inside a part
    func finish() throws {
        let remaining = pendingSize + streamingRemainingBytes
        if remaining > 0 || streamingPartType >= 0 {
            throw SabrError("Truncated UMP response (\(remaining) bytes remain)")
        }
    }

    private func beginStreaming(_ type: Int, _ size: Int, _ onStream: (StreamEvent) throws -> Bool) throws -> Bool {
        streamingPartType = type
        streamingRemainingBytes = size
        if try !onStream(.start(type: type, size: size)) { return false }
        if size == 0 {
            streamingPartType = -1
            return try onStream(.end)
        }
        return true
    }

    private func validatePartSize(_ type: Int, _ size: Int) throws {
        if size > min(maxPartSize, maxPartSizeForType(type)) {
            throw SabrError("UMP part is too large: \(size) bytes")
        }
    }

    private func consume(to index: Int) {
        start = index
        if start >= pending.count {
            pending.removeAll(keepingCapacity: pending.capacity <= Self.maxRetainedBufferSize)
            start = 0
        }
    }

    private func append(_ source: [UInt8], _ offset: Int, _ count: Int) throws {
        guard count > 0 else { return }
        guard pendingSize + count <= Self.maxPendingBytes else {
            throw SabrError("Incomplete UMP part exceeded the pending byte limit")
        }
        if start > 0, start >= pending.count / 2 {
            pending.removeFirst(start)
            start = 0
        }
        pending.append(contentsOf: source[offset ..< offset + count])
    }

    /// UMP's own varint: the first byte's leading ones give the length; nil when incomplete
    static func readVarint(_ data: [UInt8], _ offset: Int, _ limit: Int) throws -> (value: Int, next: Int)? {
        guard offset < limit else { return nil }
        let first = Int(data[offset])
        let length = first < 0x80 ? 1 : first < 0xC0 ? 2 : first < 0xE0 ? 3 : first < 0xF0 ? 4 : 5
        guard limit - offset >= length else { return nil }
        func byte(_ index: Int) -> Int { Int(data[offset + index]) }
        let value: Int
        switch length {
        case 1: value = first
        case 2: value = (first & 0x3F) + 64 * byte(1)
        case 3: value = (first & 0x1F) + 32 * (byte(1) + 256 * byte(2))
        case 4: value = (first & 0x0F) + 16 * (byte(1) + 256 * (byte(2) + 256 * byte(3)))
        default: value = byte(1) + 256 * (byte(2) + 256 * (byte(3) + 256 * byte(4)))
        }
        guard value <= Int(Int32.max) else { throw SabrError("UMP varint exceeds Int32") }
        return (value, offset + length)
    }
}
