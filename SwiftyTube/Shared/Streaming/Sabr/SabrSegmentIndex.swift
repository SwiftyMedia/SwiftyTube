//
//  SabrSegmentIndex.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation

/// Byte offset to media time table from the format's own index: `sidx` in MP4, `Cues` in WebM.
/// YouTube puts the index right after the init data, and SABR's init segment carries both
struct SabrSegmentIndex: Sendable, Equatable {
    struct Entry: Sendable, Equatable {
        let byteStart: Int64
        let startMs: Int64
    }

    /// Sorted by `byteStart`
    let entries: [Entry]
    /// End of the last indexed byte; known for `sidx`, which lists every size
    let endByte: Int64?

    /// The entry holding `byte`, or nil before the first one
    func entry(containing byte: Int64) -> Entry? {
        var low = 0
        var high = entries.count - 1
        var found: Entry?
        while low <= high {
            let mid = (low + high) / 2
            if entries[mid].byteStart <= byte {
                found = entries[mid]
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return found
    }

    static func parse(initSegment: Data, container: String) -> SabrSegmentIndex? {
        let bytes = [UInt8](initSegment)
        return container == "mp4" ? parseSidx(bytes) : parseCues(bytes)
    }

    // MARK: - MP4

    /// Walks the top-level boxes to the first `sidx`
    static func parseSidx(_ bytes: [UInt8]) -> SabrSegmentIndex? {
        var reader = ByteReader(bytes)
        while reader.remaining >= 8 {
            let boxStart = reader.position
            guard var size = reader.uint(4), let type = reader.uint(4) else { return nil }
            if size == 1 {
                guard let large = reader.uint(8) else { return nil }
                size = large
            } else if size == 0 {
                size = UInt64(bytes.count - boxStart)
            }
            // Checked against what is left before converting, so a hostile size cannot overflow
            guard size >= UInt64(reader.position - boxStart), size <= UInt64(bytes.count - boxStart) else { return nil }
            let boxEnd = boxStart + Int(size)
            if type == 0x7369_6478 { // "sidx"
                var body = ByteReader(bytes, from: reader.position, to: boxEnd)
                return parseSidxBody(&body, boxEnd: boxEnd)
            }
            reader.position = boxEnd
        }
        return nil
    }

    private static func parseSidxBody(_ reader: inout ByteReader, boxEnd: Int) -> SabrSegmentIndex? {
        guard let version = reader.uint(1), reader.skip(3), reader.skip(4),
              let timescale = reader.uint(4), timescale > 0,
              let earliest = reader.uint(version == 0 ? 4 : 8),
              let firstOffset = reader.uint(version == 0 ? 4 : 8),
              reader.skip(2), let count = reader.uint(2),
              let first = Int64(exactly: firstOffset) else { return nil }
        var (offset, overflow) = Int64(boxEnd).addingReportingOverflow(first)
        guard !overflow else { return nil }
        var time = earliest
        var entries: [Entry] = []
        entries.reserveCapacity(Int(count))
        for _ in 0 ..< count {
            guard let reference = reader.uint(4), let duration = reader.uint(4), reader.skip(4),
                  let startMs = milliseconds(time, timescale: timescale) else { return nil }
            // A reference to another sidx: YouTube never nests them
            guard reference & 0x8000_0000 == 0 else { return nil }
            entries.append(Entry(byteStart: offset, startMs: startMs))
            (offset, overflow) = offset.addingReportingOverflow(Int64(reference & 0x7FFF_FFFF))
            guard !overflow else { return nil }
            let (next, timeOverflow) = time.addingReportingOverflow(duration)
            guard !timeOverflow else { return nil }
            time = next
        }
        return entries.isEmpty ? nil : SabrSegmentIndex(entries: entries, endByte: offset)
    }

    // MARK: - WebM

    private enum EBML {
        static let header: UInt64 = 0x1A45_DFA3
        static let segment: UInt64 = 0x1853_8067
        static let info: UInt64 = 0x1549_A966
        static let timecodeScale: UInt64 = 0x2A_D7B1
        static let cues: UInt64 = 0x1C53_BB6B
        static let cuePoint: UInt64 = 0xBB
        static let cueTime: UInt64 = 0xB3
        static let cueTrackPositions: UInt64 = 0xB7
        static let cueClusterPosition: UInt64 = 0xF1
        static let cluster: UInt64 = 0x1F43_B675
    }

    /// Reads `Info` and `Cues` from the Segment's children, stopping at the first Cluster
    static func parseCues(_ bytes: [UInt8]) -> SabrSegmentIndex? {
        var reader = ByteReader(bytes)
        guard let header = reader.element(), header.id == EBML.header, let headerSize = header.size,
              reader.skip(Int(clamping: headerSize)),
              let segment = reader.element(), segment.id == EBML.segment else { return nil }
        let segmentStart = Int64(reader.position)
        var timecodeScale: UInt64 = 1_000_000
        var cues: [(time: UInt64, position: UInt64)] = []
        while reader.remaining > 0, let element = reader.element() {
            if element.id == EBML.cluster { break }
            guard let size = element.size.map({ Int(clamping: $0) }), reader.remaining >= size else { break }
            var body = reader.sub(size)
            if element.id == EBML.info {
                while body.remaining > 0, let child = body.element(), let childSize = child.size.map({ Int(clamping: $0) }) {
                    if child.id == EBML.timecodeScale, let value = body.uint(childSize), value > 0 {
                        timecodeScale = value
                    } else if !body.skip(childSize) {
                        break
                    }
                }
            } else if element.id == EBML.cues {
                cues = readCuePoints(&body)
            }
            _ = reader.skip(size)
        }
        // TimecodeScale is nanoseconds per tick
        let entries = cues
            .compactMap { cue -> Entry? in
                let product = cue.time.multipliedFullWidth(by: timecodeScale)
                guard product.high < 1_000_000 else { return nil }
                let ms = UInt64(1_000_000).dividingFullWidth(product).quotient
                // A cue whose offset does not fit is skipped
                guard let position = Int64(exactly: cue.position) else { return nil }
                let (byteStart, overflow) = segmentStart.addingReportingOverflow(position)
                return overflow ? nil : Entry(byteStart: byteStart, startMs: Int64(clamping: ms))
            }
            .sorted { $0.byteStart < $1.byteStart }
        return entries.isEmpty ? nil : SabrSegmentIndex(entries: entries, endByte: nil)
    }

    /// `ticks / timescale` seconds in whole milliseconds; nil on overflow
    static func milliseconds(_ ticks: UInt64, timescale: UInt64) -> Int64? {
        guard timescale > 0 else { return nil }
        let (whole, overflow) = (ticks / timescale).multipliedReportingOverflow(by: 1000)
        let fraction = ticks % timescale * 1000 / timescale
        guard !overflow, whole <= UInt64(Int64.max) - fraction else { return nil }
        return Int64(whole + fraction)
    }

    private static func readCuePoints(_ cues: inout ByteReader) -> [(time: UInt64, position: UInt64)] {
        var points: [(time: UInt64, position: UInt64)] = []
        while cues.remaining > 0, let point = cues.element(), let pointSize = point.size.map({ Int(clamping: $0) }) {
            guard point.id == EBML.cuePoint, cues.remaining >= pointSize else {
                if !cues.skip(pointSize) { break }
                continue
            }
            var body = cues.sub(pointSize)
            _ = cues.skip(pointSize)
            var time: UInt64?
            var position: UInt64?
            while body.remaining > 0, let child = body.element(), let childSize = child.size.map({ Int(clamping: $0) }) {
                if child.id == EBML.cueTime {
                    time = body.uint(childSize)
                } else if child.id == EBML.cueTrackPositions, position == nil {
                    var track = body.sub(childSize)
                    _ = body.skip(childSize)
                    while track.remaining > 0, let item = track.element(), let itemSize = item.size.map({ Int(clamping: $0) }) {
                        if item.id == EBML.cueClusterPosition {
                            position = track.uint(itemSize)
                        } else if !track.skip(itemSize) {
                            break
                        }
                    }
                } else if !body.skip(childSize) {
                    break
                }
            }
            if let time, let position { points.append((time, position)) }
        }
        return points
    }
}

/// Big-endian reads and EBML elements over a byte array
private struct ByteReader {
    let bytes: [UInt8]
    var position: Int
    let end: Int

    init(_ bytes: [UInt8], from: Int = 0, to: Int? = nil) {
        self.bytes = bytes
        position = from
        end = to ?? bytes.count
    }

    var remaining: Int { end - position }

    mutating func uint(_ count: Int) -> UInt64? {
        guard count >= 0, count <= 8, remaining >= count else { return nil }
        var value: UInt64 = 0
        for index in 0 ..< count {
            value = value << 8 | UInt64(bytes[position + index])
        }
        position += count
        return value
    }

    mutating func skip(_ count: Int) -> Bool {
        guard count >= 0, remaining >= count else { return false }
        position += count
        return true
    }

    /// The next `count` bytes as their own reader
    func sub(_ count: Int) -> ByteReader {
        ByteReader(bytes, from: position, to: min(end, position + count))
    }

    /// An EBML element head; `size` is nil when unknown
    mutating func element() -> (id: UInt64, size: UInt64?)? {
        guard let id = vint(keepMarker: true), let size = vint(keepMarker: false) else { return nil }
        let length = size.length
        let unknown = size.value == (UInt64(1) << (7 * UInt64(length))) - 1
        return (id.value, unknown ? nil : size.value)
    }

    private mutating func vint(keepMarker: Bool) -> (value: UInt64, length: Int)? {
        guard remaining > 0 else { return nil }
        let first = bytes[position]
        guard first != 0 else { return nil }
        let length = first.leadingZeroBitCount + 1
        guard remaining >= length else { return nil }
        var value = UInt64(keepMarker ? first : first & (0xFF >> UInt8(length)))
        for index in 1 ..< length {
            value = value << 8 | UInt64(bytes[position + index])
        }
        position += length
        return (value, length)
    }
}
