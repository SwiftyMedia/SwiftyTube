//
//  SabrProtoCodec.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation

/// Encodes `VideoPlaybackAbrRequest` and decodes the UMP control messages
enum SabrProtoCodec {
    static let maxControlValueBytes = 64 * 1024
    private static let maxContextPolicyEntries = 256

    /// What the request reports about the stream so far
    struct RequestState {
        var playerTimeMs: Int64 = 0
        /// The audio format's init segment arrived
        var initialized = false
        var bufferedRanges: [SabrBufferedRange] = []
        var playbackCookie: [UInt8]?
        var contexts: [SabrContext] = []
        var activeContextTypes: Set<Int> = []
        var poToken: Data?
    }

    /// Audio only: the video format is reported fully buffered, so googlevideo sends none
    static func encodeRequest(_ bootstrap: SabrBootstrap, _ state: RequestState) -> [UInt8] {
        let audio = bootstrap.audioFormatId
        let video = bootstrap.discardVideo
        var writer = ProtoWriter()
        // ClientAbrState
        writer.message(1) { abr in
            if let height = video?.height, height != 0 { abr.int32(21, height) }
            if state.playerTimeMs != 0 { abr.int64(28, state.playerTimeMs) }
            abr.int32(34, 1)
            abr.float(35, 1)
            // Enabled track types: audio only
            abr.int32(40, 1)
            if bootstrap.audioFormat.isDrc { abr.bool(46, true) }
            if let track = bootstrap.audioFormat.audioTrackId, !track.isEmpty { abr.string(69, track) }
        }
        // Initialized formats
        if state.initialized {
            writer.message(2) { $0.formatId(audio) }
        }
        if let video {
            writer.message(2) { $0.formatId(video.formatId) }
        }
        for range in state.bufferedRanges {
            writer.message(3) { $0.bufferedRange(range) }
        }
        if let video {
            writer.message(3) { $0.discardRange(video.formatId) }
        }
        writer.bytes(5, bootstrap.ustreamerConfig)
        // Preferred audio and video formats
        writer.message(16) { $0.formatId(audio) }
        if let video {
            writer.message(17) { $0.formatId(video.formatId) }
        }
        // StreamerContext
        writer.message(19) { context in
            context.message(1) { client in
                client.int32(16, bootstrap.clientId)
                client.string(17, bootstrap.clientVersion)
            }
            if let poToken = state.poToken { context.bytes(2, poToken) }
            if let cookie = state.playbackCookie { context.bytes(3, cookie) }
            for item in state.contexts where state.activeContextTypes.contains(item.type) {
                context.message(5) { entry in
                    entry.int32(1, item.type)
                    entry.bytes(2, item.value)
                }
            }
            context.packedInt32(6, state.contexts.filter { !state.activeContextTypes.contains($0.type) }.map(\.type))
        }
        return writer.output
    }

    static func decodeMediaHeader(_ data: [UInt8], from: Int = 0, to: Int? = nil) throws -> SabrMediaHeader {
        var reader = try ProtoReader(data, from: from, to: to)
        var header = SabrMediaHeader(headerId: 0)
        var timeRange: TimeRange?
        while reader.hasRemaining {
            let tag = try reader.tag()
            switch tag.field {
            case 1:
                try tag.require(0)
                header.headerId = try reader.int(max: 255)
            case 2:
                try tag.require(2)
                header.videoId = try reader.string()
            case 3:
                try tag.require(0)
                header.formatId.itag = try reader.int()
            case 4:
                try tag.require(0)
                header.formatId.lastModified = try reader.unsigned()
            case 5:
                try tag.require(2)
                header.formatId.xtags = try reader.string()
            case 6:
                try tag.require(0)
                header.startRange = try reader.unsigned()
            case 7:
                try tag.require(0)
                header.compressionAlgorithm = try reader.int()
            case 8:
                try tag.require(0)
                header.isInitSegment = try reader.bool()
            case 9:
                try tag.require(0)
                header.sequenceNumber = try reader.int()
            case 11:
                try tag.require(0)
                header.startMs = try reader.unsigned()
            case 12:
                try tag.require(0)
                header.durationMs = try reader.unsigned()
            case 13:
                try tag.require(2)
                header.formatId = try decodeFormatId(reader.slice(), previous: header.formatId)
            case 14:
                try tag.require(0)
                header.contentLength = try reader.unsigned()
            case 15:
                try tag.require(2)
                var range = try reader.slice()
                var value = TimeRange()
                while range.hasRemaining {
                    let subTag = try range.tag()
                    switch subTag.field {
                    case 1:
                        try subTag.require(0)
                        value.start = try range.unsigned()
                    case 2:
                        try subTag.require(0)
                        value.duration = try range.unsigned()
                    case 3:
                        try subTag.require(0)
                        value.timescale = Int64(try range.int(min: 1))
                    default:
                        try range.skip(subTag)
                    }
                }
                timeRange = value
            default:
                try reader.skip(tag)
            }
        }
        guard header.formatId.itag > 0 else { throw SabrError("SABR media header has no format ID") }
        if let timeRange, timeRange.timescale > 0 {
            if header.startMs == 0 { header.startMs = try ticksToMs(timeRange.start, timeRange.timescale) }
            if header.durationMs == 0 { header.durationMs = try ticksToMs(timeRange.duration, timeRange.timescale) }
        }
        return header
    }

