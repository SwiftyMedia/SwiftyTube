//
//  SabrUmpProcessor.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation

/// Turns UMP parts into complete media segments and session-control events
final class SabrUmpProcessor {
    private static let maxControlPartBytes = 128 * 1024
    private static let maxResponseHeaders = 4096
    private static let compressionNone = 0

    private final class PendingSegment {
        let header: SabrMediaHeader
        let selected: Bool
        let collect: Bool
        var data = Data()
        var byteCount: Int64 = 0

        init(header: SabrMediaHeader, selected: Bool, collect: Bool) {
            self.header = header
            self.selected = selected
            self.collect = collect
        }
    }

    private let reader: UmpReader
    private let shouldCollectMedia: (SabrMediaHeader) -> Bool
    private let shouldDiscardMedia: (SabrMediaHeader) -> Bool
    private let maxCollectedSegmentSize: Int64
    private let maxPendingMediaBytes: Int64
    private let maxResponseBytes: Int64
    private let maxResponseMediaBytes: Int64

    private var pendingSegments: [Int: PendingSegment] = [:]
    private var pendingMediaBytes: Int64 = 0
    private var responseBytes: Int64 = 0
    private var responseMediaBytes: Int64 = 0
    private var responseHeaderCount = 0
    private var terminalProtection = false
    private var activeMediaSegment: PendingSegment?
    private var expectingMediaHeaderId = false

    init(
        maxPartSize: Int = UmpReader.defaultMaxPartSize,
        maxCollectedSegmentSize: Int64 = 16 * 1024 * 1024,
        maxPendingMediaBytes: Int64 = 32 * 1024 * 1024,
        maxResponseBytes: Int64 = 96 * 1024 * 1024,
        maxResponseMediaBytes: Int64 = .max,
        shouldCollectMedia: @escaping (SabrMediaHeader) -> Bool = { _ in true },
        shouldDiscardMedia: @escaping (SabrMediaHeader) -> Bool = { _ in false }
    ) {
        reader = UmpReader(maxPartSize: maxPartSize) { type in
            type == UmpPartType.sabrContextUpdate || type == UmpPartType.nextRequestPolicy
                ? Self.maxControlPartBytes
                : maxPartSize
        }
        self.maxCollectedSegmentSize = maxCollectedSegmentSize
        self.maxPendingMediaBytes = maxPendingMediaBytes
        self.maxResponseBytes = maxResponseBytes
        self.maxResponseMediaBytes = maxResponseMediaBytes
        self.shouldCollectMedia = shouldCollectMedia
        self.shouldDiscardMedia = shouldDiscardMedia
    }

    func resetForNextResponse() {
        reader.reset()
        pendingSegments = [:]
        pendingMediaBytes = 0
        responseBytes = 0
        responseMediaBytes = 0
        responseHeaderCount = 0
        terminalProtection = false
        activeMediaSegment = nil
        expectingMediaHeaderId = false
    }

    func feed(_ chunk: [UInt8]) throws -> [SabrEvent] {
        var events: [SabrEvent] = []
        try feed(chunk) { events.append($0) }
        return events
    }

    /// Parses `chunk`, calling `onEvent` per event; stops for good after a terminal protection status
    func feed(_ chunk: [UInt8], onEvent: (SabrEvent) throws -> Void) throws {
        if terminalProtection { return }
        guard responseBytes <= maxResponseBytes - Int64(chunk.count) else {
            throw SabrError("SABR response exceeded \(maxResponseBytes) bytes")
        }
        responseBytes += Int64(chunk.count)
        try reader.feedStreaming(
            chunk,
            streamPartType: UmpPartType.media,
            onStream: { event in
                switch event {
                case .start(_, let size):
                    if size == 0 { throw SabrError("Empty UMP MEDIA part") }
                    activeMediaSegment = nil
                    expectingMediaHeaderId = true
                case .chunk(let data, let from, let to):
                    try appendMedia(data, from, to)
                case .end:
                    activeMediaSegment = nil
                    expectingMediaHeaderId = false
                }
                return true
            },
            onPart: { type, data, from, to in
                if let event = try process(type, data, from, to) {
                    try onEvent(event)
                    if case .streamProtectionStatus(let status, _) = event, status >= 3 {
                        terminalProtection = true
                    }
                }
                return !terminalProtection
            }
        )
    }

    func finish() throws {
        if terminalProtection { return }
        try reader.finish()
        if !pendingSegments.isEmpty {
            let ids = pendingSegments.keys.sorted().map(String.init).joined(separator: ", ")
            throw SabrError("SABR response ended with incomplete media headers: \(ids)")
        }
    }

