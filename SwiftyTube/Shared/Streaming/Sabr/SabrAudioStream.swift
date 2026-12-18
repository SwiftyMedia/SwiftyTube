//
//  SabrAudioStream.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation
import os

/// The audio file of one SABR format, from a start time to the end of the track, in file order:
/// the init segment first, then media segments with their byte offsets in the progressive file
public struct SabrAudioStream: Sendable {
    public let bootstrap: SabrBootstrap
    public let startTimeMs: Int64
    let session: URLSession
    let maxRequestsWithoutProgress: Int
    let latePoToken: (@Sendable () async -> Data?)?
    let sleep: @Sendable (Int64) async throws -> Void

    /// `latePoToken` is asked for a GVS PoToken (base64url) when googlevideo wants one, or after 80 s of media
    public init(
        bootstrap: SabrBootstrap,
        startTimeMs: Int64 = 0,
        session: URLSession = SabrAudioStream.defaultSession,
        maxRequestsWithoutProgress: Int = 3,
        latePoToken: (@Sendable () async -> String?)? = nil
    ) {
        self.init(
            bootstrap: bootstrap,
            startTimeMs: startTimeMs,
            session: session,
            maxRequestsWithoutProgress: maxRequestsWithoutProgress,
            latePoToken: latePoToken.map { provider in
                { @Sendable in await provider().flatMap { SabrBootstrap.decodeBase64URL($0, maxBytes: SabrBootstrap.maxPoTokenBytes) } }
            },
            sleep: { try await Task.sleep(for: .milliseconds($0)) }
        )
    }

    init(
        bootstrap: SabrBootstrap,
        startTimeMs: Int64,
        session: URLSession,
        maxRequestsWithoutProgress: Int,
        latePoToken: (@Sendable () async -> Data?)?,
        sleep: @escaping @Sendable (Int64) async throws -> Void
    ) {
        self.bootstrap = bootstrap
        self.startTimeMs = startTimeMs
        self.session = session
        self.maxRequestsWithoutProgress = max(1, maxRequestsWithoutProgress)
        self.latePoToken = latePoToken
        self.sleep = sleep
    }

    /// Cookie-less and cache-less: googlevideo needs neither
    public static let defaultSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 20
        return URLSession(configuration: config)
    }()

    /// Streams to the end of the track, awaiting `onChunk` for each chunk in order: no request goes out while it runs.
    /// An error it throws stops the stream and comes back unchanged, never retried
    public func run(_ onChunk: (SabrChunk) async throws -> Void) async throws {
        try await SabrStreamSession(self).run(onChunk)
    }
}

/// A GVS PoToken minted while the stream runs; waited for at most 30 s
final class SabrLatePoToken: Sendable {
    private struct State {
        /// nil until minting ends; then the token, or nil if none came
        var value: Data??
        var waiters: [Int: CheckedContinuation<Data?, Error>] = [:]
        var nextWaiterId = 0
    }

    private let state: OSAllocatedUnfairLock<State>
    private let task: Task<Void, Never>

    init(timeoutMs: Int64 = 30_000, provider: @escaping @Sendable () async -> Data?) {
        let state = OSAllocatedUnfairLock(initialState: State())
        self.state = state
        task = Task {
            let value = await Self.race(timeoutMs, provider)
            let token = value.flatMap { $0.isEmpty || $0.count > SabrBootstrap.maxPoTokenBytes ? nil : $0 }
            let waiters = state.withLock { state in
                state.value = .some(token)
                defer { state.waiters = [:] }
                return Array(state.waiters.values)
            }
            for waiter in waiters { waiter.resume(returning: token) }
        }
    }

    var isReady: Bool { state.withLock { $0.value != nil } }