    static func decodeFormatInitialization(_ data: [UInt8], from: Int = 0, to: Int? = nil) throws -> SabrFormatInitialization? {
        var reader = try ProtoReader(data, from: from, to: to)
        var formatId: SabrFormatId?
        var endTimeMs: Int64?
        var endSegmentNumber: Int?
        var durationUnits: Int64?
        var durationTimescale: Int64?
        while reader.hasRemaining {
            let tag = try reader.tag()
            switch tag.field {
            case 2:
                try tag.require(2)
                formatId = try decodeFormatId(reader.slice(), previous: formatId ?? SabrFormatId(itag: 0))
            case 3:
                try tag.require(0)
                endTimeMs = try reader.unsigned()
            case 4:
                try tag.require(0)
                endSegmentNumber = try reader.int()
            case 9:
                try tag.require(0)
                durationUnits = try reader.unsigned()
            case 10:
                try tag.require(0)
                durationTimescale = Int64(try reader.int(min: 1))
            default:
                try reader.skip(tag)
            }
        }
        guard let formatId else { return nil }
        var durationMs = endTimeMs
        if let durationUnits, let durationTimescale {
            durationMs = try ticksToMs(durationUnits, durationTimescale)
        }
        return SabrFormatInitialization(
            formatId: formatId,
            endTimeMs: endTimeMs,
            endSegmentNumber: endSegmentNumber,
            durationMs: durationMs
        )
    }

    static func decodeNextRequestPolicy(_ data: [UInt8], from: Int = 0, to: Int? = nil) throws -> SabrNextRequestPolicy {
        var reader = try ProtoReader(data, from: from, to: to)
        var policy = SabrNextRequestPolicy()
        while reader.hasRemaining {
            let tag = try reader.tag()
            switch tag.field {
            case 1:
                try tag.require(0)
                policy.targetAudioReadaheadMs = try reader.unsigned()
            case 3:
                try tag.require(0)
                policy.maxTimeSinceLastRequestMs = try reader.unsigned()
            case 4:
                try tag.require(0)
                policy.backoffTimeMs = try reader.unsigned()
            case 5:
                try tag.require(0)
                policy.minAudioReadaheadMs = try reader.unsigned()
            case 7:
                try tag.require(2)
                policy.playbackCookie = try reader.bytes(maxSize: maxControlValueBytes)
            default:
                try reader.skip(tag)
            }
        }
        return policy
    }

    static func decodeRedirect(_ data: [UInt8], from: Int = 0, to: Int? = nil) throws -> String? {
        var reader = try ProtoReader(data, from: from, to: to)
        var url: String?
        while reader.hasRemaining {
            let tag = try reader.tag()
            if tag.field == 1 {
                try tag.require(2)
                url = try reader.string()
            } else {
                try reader.skip(tag)
            }
        }
        return url
    }

    static func decodeError(_ data: [UInt8], from: Int = 0, to: Int? = nil) throws -> (type: String?, code: Int) {
        var reader = try ProtoReader(data, from: from, to: to)
        var type: String?
        var code = 0
        while reader.hasRemaining {
            let tag = try reader.tag()
            switch tag.field {
            case 1:
                try tag.require(2)
                type = try reader.string()
            case 2:
                try tag.require(0)
                code = try reader.int()
            default:
                try reader.skip(tag)
            }
        }
        return (type, code)
    }

    static func decodeContextUpdate(_ data: [UInt8], from: Int = 0, to: Int? = nil) throws -> SabrContext? {
        var reader = try ProtoReader(data, from: from, to: to)
        var type = 0
        var value: [UInt8]?
        var sendByDefault = false
        var writePolicy = 0
        while reader.hasRemaining {
            let tag = try reader.tag()
            switch tag.field {
            case 1:
                try tag.require(0)
                type = try reader.int()
            case 3:
                try tag.require(2)
                value = try reader.bytes(maxSize: maxControlValueBytes)
            case 4:
                try tag.require(0)
                sendByDefault = try reader.bool()
            case 5:
                try tag.require(0)
                writePolicy = try reader.int()
            default:
                try reader.skip(tag)
            }
        }
        return value.map { SabrContext(type: type, value: $0, sendByDefault: sendByDefault, writePolicy: writePolicy) }
    }

