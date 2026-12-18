//
//  SabrModels.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation

/// A SABR failure; messages never carry URLs or tokens
public struct SabrError: Error, LocalizedError, Sendable, Equatable {
    public enum Kind: String, Sendable {
        /// Malformed or unexpected data from googlevideo
        case protocolViolation
        /// googlevideo wants a PoToken before it streams more
        case attestationRequired
        /// googlevideo asked for a fresh `/player` response
        case reloadPlayerResponse
        /// googlevideo answered with an HTTP error
        case httpStatus
        /// The connection failed or timed out
        case transport
    }

    public let kind: Kind
    public let message: String
    public let httpStatus: Int?

    init(_ message: String, kind: Kind = .protocolViolation, httpStatus: Int? = nil) {
        self.kind = kind
        self.message = message
        self.httpStatus = httpStatus
    }

    public var errorDescription: String? { message }
}

/// A format as SABR names it: itag, last-modified time and xtags
struct SabrFormatId: Sendable, Hashable {
    var itag: Int
    var lastModified: Int64 = 0
    var xtags: String?

    /// Same format, ignoring the parts `other` leaves out
    func matches(_ other: SabrFormatId) -> Bool {
        itag == other.itag
            && (other.lastModified == 0 || lastModified == other.lastModified)
            && (other.xtags?.isEmpty != false || xtags == other.xtags)
    }
}

struct SabrMediaHeader: Sendable, Equatable {
    var headerId: Int
    var videoId: String?
    var formatId = SabrFormatId(itag: 0)
    var startRange: Int64 = 0
    var compressionAlgorithm = 0
    var isInitSegment = false
    var sequenceNumber = 0
    var startMs: Int64 = 0
    var durationMs: Int64 = 0
    var contentLength: Int64 = 0
}

struct SabrFormatInitialization: Sendable, Equatable {
    var formatId: SabrFormatId
    var endTimeMs: Int64?
    var endSegmentNumber: Int?
    var durationMs: Int64?
}

struct SabrSegment: Sendable, Equatable {
    var header: SabrMediaHeader
    var data: Data

    /// End of the segment in media time; throws on overflow
    func endTimeMs() throws -> Int64 {
        let (end, overflow) = header.startMs.addingReportingOverflow(header.durationMs)
        guard header.startMs >= 0, header.durationMs >= 0, !overflow else {
            throw SabrError("SABR segment has an invalid time range")
        }
        return end
    }
}

/// One piece of the audio file, at its byte offset in the progressive file
public struct SabrChunk: Sendable, Equatable {
    public var data: Data
    /// Offset of `data` in the whole file
    public var startRange: Int64
    /// The container header (and index) that precedes every media segment
    public var isInitialization: Bool
    public var sequenceNumber: Int?
    public var startMs: Int64?
    public var durationMs: Int64?

    /// Exclusive end of `data` in the file; nil when it does not fit in an `Int64`
    public var endRange: Int64? {
        let (end, overflow) = startRange.addingReportingOverflow(Int64(data.count))
        return overflow ? nil : end
    }

    public init(data: Data, startRange: Int64, isInitialization: Bool, sequenceNumber: Int?, startMs: Int64?, durationMs: Int64?) {
        self.data = data
        self.startRange = startRange
        self.isInitialization = isInitialization
        self.sequenceNumber = sequenceNumber
        self.startMs = startMs
        self.durationMs = durationMs
    }
}

struct SabrBufferedRange: Sendable, Equatable {
    var formatId: SabrFormatId
    var startTimeMs: Int64
    var durationMs: Int64
    var startSegmentIndex: Int
    var endSegmentIndex: Int
}

/// Opaque state googlevideo asks the client to echo back
struct SabrContext: Sendable, Equatable {
    var type: Int
    var value: [UInt8]
    var sendByDefault: Bool
    var writePolicy: Int
}

struct SabrNextRequestPolicy: Sendable, Equatable {
    var targetAudioReadaheadMs: Int64 = 0
    var maxTimeSinceLastRequestMs: Int64 = 0
    var backoffTimeMs: Int64 = 0
    var minAudioReadaheadMs: Int64 = 0
    var playbackCookie: [UInt8]?
}

enum SabrEvent: Sendable, Equatable {
    case mediaHeader(SabrMediaHeader)
    case segment(SabrSegment)
    case formatInitialized(SabrFormatInitialization?)
    case nextRequestPolicy(SabrNextRequestPolicy)
    case redirect(String)
    case contextUpdate(SabrContext)
    case contextSendingPolicy(start: Set<Int>, stop: Set<Int>, discard: Set<Int>)
    /// `maxRetries` is -1 when the field is absent, unlike an explicit zero
    case streamProtectionStatus(status: Int, maxRetries: Int)
    case error(type: String?, code: Int)
    case reloadPlayerResponse
    case endOfTrack
}

/// UMP part types SwiftyTube reads
enum UmpPartType {
    static let mediaHeader = 20
    static let media = 21
    static let mediaEnd = 22
    static let nextRequestPolicy = 35
    static let formatInitializationMetadata = 42
    static let sabrRedirect = 43
    static let sabrError = 44
    static let reloadPlayerResponse = 46
    static let sabrContextUpdate = 57
    static let streamProtectionStatus = 58
    static let sabrContextSendingPolicy = 59
    static let endOfTrack = 62
}