    /// The token, or nil at the timeout; throws `CancellationError` as soon as the caller is cancelled
    func value() async throws -> Data? {
        let id = state.withLock { state in
            state.nextWaiterId += 1
            return state.nextWaiterId
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data?, Error>) in
                let ready: Result<Data?, Error>? = state.withLock { state in
                    if case .some(let token) = state.value { return .success(token) }
                    if Task.isCancelled { return .failure(CancellationError()) }
                    state.waiters[id] = continuation
                    return nil
                }
                if let ready { continuation.resume(with: ready) }
            }
        } onCancel: {
            state.withLock { $0.waiters.removeValue(forKey: id) }?.resume(throwing: CancellationError())
        }
    }

    func cancel() { task.cancel() }

    /// The provider's answer or nil at the timeout or on cancellation, without waiting for a provider that ignores it
    private static func race(_ timeoutMs: Int64, _ provider: @escaping @Sendable () async -> Data?) async -> Data? {
        // The waiting continuation, or the answer that came before it
        let slot = OSAllocatedUnfairLock<(waiting: CheckedContinuation<Data?, Never>?, answer: Data??)>(initialState: (nil, nil))
        let finish: @Sendable (Data?) -> Void = { value in
            slot.withLock { slot -> CheckedContinuation<Data?, Never>? in
                guard slot.answer == nil else { return nil }
                slot.answer = .some(value)
                defer { slot.waiting = nil }
                return slot.waiting
            }?.resume(returning: value)
        }
        let work = Task { finish(await provider()) }
        let timer = Task {
            try? await Task.sleep(for: .milliseconds(timeoutMs))
            finish(nil)
        }
        defer {
            work.cancel()
            timer.cancel()
        }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let answer: Data?? = slot.withLock { slot in
                    if slot.answer == nil { slot.waiting = continuation }
                    return slot.answer
                }
                if case .some(let value) = answer { continuation.resume(returning: value) }
            }
        } onCancel: {
            finish(nil)
        }
    }
}

/// One run of `SabrAudioStream`, ported from innertubex's `SabrMediaStream` (audio only, no playback clock)
final class SabrStreamSession {
    enum Limits {
        static let maxRequestCount = 10_000
        static let maxBackoffMs: Int64 = 30_000
        static let maxResponseMediaBytes: Int64 = 64 * 1024 * 1024
        static let maxHeaderDiagnostics = 128
        static let maxPendingSegments = 1024
        static let maxContextCount = 64
        static let maxContextValueBytes = 64 * 1024
        static let maxContextBytes = 256 * 1024
        static let maxPlaybackCookieBytes = 64 * 1024
        /// Tick-to-millisecond rounding can move the opening boundary by a millisecond
        static let startTimeToleranceMs: Int64 = 1
        static let trackEndDrainMs: Int64 = 100
        /// Bounds the wait for out-of-order opening segments
        static let openingReorderWaitMs: Int64 = 250
        static let minDurationToleranceMs: Int64 = 2000
        static let maxHeartbeatIntervalMs: Int64 = 60_000
        static let maxTransientRetries = 5
        static let maxConsecutiveRedirects = 5
        static let retryBaseDelayMs: Int64 = 250
        static let retryMaxDelayMs: Int64 = 5000
        static let transientStatuses: Set<Int> = [408, 425, 429, 500, 502, 503, 504]
        /// Bind a late token before networks that enforce attestation at 90 to 100 s of media
        static let lateTokenMediaLimitMs: Int64 = 80_000
        static let keepExistingContext = 2
        static let protectionAccepted = 1
        static let protectionPending = 2
        static let protectionRequired = 3
        static let maxOmittedProtectionPending = 5
    }

    final class ResponseState {
        let requestPlayerTimeMs: Int64
        var responseBytes: Int64 = 0
        var initializationReceived = false
        var initSegmentCount = 0
        var responseRedirected = false
        var selectedHeaderSequences: [Int] = []
        var unselectedHeaderCount = 0
        var protectionStatus: Int?
        var protectionMaxRetries: Int?
        var terminalProtection = false
        var pendingMediaBySequence: [Int: SabrSegment] = [:]
        var firstNewSegmentHeader: SabrMediaHeader?
        var lastNewSegmentHeader: SabrMediaHeader?
        var newSegmentsBytes: Int64 = 0
        var newSegmentCount = 0
        var openingDeadline: ContinuousClock.Instant?
        var trackEndDeadline: ContinuousClock.Instant?

        init(requestPlayerTimeMs: Int64) {
            self.requestPlayerTimeMs = requestPlayerTimeMs
        }
    }

    let bootstrap: SabrBootstrap
    let session: URLSession
    let maxRequestsWithoutProgress: Int
    let sleep: @Sendable (Int64) async throws -> Void
    let selectedFormat: SabrFormatId
    let initialPlayerTimeMs: Int64
    let latePoToken: SabrLatePoToken?