    private func process(_ type: Int, _ data: [UInt8], _ from: Int, _ to: Int) throws -> SabrEvent? {
        switch type {
        case UmpPartType.mediaHeader:
            responseHeaderCount += 1
            if responseHeaderCount > Self.maxResponseHeaders {
                throw SabrError("SABR response exceeded the media header limit")
            }
            let header = try SabrProtoCodec.decodeMediaHeader(data, from: from, to: to)
            if pendingSegments[header.headerId] != nil {
                throw SabrError("Duplicate SABR media header ID \(header.headerId)")
            }
            let selected = shouldCollectMedia(header)
            if selected, header.compressionAlgorithm != Self.compressionNone {
                throw SabrError("Unsupported compression \(header.compressionAlgorithm) for SABR media segment")
            }
            if selected, header.contentLength > maxCollectedSegmentSize {
                throw SabrError("SABR segment is too large: \(header.contentLength) bytes")
            }
            pendingSegments[header.headerId] = PendingSegment(
                header: header,
                selected: selected,
                collect: selected && !shouldDiscardMedia(header)
            )
            return .mediaHeader(header)
        case UmpPartType.mediaEnd:
            return try finalizeMedia(data, from, to)
        case UmpPartType.formatInitializationMetadata:
            return .formatInitialized(try SabrProtoCodec.decodeFormatInitialization(data, from: from, to: to))
        case UmpPartType.nextRequestPolicy:
            return .nextRequestPolicy(try SabrProtoCodec.decodeNextRequestPolicy(data, from: from, to: to))
        case UmpPartType.sabrRedirect:
            return try SabrProtoCodec.decodeRedirect(data, from: from, to: to).map(SabrEvent.redirect)
        case UmpPartType.sabrError:
            let error = try SabrProtoCodec.decodeError(data, from: from, to: to)
            return .error(type: error.type, code: error.code)
        case UmpPartType.reloadPlayerResponse:
            return .reloadPlayerResponse
        case UmpPartType.sabrContextUpdate:
            return try SabrProtoCodec.decodeContextUpdate(data, from: from, to: to).map(SabrEvent.contextUpdate)
        case UmpPartType.streamProtectionStatus:
            let status = try SabrProtoCodec.decodeStreamProtectionStatus(data, from: from, to: to)
            return .streamProtectionStatus(status: status.status, maxRetries: status.maxRetries)
        case UmpPartType.sabrContextSendingPolicy:
            let policy = try SabrProtoCodec.decodeContextSendingPolicy(data, from: from, to: to)
            return .contextSendingPolicy(start: policy.start, stop: policy.stop, discard: policy.discard)
        case UmpPartType.endOfTrack:
            return .endOfTrack
        default:
            return nil
        }
    }

    private func appendMedia(_ data: [UInt8], _ from: Int, _ to: Int) throws {
        var position = from
        if expectingMediaHeaderId {
            guard position < to else { return }
            let headerId = Int(data[position])
            position += 1
            guard let segment = pendingSegments[headerId] else {
                throw SabrError("UMP MEDIA refers to unknown header ID \(headerId)")
            }
            activeMediaSegment = segment
            expectingMediaHeaderId = false
        }
        guard let segment = activeMediaSegment else { throw SabrError("UMP MEDIA without a header ID") }
        let payload = to - position
        guard payload > 0 else { return }
        segment.byteCount += Int64(payload)
        if segment.header.contentLength > 0, segment.byteCount > segment.header.contentLength {
            throw SabrError("SABR segment \(segment.header.sequenceNumber) exceeded its content length")
        }
        if segment.selected, segment.byteCount > maxCollectedSegmentSize {
            throw SabrError("SABR segment is too large: \(segment.byteCount) bytes")
        }
        guard segment.collect else { return }
        guard pendingMediaBytes + Int64(payload) <= maxPendingMediaBytes else {
            throw SabrError("SABR pending media exceeded \(maxPendingMediaBytes) bytes")
        }
        pendingMediaBytes += Int64(payload)
        if segment.data.isEmpty, segment.header.contentLength > 0 {
            segment.data.reserveCapacity(Int(segment.header.contentLength))
        }
        segment.data.append(contentsOf: data[position ..< to])
    }

    private func finalizeMedia(_ data: [UInt8], _ from: Int, _ to: Int) throws -> SabrEvent? {
        guard from < to else { throw SabrError("Empty UMP MEDIA_END part") }
        let headerId = Int(data[from])
        guard let pending = pendingSegments.removeValue(forKey: headerId) else {
            throw SabrError("UMP MEDIA_END refers to unknown header ID \(headerId)")
        }
        if pending.header.contentLength > 0, pending.byteCount != pending.header.contentLength {
            throw SabrError(
                "SABR segment \(pending.header.sequenceNumber) has \(pending.byteCount) bytes, expected \(pending.header.contentLength)"
            )
        }
        guard pending.selected else { return nil }
        guard pending.byteCount > 0 else { throw SabrError("Empty selected SABR media segment") }
        guard responseMediaBytes <= maxResponseMediaBytes - pending.byteCount else {
            throw SabrError("SABR response media exceeded the memory limit")
        }
        responseMediaBytes += pending.byteCount
        guard pending.collect else { return nil }
        pendingMediaBytes -= Int64(pending.data.count)
        return .segment(SabrSegment(header: pending.header, data: pending.data))
    }
}
