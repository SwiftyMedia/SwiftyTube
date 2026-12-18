//
//  SabrStreamSession+Events.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation

extension SabrStreamSession {
    func processEvent(_ event: SabrEvent, _ state: ResponseState, _ onChunk: (SabrChunk) async throws -> Void) async throws {
        switch event {
        case .mediaHeader(let header):
            guard !header.isInitSegment else { return }
            if header.formatId.matches(selectedFormat), header.videoId == nil || header.videoId == bootstrap.videoId {
                if state.selectedHeaderSequences.count < Limits.maxHeaderDiagnostics {
                    state.selectedHeaderSequences.append(header.sequenceNumber)
                }
            } else {
                state.unselectedHeaderCount += 1
            }
        case .segment(let segment):
            try await receive(segment, state, onChunk)
        case .formatInitialized(let value):
            // Only the metadata: the format counts as initialized once its init segment is delivered
            if let value, value.formatId.matches(selectedFormat) {
                initialization = value
            }
        case .nextRequestPolicy(let policy):
            targetAudioReadaheadMs = policy.targetAudioReadaheadMs
            maxTimeSinceLastRequestMs = policy.maxTimeSinceLastRequestMs
            backoffTimeMs = policy.backoffTimeMs
            minAudioReadaheadMs = policy.minAudioReadaheadMs
            if (policy.playbackCookie?.count ?? 0) > Limits.maxPlaybackCookieBytes {
                throw SabrError("SABR playback cookie exceeded the memory limit")
            }
            playbackCookie = policy.playbackCookie
        case .redirect(let url):
            guard SabrBootstrap.isAllowedStreamingURL(url) else {
                throw SabrError("SABR redirect is not an HTTPS googlevideo endpoint")
            }
            if url != streamingURL { state.responseRedirected = true }
            streamingURL = url
        case .contextUpdate(let context):
            try update(context)
        case .contextSendingPolicy(let start, let stop, let discard):
            try applyContextPolicy(start: start, stop: stop, discard: discard)
        case .streamProtectionStatus(let status, let maxRetries):
            state.protectionStatus = status
            state.protectionMaxRetries = maxRetries >= 0 ? maxRetries : nil
            if status >= Limits.protectionRequired { state.terminalProtection = true }
        case .error(let type, let code):
            throw SabrError(Self.errorMessage(type: type, code: code))
        case .reloadPlayerResponse:
            throw SabrError("SABR requested a fresh player response", kind: .reloadPlayerResponse)
        case .endOfTrack:
            ended = true
        }
    }

    private func receive(_ segment: SabrSegment, _ state: ResponseState, _ onChunk: (SabrChunk) async throws -> Void) async throws {
        if segment.header.isInitSegment {
            state.initializationReceived = true
            state.initSegmentCount += 1
            if state.initSegmentCount > 1 { throw SabrError("SABR returned duplicate initialization segments") }
            guard !initSegmentEmitted else { return }
            let initChunk = try chunk(segment)
            try await onChunk(initChunk)
            initSegmentEmitted = true
            deliveredRangeEnd = initChunk.endRange
            cumulativeStreamBytes += Int64(segment.data.count)
            try await emitAvailableMediaSegments(state, onChunk)
            return
        }
        let sequence = segment.header.sequenceNumber
        guard !isAlreadyEmitted(sequence) else { return }
        if state.pendingMediaBySequence.count >= Limits.maxPendingSegments {
            throw SabrError("SABR pending segment count exceeded the memory limit")
        }
        if state.pendingMediaBySequence.updateValue(segment, forKey: sequence) != nil {
            throw SabrError("SABR returned duplicate segment \(sequence)")
        }
        if initSegmentEmitted {
            try await emitAvailableMediaSegments(state, onChunk)
        }
    }