    var requestNumber = 0
    var poToken: Data?
    var retryWithToken = false
    var streamingURL = ""
    var playerTimeMs: Int64
    var initialization: SabrFormatInitialization?
    var initSegmentEmitted = false
    /// End of the last delivered chunk's bytes; nil when it carried no byte offset
    var deliveredRangeEnd: Int64?
    var playbackCookie: [UInt8]?
    var targetAudioReadaheadMs: Int64 = 0
    var minAudioReadaheadMs: Int64 = 0
    var maxTimeSinceLastRequestMs: Int64 = 0
    var lastRequestStarted = ContinuousClock.now
    var bufferedRanges: [SabrBufferedRange] = []
    var firstBufferedSegment: SabrMediaHeader?
    var backoffTimeMs: Int64 = 0
    var requestsWithoutProgress = 0
    var ended = false
    var firstSequenceNumber: Int?
    var lastSequenceNumber: Int?
    var seekStartEstablished = false
    var consecutiveTransientFailures = 0
    var transientRetryCount = 0
    var consecutiveRedirects = 0
    var cumulativeMediaBytes: Int64 = 0
    var cumulativeStreamBytes: Int64 = 0
    var cumulativeSegmentCount = 0
    var protectionPending = false
    var protectionRetryCount = 0
    var protectionRetryLimit: Int?
    var omittedAllowancePending = false
    var omittedProtectionPendingCount = 0
    var contexts: [Int: SabrContext] = [:]
    var contextOrder: [Int] = []
    var activeContextTypes: Set<Int> = []
    var retainedContextBytes = 0
    lazy var processor = SabrUmpProcessor(
        maxResponseMediaBytes: Limits.maxResponseMediaBytes,
        shouldCollectMedia: { [unowned self] header in
            header.formatId.matches(selectedFormat) && (header.videoId == nil || header.videoId == bootstrap.videoId)
        },
        shouldDiscardMedia: { [unowned self] header in
            !header.isInitSegment && isAlreadyEmitted(header.sequenceNumber)
        }
    )

    init(_ stream: SabrAudioStream) {
        bootstrap = stream.bootstrap
        session = stream.session
        maxRequestsWithoutProgress = stream.maxRequestsWithoutProgress
        sleep = stream.sleep
        selectedFormat = stream.bootstrap.audioFormatId
        initialPlayerTimeMs = min(max(0, stream.startTimeMs), max(0, stream.bootstrap.durationMs - 1))
        playerTimeMs = initialPlayerTimeMs
        poToken = stream.bootstrap.poToken
        latePoToken = stream.bootstrap.poToken == nil ? stream.latePoToken.map { SabrLatePoToken(provider: $0) } : nil
    }

    /// Reported to googlevideo only once the caller has the init segment, so a retry never skips one it lacks
    var initialized: Bool { initialization != nil && initSegmentEmitted }

    var expectedDurationMs: Int64 {
        if let duration = initialization?.durationMs, duration > 0 { return duration }
        return bootstrap.durationMs
    }

    var hasReachedFinalSequence: Bool {
        guard let end = initialization?.endSegmentNumber, let last = lastSequenceNumber else { return false }
        return last >= end
    }

    func isAlreadyEmitted(_ sequence: Int) -> Bool {
        if seekStartEstablished, let first = firstSequenceNumber, sequence < first { return true }
        guard let first = firstSequenceNumber, let last = lastSequenceNumber else { return false }
        return sequence >= first && sequence <= last
    }

    /// An error from the caller's `onChunk`, kept apart from transfer failures so it is never retried
    private struct CallbackFailure: Error {
        let error: Error
    }

    func run(_ onChunk: (SabrChunk) async throws -> Void) async throws {
        do {
            try await stream { chunk in
                do {
                    try await onChunk(chunk)
                } catch {
                    throw CallbackFailure(error: error)
                }
            }
        } catch let failure as CallbackFailure {
            throw failure.error
        }
    }

