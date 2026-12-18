//
//  SabrResponseBodyTests.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite("SABR response body")
struct SabrResponseBodyTests {
    /// A POST to a fresh host that answers with `pieces`
    private func open(_ pieces: [[UInt8]], maxQueuedBytes: Int = SabrResponseBody.defaultMaxQueuedBytes) async throws -> SabrResponseBody {
        let host = "rr\(UInt32.random(in: 1 ... 999_999))---sn-body.googlevideo.com"
        SabrStub.register(host: host) { _, _ in SabrStub.Reply(pieces: pieces) }
        defer { SabrStub.unregister(host: host) }
        var request = URLRequest(url: try #require(URL(string: "https://\(host)/videoplayback")))
        request.httpMethod = "POST"
        request.httpBody = Data([0])
        let (body, response) = try await SabrResponseBody.open(request, session: SabrStub.makeSession(), maxQueuedBytes: maxQueuedBytes)
        #expect(response.statusCode == 200)
        return body
    }

    private var past: ContinuousClock.Instant { .now.advanced(by: .seconds(-1)) }

    /// Calls `next` with a passed deadline until it gives something other than `.timeout`; never takes queued data
    private func pollPastDeadline(_ body: SabrResponseBody, times: Int = 40) async -> [SabrResponseBody.Piece] {
        var seen: [SabrResponseBody.Piece] = []
        for _ in 0 ..< times {
            let piece = await body.next(until: past)
            seen.append(piece)
            if case .timeout = piece {
                try? await Task.sleep(for: .milliseconds(5))
                continue
            }
            break
        }
        return seen
    }

    private func isData(_ piece: SabrResponseBody.Piece) -> Bool {
        if case .data = piece { return true }
        return false
    }

    @Test("A passed deadline times out even with data queued; before it, queued data comes back at once")
    func deadlineWithQueuedData() async throws {
        let pieces: [[UInt8]] = [[1, 2, 3], [4, 5], [6, 7, 8, 9]]
        let body = try await open(pieces)
        let polled = await pollPastDeadline(body)
        #expect(!polled.contains(where: isData))

        var bytes: [UInt8] = []
        reading: while true {
            switch await body.next(until: .now.advanced(by: .seconds(10))) {
            case .data(let data): bytes += data
            case .end: break reading
            case .timeout, .failure:
                Issue.record("Expected data, then the end")
                break reading
            }
        }
        #expect(bytes == pieces.flatMap { $0 })
    }

    @Test("A cancelled reader gets cancellation, not the data or ending already buffered")
    func cancellationBeforeBufferedData() async throws {
        let body = try await open([[1, 2, 3], [4, 5, 6]])
        _ = await pollPastDeadline(body)
        let reading = Task { () -> SabrResponseBody.Piece in
            try? await Task.sleep(for: .seconds(30))
            return await body.next()
        }
        reading.cancel()
        guard case .failure(let error) = await reading.value else {
            Issue.record("Expected a failure")
            return
        }
        #expect(error is CancellationError)
    }

    @Test("Once cancelled, a body hands out no data: what was queued is dropped and what comes later is ignored")
    func noDataAfterCancel() async throws {
        let session = SabrStub.makeSession()
        let task = session.dataTask(with: try #require(URL(string: "https://rr1---sn-body.googlevideo.com/videoplayback")))
        defer { task.cancel() }

        let queued = SabrResponseBody(maxQueuedBytes: 1024)
        queued.urlSession(session, dataTask: task, didReceive: Data([1, 2, 3]))
        queued.cancel()
        queued.urlSession(session, dataTask: task, didReceive: Data([4, 5]))
        queued.urlSession(session, task: task, didCompleteWithError: nil)
        guard case .failure(let error) = await queued.next() else {
            Issue.record("Expected the cancellation")
            return
        }
        #expect(error is CancellationError)

        // A reader waiting before the cancel, or arriving after it, gets the failure rather than the data that follows
        let waited = SabrResponseBody(maxQueuedBytes: 1024)
        let reading = Task { await waited.next() }
        waited.cancel()
        waited.urlSession(session, dataTask: task, didReceive: Data([6]))
        guard case .failure(let waitedError) = await reading.value else {
            Issue.record("Expected the cancellation")
            return
        }
        #expect(waitedError is CancellationError)
    }

    /// Records the tasks a session creates, which `allTasks` leaves out until they are resumed
    private final class TaskRecorder: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        let created = TestGate()
        private let lock = NSLock()
        private var recorded: [URLSessionTask] = []

        var tasks: [URLSessionTask] { lock.withLock { recorded } }

        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            lock.withLock { recorded.append(task) }
            created.open()
        }
    }

    @Test("A body cancelled before its request starts cancels the task it made instead of leaving it suspended")
    func cancelledBeforeStart() async throws {
        let recorder = TaskRecorder()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SabrStub.self]
        let session = URLSession(configuration: config, delegate: recorder, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: try #require(URL(string: "https://rr1---sn-body.googlevideo.com/videoplayback")))
        request.httpMethod = "POST"
        let opening = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await SabrResponseBody.open(request, session: session)
        }
        await #expect(throws: CancellationError.self) { _ = try await opening.value }
        #expect(await recorder.created.wait())
        let task = try #require(recorder.tasks.first)
        #expect(task.state != .suspended)
    }

    @Test("Data past the queue budget cancels the transfer with a SABR error and is not kept")
    func queueBudget() async throws {
        let pieces = (1 ... 3).map { [UInt8](repeating: UInt8($0), count: 6) }
        let body = try await open(pieces, maxQueuedBytes: 10)
        let polled = await pollPastDeadline(body, times: 400)
        #expect(!polled.contains(where: isData))
        guard case .failure(let error) = polled.last else {
            Issue.record("Expected the budget failure")
            return
        }
        #expect((error as? SabrError)?.kind == .transport)
        #expect((error as? SabrError)?.message.contains("outran its reader") == true)
        // Nothing queued survives, and the failure stands after the cancelled transfer ends
        guard case .failure(let again) = await body.next() else {
            Issue.record("Expected the failure again")
            return
        }
        #expect(again is SabrError)
    }
}