    private func update(_ context: SabrContext) throws {
        let existing = contexts[context.type]
        guard context.writePolicy != Limits.keepExistingContext || existing == nil else { return }
        if context.value.count > Limits.maxContextValueBytes {
            throw SabrError("SABR context value exceeded the memory limit")
        }
        if existing == nil, contexts.count >= Limits.maxContextCount {
            throw SabrError("SABR context count exceeded the memory limit")
        }
        let updatedBytes = retainedContextBytes - (existing?.value.count ?? 0) + context.value.count
        if updatedBytes > Limits.maxContextBytes {
            throw SabrError("SABR contexts exceeded the memory limit")
        }
        // A policy can activate types it stores no value for, so the active set has its own limit
        if context.sendByDefault, !activeContextTypes.contains(context.type), activeContextTypes.count >= Limits.maxContextCount {
            throw SabrError("SABR active context count exceeded the memory limit")
        }
        if existing == nil { contextOrder.append(context.type) }
        contexts[context.type] = context
        retainedContextBytes = updatedBytes
        if context.sendByDefault { activeContextTypes.insert(context.type) }
    }

    private func applyContextPolicy(start: Set<Int>, stop: Set<Int>, discard: Set<Int>) throws {
        if start.count > Limits.maxContextCount || stop.count > Limits.maxContextCount || discard.count > Limits.maxContextCount {
            throw SabrError("SABR context policy exceeded the type limit")
        }
        activeContextTypes.formUnion(start)
        activeContextTypes.subtract(stop)
        for type in discard {
            activeContextTypes.remove(type)
            if let removed = contexts.removeValue(forKey: type) {
                retainedContextBytes -= removed.value.count
                contextOrder.removeAll { $0 == type }
            }
        }
        if activeContextTypes.count > Limits.maxContextCount {
            throw SabrError("SABR active context count exceeded the memory limit")
        }
    }

    // MARK: - Emitting in order

    func recordEmittedSegments(_ state: ResponseState) {
        guard state.newSegmentCount > 0, let last = state.lastNewSegmentHeader else { return }
        requestsWithoutProgress = 0
        consecutiveRedirects = 0
        if firstBufferedSegment == nil { firstBufferedSegment = state.firstNewSegmentHeader }
        guard let first = firstBufferedSegment else { return }
        bufferedRanges = [SabrBufferedRange(
            formatId: selectedFormat,
            startTimeMs: first.startMs,
            durationMs: max(0, last.startMs + last.durationMs - first.startMs),
            startSegmentIndex: first.sequenceNumber,
            endSegmentIndex: last.sequenceNumber
        )]
    }

    private func emitMediaSegment(_ state: ResponseState, _ segment: SabrSegment, _ onChunk: (SabrChunk) async throws -> Void) async throws {
        let endMs = try segment.endTimeMs()
        if firstSequenceNumber == nil,
           segment.header.startMs - state.requestPlayerTimeMs > Limits.startTimeToleranceMs || endMs <= state.requestPlayerTimeMs {
            throw SabrError("SABR first media segment does not cover the requested start")
        }
        let mediaChunk = try chunk(segment)
        // Consecutive sequence numbers do not prove distinct bytes
        if mediaChunk.startRange > 0, let end = deliveredRangeEnd, mediaChunk.startRange < end {
            throw SabrError("SABR segment \(segment.header.sequenceNumber) overlaps the bytes before it")
        }
        try await onChunk(mediaChunk)
        deliveredRangeEnd = mediaChunk.startRange > 0 ? mediaChunk.endRange : nil
        if firstSequenceNumber == nil { firstSequenceNumber = segment.header.sequenceNumber }
        lastSequenceNumber = segment.header.sequenceNumber
        playerTimeMs = max(playerTimeMs, endMs)
        cumulativeMediaBytes += Int64(segment.data.count)
        cumulativeStreamBytes += Int64(segment.data.count)
        cumulativeSegmentCount += 1
        if state.firstNewSegmentHeader == nil { state.firstNewSegmentHeader = segment.header }
        state.lastNewSegmentHeader = segment.header
        state.newSegmentsBytes += Int64(segment.data.count)
        state.newSegmentCount += 1
    }