    private func stream(_ onChunk: (SabrChunk) async throws -> Void) async throws {
        guard SabrBootstrap.isAllowedStreamingURL(bootstrap.serverAbrStreamingUrl) else {
            throw SabrError("SABR streaming URL is not an HTTPS googlevideo endpoint")
        }
        streamingURL = bootstrap.serverAbrStreamingUrl
        defer { latePoToken?.cancel() }
        SwiftyTubeLog.debug("SABR: opened \(bootstrap) from \(initialPlayerTimeMs)ms")

        while retryWithToken
            || (!ended && !hasReachedFinalSequence
                && (initialization?.endSegmentNumber != nil || playerTimeMs < expectedDurationMs)) {
            retryWithToken = false
            try Task.checkCancellation()
            if poToken == nil, let latePoToken,
               latePoToken.isReady || (requestNumber > 0 && playerTimeMs - initialPlayerTimeMs >= Limits.lateTokenMediaLimitMs) {
                poToken = try await latePoToken.value()
                try Task.checkCancellation()
            }
            guard requestNumber < Limits.maxRequestCount else {
                throw SabrError("SABR exceeded \(Limits.maxRequestCount) requests")
            }
            if backoffTimeMs > 0 {
                let backoff = min(backoffTimeMs, Limits.maxBackoffMs)
                backoffTimeMs = 0
                try await sleep(maxTimeSinceLastRequestMs > 0 ? min(backoff, remainingHeartbeatMs) : backoff)
            }
            _ = try await executeNextRequest(onChunk)
        }

        if protectionPending {
            throw SabrError("SABR stream protection remains pending", kind: .attestationRequired)
        }
        try validateCompleteStream()
        SwiftyTubeLog.debug(
            "SABR: finished after \(requestNumber) requests, \(cumulativeSegmentCount) segments, "
                + "\(cumulativeMediaBytes) bytes, \(transientRetryCount) retries"
        )
    }

    /// Time left before googlevideo expects the next request
    private var remainingHeartbeatMs: Int64 {
        let interval = maxTimeSinceLastRequestMs > 0 ? min(maxTimeSinceLastRequestMs, Limits.maxHeartbeatIntervalMs) : Limits.maxHeartbeatIntervalMs
        let deadline = lastRequestStarted.advanced(by: .milliseconds(interval))
        let remaining = ContinuousClock.now.duration(to: deadline)
        return max(0, remaining.components.seconds * 1000 + remaining.components.attoseconds / 1_000_000_000_000_000)
    }

    // MARK: - Requests