    /// `maxRetries` is -1 when the field is absent
    static func decodeStreamProtectionStatus(_ data: [UInt8], from: Int = 0, to: Int? = nil) throws -> (status: Int, maxRetries: Int) {
        var reader = try ProtoReader(data, from: from, to: to)
        var status = 0
        var maxRetries = -1
        while reader.hasRemaining {
            let tag = try reader.tag()
            switch tag.field {
            case 1:
                try tag.require(0)
                status = try reader.int()
            case 2:
                try tag.require(0)
                maxRetries = try reader.int()
            default:
                try reader.skip(tag)
            }
        }
        return (status, maxRetries)
    }

    struct ContextSendingPolicy {
        var start: Set<Int>
        var stop: Set<Int>
        var discard: Set<Int>
    }

    /// A media time range in ticks
    private struct TimeRange {
        var start: Int64 = 0
        var duration: Int64 = 0
        var timescale: Int64 = 0
    }

    static func decodeContextSendingPolicy(_ data: [UInt8], from: Int = 0, to: Int? = nil) throws -> ContextSendingPolicy {
        var reader = try ProtoReader(data, from: from, to: to)
        var sets: [Int: Set<Int>] = [1: [], 2: [], 3: []]
        var entryCount = 0
        func count() throws {
            entryCount += 1
            if entryCount > maxContextPolicyEntries { throw SabrError("SABR context policy exceeded the entry limit") }
        }
        while reader.hasRemaining {
            let tag = try reader.tag()
            guard sets[tag.field] != nil else {
                try reader.skip(tag)
                continue
            }
            if tag.wireType == 2 {
                var packed = try reader.slice()
                while packed.hasRemaining {
                    try count()
                    sets[tag.field]?.insert(try packed.int())
                }
            } else {
                try tag.require(0)
                try count()
                sets[tag.field]?.insert(try reader.int())
            }
        }
        return ContextSendingPolicy(start: sets[1] ?? [], stop: sets[2] ?? [], discard: sets[3] ?? [])
    }

    static func ticksToMs(_ ticks: Int64, _ timescale: Int64) throws -> Int64 {
        let wholeSeconds = ticks / timescale
        guard wholeSeconds <= Int64.max / 1000 else { throw SabrError("SABR time range exceeds the supported duration") }
        let whole = wholeSeconds * 1000
        let fraction = ticks % timescale * 1000 / timescale
        guard fraction <= Int64.max - whole else { throw SabrError("SABR time range exceeds the supported duration") }
        return whole + fraction
    }

    private static func decodeFormatId(_ source: ProtoReader, previous: SabrFormatId) throws -> SabrFormatId {
        var reader = source
        var formatId = previous
        while reader.hasRemaining {
            let tag = try reader.tag()
            switch tag.field {
            case 1:
                try tag.require(0)
                formatId.itag = try reader.int()
            case 2:
                try tag.require(0)
                formatId.lastModified = try reader.unsigned()
            case 3:
                try tag.require(2)
                formatId.xtags = try reader.string()
            default:
                try reader.skip(tag)
            }
        }
        return formatId
    }
}

private extension ProtoWriter {
    mutating func formatId(_ formatId: SabrFormatId) {
        int32(1, formatId.itag)
        if formatId.lastModified != 0 { int64(2, formatId.lastModified) }
        if let xtags = formatId.xtags, !xtags.isEmpty { string(3, xtags) }
    }

    mutating func bufferedRange(_ range: SabrBufferedRange) {
        message(1) { $0.formatId(range.formatId) }
        if range.startTimeMs != 0 { int64(2, range.startTimeMs) }
        int64(3, range.durationMs)
        int32(4, range.startSegmentIndex)
        int32(5, range.endSegmentIndex)
        message(6) { time in
            if range.startTimeMs != 0 { time.int64(1, range.startTimeMs) }
            time.int64(2, range.durationMs)
            time.int32(3, 1000)
        }
    }

    /// A range that never ends, so googlevideo sends nothing more of `formatId`
    mutating func discardRange(_ formatId: SabrFormatId) {
        let sentinel = Int(Int32.max)
        message(1) { $0.formatId(formatId) }
        int64(3, Int64(sentinel))
        int32(4, sentinel)
        int32(5, sentinel)
        message(6) { time in
            time.int64(2, Int64(sentinel))
            time.int32(3, 1000)
        }
    }
}