    func emitReadyMediaSegments(
        _ state: ResponseState,
        initialSeekSequence: Int? = nil,
        establishFromMinimum: Bool = false,
        _ onChunk: (SabrChunk) async throws -> Void
    ) async throws {
        if !initSegmentEmitted, !state.pendingMediaBySequence.isEmpty {
            throw SabrError("SABR media arrived without initialization")
        }
        if lastSequenceNumber == nil {
            if state.requestPlayerTimeMs > 0 {
                let played = try state.pendingMediaBySequence.filter { try $0.value.endTimeMs() <= state.requestPlayerTimeMs }
                for sequence in played.keys {
                    state.pendingMediaBySequence.removeValue(forKey: sequence)
                }
            }
            if let seek = initialSeekSequence {
                for sequence in state.pendingMediaBySequence.keys where sequence < seek {
                    state.pendingMediaBySequence.removeValue(forKey: sequence)
                }
            }
            let first: Int?
            if let seek = initialSeekSequence {
                first = seek
            } else if state.pendingMediaBySequence[0] != nil, state.requestPlayerTimeMs <= 0 || establishFromMinimum {
                first = 0
            } else if establishFromMinimum {
                first = state.pendingMediaBySequence.keys.min()
            } else {
                first = nil
            }
            guard let first, let segment = state.pendingMediaBySequence.removeValue(forKey: first) else { return }
            try await emitMediaSegment(state, segment, onChunk)
        }
        while let last = lastSequenceNumber, let segment = state.pendingMediaBySequence.removeValue(forKey: last + 1) {
            try await emitMediaSegment(state, segment, onChunk)
        }
    }

    /// At time 0, the opening segment may be followed by earlier ones for a moment; wait briefly before choosing
    func hasPendingOpening(_ state: ResponseState) -> Bool {
        guard initSegmentEmitted, firstSequenceNumber == nil, state.requestPlayerTimeMs <= 0,
              let sequence = state.pendingMediaBySequence.keys.min(),
              let segment = state.pendingMediaBySequence[sequence] else { return false }
        return segment.header.startMs <= Limits.startTimeToleranceMs && ((try? segment.endTimeMs()) ?? 0) > 0
    }

    private func initialSeekSequence(_ state: ResponseState) -> Int? {
        guard firstSequenceNumber == nil, state.requestPlayerTimeMs > 0 else { return nil }
        let time = state.requestPlayerTimeMs
        return state.pendingMediaBySequence.values
            .filter { $0.header.startMs - time <= Limits.startTimeToleranceMs && time < ((try? $0.endTimeMs()) ?? 0) }
            .map(\.header.sequenceNumber)
            .min()
    }

    private func emitAvailableMediaSegments(_ state: ResponseState, _ onChunk: (SabrChunk) async throws -> Void) async throws {
        let seek = initialSeekSequence(state)
        if seek != nil { seekStartEstablished = true }
        try await emitReadyMediaSegments(state, initialSeekSequence: seek, onChunk)
    }

    /// The segment as a chunk; throws when its byte range does not fit in an `Int64`
    func chunk(_ segment: SabrSegment) throws -> SabrChunk {
        let header = segment.header
        guard header.startRange >= 0, header.startRange <= Int64.max - Int64(segment.data.count) else {
            throw SabrError("SABR segment has an invalid byte range")
        }
        return SabrChunk(
            data: segment.data,
            startRange: header.startRange,
            isInitialization: header.isInitSegment,
            sequenceNumber: header.isInitSegment ? nil : header.sequenceNumber,
            startMs: header.isInitSegment ? nil : header.startMs,
            durationMs: header.isInitSegment ? nil : header.durationMs
        )
    }

    // MARK: - Protection, progress and completeness