    /// True when the loop should go round again without further checks
    private func executeNextRequest(_ onChunk: (SabrChunk) async throws -> Void) async throws -> Bool {
        let requestPlayerTimeMs = playerTimeMs
        let requestBody = SabrProtoCodec.encodeRequest(bootstrap, SabrProtoCodec.RequestState(
            playerTimeMs: requestPlayerTimeMs,
            initialized: initialized,
            bufferedRanges: bufferedRanges,
            playbackCookie: playbackCookie,
            contexts: contextOrder.compactMap { contexts[$0] },
            activeContextTypes: activeContextTypes,
            poToken: poToken
        ))
        lastRequestStarted = .now
        let number = requestNumber
        requestNumber += 1
        guard let url = URL(string: Self.withRequestNumber(streamingURL, number)) else {
            throw SabrError("Invalid SABR streaming URL")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = Data(requestBody)
        request.httpShouldHandleCookies = false
        request.timeoutInterval = 20
        request.setValue("application/x-protobuf", forHTTPHeaderField: "Content-Type")
        request.setValue("application/vnd.yt-ump", forHTTPHeaderField: "Accept")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if let userAgent = bootstrap.userAgent { request.setValue(userAgent, forHTTPHeaderField: "User-Agent") }
        if let origin = bootstrap.origin {
            request.setValue(origin, forHTTPHeaderField: "Origin")
            request.setValue("\(origin)/", forHTTPHeaderField: "Referer")
        }

        let responseBody: SabrResponseBody
        let response: HTTPURLResponse
        do {
            (responseBody, response) = try await SabrResponseBody.open(request, session: session)
        } catch {
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            return try await handleTransportError(error)
        }
        return try await handleResponse(responseBody, response, number: number, requestPlayerTimeMs: requestPlayerTimeMs, onChunk)
    }

    private func handleResponse(
        _ body: SabrResponseBody,
        _ response: HTTPURLResponse,
        number: Int,
        requestPlayerTimeMs: Int64,
        _ onChunk: (SabrChunk) async throws -> Void
    ) async throws -> Bool {
        guard (200 ... 299).contains(response.statusCode) else {
            body.cancel()
            return try await handleHTTPFailure(response)
        }
        guard (response.value(forHTTPHeaderField: "Content-Type") ?? "").hasPrefix("application/vnd.yt-ump") else {
            body.cancel()
            throw SabrError("Unexpected SABR content type")
        }

        processor.resetForNextResponse()
        let state = ResponseState(requestPlayerTimeMs: requestPlayerTimeMs)
        let bodyFailure = try await readResponseBody(body, state, onChunk)
        if bodyFailure == nil {
            consecutiveTransientFailures = 0
            if !state.responseRedirected { consecutiveRedirects = 0 }
        }
        recordEmittedSegments(state)
        updateProtectionState(state)
        logResponse(number, state)

        if poToken == nil, let latePoToken {
            let shouldRetry = isProtectionStopping(state) || (state.newSegmentCount == 0 && !ended && !state.responseRedirected)
            if latePoToken.isReady || shouldRetry, let supplied = try await latePoToken.value() {
                poToken = supplied
                protectionRetryCount = 0
                protectionRetryLimit = nil
                omittedProtectionPendingCount = 0
                if shouldRetry {
                    SwiftyTubeLog.notice("SABR: retrying with a late PoToken")
                    ended = false
                    retryWithToken = true
                    return true
                }
            }
        }

        try validateProtectionAfterResponse(state)
        if let bodyFailure {
            return try await handleTransportError(bodyFailure)
        }
        if state.newSegmentCount == 0, !ended {
            try handleNoProgressResponse(state)
        }
        return false
    }

    private func handleHTTPFailure(_ response: HTTPURLResponse) async throws -> Bool {
        let status = response.statusCode
        guard Limits.transientStatuses.contains(status), consecutiveTransientFailures < Limits.maxTransientRetries else {
            throw SabrError("SABR request failed with HTTP \(status)", kind: .httpStatus, httpStatus: status)
        }
        consecutiveTransientFailures += 1
        transientRetryCount += 1
        SwiftyTubeLog.notice("SABR: HTTP \(status) is transient; retry \(consecutiveTransientFailures)/\(Limits.maxTransientRetries)")
        try await sleep(Self.retryAfterMs(response.value(forHTTPHeaderField: "Retry-After")) ?? retryDelayMs)
        return true
    }

    /// A `Retry-After` in seconds as a delay within the retry bounds; seconds are clamped before scaling
    static func retryAfterMs(_ header: String?) -> Int64? {
        guard let seconds = header.flatMap({ Int64($0.trimmingCharacters(in: .whitespaces)) }) else { return nil }
        let bounded = min(max(seconds, 0), Limits.retryMaxDelayMs / 1000)
        return min(max(bounded * 1000, Limits.retryBaseDelayMs), Limits.retryMaxDelayMs)
    }

    private var retryDelayMs: Int64 {
        min(Limits.retryBaseDelayMs << Int64(max(0, consecutiveTransientFailures - 1)), Limits.retryMaxDelayMs)
    }

    private func handleTransportError(_ error: Error) async throws -> Bool {
        guard Self.isTransport(error), !ended, !hasReachedFinalSequence,
              initialization?.endSegmentNumber != nil || playerTimeMs < expectedDurationMs,
              consecutiveTransientFailures < Limits.maxTransientRetries else {
            throw Self.sanitized(error)
        }
        consecutiveTransientFailures += 1
        transientRetryCount += 1
        let code = (error as? URLError)?.code.rawValue ?? 0
        SwiftyTubeLog.notice(
            "SABR: transport error \(code) is transient; retry \(consecutiveTransientFailures)/\(Limits.maxTransientRetries)"
        )
        try await sleep(retryDelayMs)
        return true
    }

    static func isTransport(_ error: Error) -> Bool {
        if let urlError = error as? URLError { return urlError.code != .cancelled }
        return (error as NSError).domain == NSPOSIXErrorDomain
    }

    /// URLError descriptions can carry the signed URL, so only the code survives
    static func sanitized(_ error: Error) -> Error {
        if error is SabrError || error is CancellationError { return error }
        if let urlError = error as? URLError {
            if urlError.code == .cancelled { return CancellationError() }
            return SabrError("SABR transport failed (URLError \(urlError.code.rawValue))", kind: .transport)
        }
        return SabrError("SABR transport failed (\(type(of: error)))", kind: .transport)
    }

    // MARK: - Reading a response

    /// Returns a transport failure to retry after the bytes that did arrive are accounted for
    private func readResponseBody(
        _ body: SabrResponseBody,
        _ state: ResponseState,
        _ onChunk: (SabrChunk) async throws -> Void
    ) async throws -> Error? {
        var drainTimedOut = false
        do {
            reading: while !state.terminalProtection {
                if ended || (state.newSegmentCount > 0 && hasReachedFinalSequence), state.trackEndDeadline == nil {
                    state.trackEndDeadline = .now.advanced(by: .milliseconds(Limits.trackEndDrainMs))
                }
                if hasPendingOpening(state), state.openingDeadline == nil {
                    state.openingDeadline = .now.advanced(by: .milliseconds(Limits.openingReorderWaitMs))
                }
                let opening = hasPendingOpening(state) ? state.openingDeadline : nil
                let trackEnd = ended || (state.newSegmentCount > 0 && hasReachedFinalSequence) ? state.trackEndDeadline : nil
                let deadline = [opening, trackEnd].compactMap { $0 }.min()

                switch await body.next(until: deadline) {
                case .timeout:
                    if let trackEnd, trackEnd <= .now {
                        drainTimedOut = true
                        break reading
                    }
                    try await emitReadyMediaSegments(state, establishFromMinimum: true, onChunk)
                case .end:
                    break reading
                case .failure(let error):
                    throw error
                case .data(let data):
                    state.responseBytes += Int64(data.count)
                    var events: [SabrEvent] = []
                    try processor.feed([UInt8](data)) { events.append($0) }
                    for event in events {
                        try await processEvent(event, state, onChunk)
                        if state.terminalProtection { break }
                    }
                }
            }
            if state.terminalProtection || ended || drainTimedOut { body.cancel() }
            if !state.terminalProtection {
                if !drainTimedOut { try processor.finish() }
                try await emitReadyMediaSegments(state, establishFromMinimum: true, onChunk)
            }
            if !state.terminalProtection, let gap = state.pendingMediaBySequence.keys.min() {
                throw SabrError("SABR segment sequence gap: expected \((lastSequenceNumber ?? -1) + 1), received \(gap)")
            }
            return nil
        } catch {
            body.cancel()
            // The caller's own error goes back as it is, even a URLError
            if error is CallbackFailure { throw error }
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            guard Self.isTransport(error) else { throw error }
            return error
        }
    }

    private func logResponse(_ number: Int, _ state: ResponseState) {
        var message = "SABR request #\(number): playerTime=\(state.requestPlayerTimeMs)ms, segments=\(state.newSegmentCount)"
            + " (total \(cumulativeSegmentCount)), mediaBytes=\(state.newSegmentsBytes), responseBytes=\(state.responseBytes)"
        if let status = state.protectionStatus { message += ", protection=\(status)" }
        if backoffTimeMs > 0 { message += ", backoff=\(backoffTimeMs)ms" }
        if requestsWithoutProgress > 0 { message += ", noProgressRequests=\(requestsWithoutProgress)" }
        let notable = (state.protectionStatus ?? 0) >= Limits.protectionPending || state.newSegmentCount == 0
            || transientRetryCount > 0 || backoffTimeMs > 0
        if notable { SwiftyTubeLog.notice(message) } else { SwiftyTubeLog.debug(message) }
    }

    /// Port of innertubex's `withRequestNumber`: sets `rn`, keeping the rest of the URL as it is
    static func withRequestNumber(_ url: String, _ number: Int) -> String {
        let fragmentStart = url.firstIndex(of: "#") ?? url.endIndex
        let base = url[..<fragmentStart]
        let fragment = url[fragmentStart...]
        guard let queryStart = base.firstIndex(of: "?") else { return "\(base)?rn=\(number)\(fragment)" }
        var params = base[base.index(after: queryStart)...]
            .split(separator: "&", omittingEmptySubsequences: true)
            .filter { $0 != "rn" && !$0.hasPrefix("rn=") }
        params.append("rn=\(number)")
        return "\(base[..<queryStart])?\(params.joined(separator: "&"))\(fragment)"
    }
}