    func updateProtectionState(_ state: ResponseState) {
        let required = (state.protectionStatus ?? 0) >= Limits.protectionRequired
        if required {
            protectionPending = true
        } else if state.protectionStatus == Limits.protectionPending {
            protectionPending = true
            omittedAllowancePending = state.protectionMaxRetries == nil
            if let limit = state.protectionMaxRetries { protectionRetryLimit = limit }
        } else if state.protectionStatus == Limits.protectionAccepted {
            protectionPending = false
            protectionRetryCount = 0
            protectionRetryLimit = nil
            omittedAllowancePending = false
            omittedProtectionPendingCount = 0
        }
        if protectionPending, !required {
            protectionRetryCount += 1
            if omittedAllowancePending { omittedProtectionPendingCount += 1 }
        }
    }

    /// At most five responses while an omitted allowance is pending
    func isProtectionStopping(_ state: ResponseState) -> Bool {
        let exhausted = protectionRetryLimit.map { protectionRetryCount > $0 } == true
            || omittedProtectionPendingCount > Limits.maxOmittedProtectionPending
        let required = (state.protectionStatus ?? 0) >= Limits.protectionRequired
        return protectionPending && (required || state.newSegmentCount == 0 || exhausted)
    }

    func validateProtectionAfterResponse(_ state: ResponseState) throws {
        guard isProtectionStopping(state) else { return }
        let status = state.protectionStatus ?? Limits.protectionPending
        let limit = protectionRetryLimit.map(String.init) ?? "unspecified"
        throw SabrError(
            "SABR stream protection requires attestation (status \(status), retry=\(protectionRetryCount)/\(limit))",
            kind: .attestationRequired
        )
    }

    func handleNoProgressResponse(_ state: ResponseState) throws {
        if state.responseRedirected {
            consecutiveRedirects += 1
            if consecutiveRedirects > Limits.maxConsecutiveRedirects {
                throw SabrError("SABR exceeded \(Limits.maxConsecutiveRedirects) consecutive redirects")
            }
            return
        }
        requestsWithoutProgress += 1
        guard requestsWithoutProgress >= maxRequestsWithoutProgress else { return }
        let segment = lastSequenceNumber.map(String.init) ?? "none"
        let end = initialization?.endSegmentNumber.map(String.init) ?? "unknown"
        throw SabrError(
            "SABR made no audio progress for \(requestsWithoutProgress) requests (segment=\(segment)/\(end), "
                + "time=\(playerTimeMs)/\(expectedDurationMs)ms, initialized=\(initialized), "
                + "readahead=\(minAudioReadaheadMs)..\(targetAudioReadaheadMs), backoff=\(backoffTimeMs), "
                + "headers=\(state.selectedHeaderSequences.map(String.init).joined(separator: ","))/\(state.unselectedHeaderCount))"
        )
    }

    /// The numeric code, with the type only when it is a plain identifier: raw server text can carry a URL
    static func errorMessage(type: String?, code: Int) -> String {
        guard let type, (1 ... 64).contains(type.count),
              type.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "_.-".contains($0)) }) else {
            return "SABR error (\(code))"
        }
        return "SABR error \(type) (\(code))"
    }

    func validateCompleteStream() throws {
        guard initSegmentEmitted else { throw SabrError("SABR stream has no initialization segment") }
        guard let last = lastSequenceNumber else { throw SabrError("SABR stream has no media segments") }
        if let expected = initialization?.endSegmentNumber, last != expected {
            throw SabrError("Incomplete SABR stream: last segment is \(last), expected \(expected)")
        }
        let expectedMs = expectedDurationMs
        let tolerance = max(Limits.minDurationToleranceMs, expectedMs / 100)
        if abs(playerTimeMs - expectedMs) > tolerance {
            throw SabrError("Incomplete SABR stream duration: downloaded \(playerTimeMs)ms, expected \(expectedMs)ms")
        }
        if initialPlayerTimeMs == 0, let expectedBytes = bootstrap.audioFormat.contentLength, expectedBytes > 0,
           cumulativeStreamBytes != expectedBytes {
            throw SabrError("Incomplete SABR stream bytes: emitted \(cumulativeStreamBytes), expected \(expectedBytes)")
        }
    }
}
