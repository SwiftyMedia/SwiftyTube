//
//  SabrResponseBody.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation

/// One SABR POST whose body is read piece by piece as it arrives; HTTP redirects are refused
final class SabrResponseBody: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    enum Piece {
        case data(Data)
        case end
        case failure(Error)
        case timeout
    }

    /// Bytes that may wait for the reader; the proxy can hold the reader while googlevideo keeps sending
    static let defaultMaxQueuedBytes = 16 * 1024 * 1024

    private let lock = NSLock()
    private let maxQueuedBytes: Int
    private var task: URLSessionDataTask?
    private var cancelled = false
    private var responseContinuation: CheckedContinuation<HTTPURLResponse, Error>?
    private var pieces: [Data] = []
    private var queuedBytes = 0
    private var finished: Piece?
    private var waiter: (id: Int, continuation: CheckedContinuation<Piece, Never>)?
    private var nextWaiterId = 0

    init(maxQueuedBytes: Int) {
        self.maxQueuedBytes = maxQueuedBytes
    }

    /// Sends `request` and waits for the response head
    static func open(
        _ request: URLRequest,
        session: URLSession,
        maxQueuedBytes: Int = defaultMaxQueuedBytes
    ) async throws -> (SabrResponseBody, HTTPURLResponse) {
        let body = SabrResponseBody(maxQueuedBytes: maxQueuedBytes)
        let response = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<HTTPURLResponse, Error>) in
                let task = session.dataTask(with: request)
                task.delegate = body
                let wasCancelled = body.lock.withLock {
                    body.responseContinuation = continuation
                    body.task = task
                    return body.cancelled
                }
                if wasCancelled {
                    // Never started, but the task holds the body as its delegate until it is cancelled
                    body.lock.withLock {
                        body.responseContinuation = nil
                        body.task = nil
                    }
                    task.cancel()
                    continuation.resume(throwing: CancellationError())
                    return
                }
                task.resume()
            }
        } onCancel: {
            body.cancel()
        }
        return (body, response)
    }

    /// The next piece of the body, or `.timeout` once `deadline` passes, even with data queued
    func next(until deadline: ContinuousClock.Instant? = nil) async -> Piece {
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Piece, Never>) in
                lock.lock()
                if Task.isCancelled {
                    lock.unlock()
                    continuation.resume(returning: .failure(CancellationError()))
                    return
                }
                if !pieces.isEmpty {
                    if let deadline, deadline <= .now {
                        lock.unlock()
                        continuation.resume(returning: .timeout)
                        return
                    }
                    let piece = pieces.removeFirst()
                    queuedBytes -= piece.count
                    lock.unlock()
                    continuation.resume(returning: .data(piece))
                    return
                }
                if let finished {
                    lock.unlock()
                    continuation.resume(returning: finished)
                    return
                }
                // A passed deadline never waits, so data landing now stays queued for the next call
                if let deadline, deadline <= .now {
                    lock.unlock()
                    continuation.resume(returning: .timeout)
                    return
                }
                nextWaiterId += 1
                let id = nextWaiterId
                waiter = (id, continuation)
                lock.unlock()
                if let deadline {
                    Task { [weak self] in
                        try? await Task.sleep(until: deadline, clock: .continuous)
                        self?.resumeWaiter(.timeout, id: id)
                    }
                }
            }
        } onCancel: {
            cancel()
            resumeWaiter(.failure(CancellationError()))
        }
    }

    /// Stops the transfer: queued data is dropped, and a pending or later `next` gets `.failure`
    func cancel() {
        let (task, waiting) = lock.withLock {
            cancelled = true
            pieces = []
            queuedBytes = 0
            // An earlier failure, such as the over-budget one, stands
            if finished == nil { finished = .failure(CancellationError()) }
            defer { waiter = nil }
            return (self.task, waiter?.continuation)
        }
        task?.cancel()
        waiting?.resume(returning: .failure(CancellationError()))
    }

    private func resumeWaiter(_ piece: Piece, id: Int? = nil) {
        let continuation: CheckedContinuation<Piece, Never>? = lock.withLock {
            guard let waiter, id == nil || waiter.id == id else { return nil }
            self.waiter = nil
            return waiter.continuation
        }
        continuation?.resume(returning: piece)
    }

    // MARK: - URLSessionDataDelegate

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let continuation = lock.withLock {
            defer { responseContinuation = nil }
            return responseContinuation
        }
        if let http = response as? HTTPURLResponse {
            continuation?.resume(returning: http)
            completionHandler(.allow)
        } else {
            continuation?.resume(throwing: URLError(.badServerResponse))
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        var overBudget = false
        let continuation: CheckedContinuation<Piece, Never>? = lock.withLock {
            guard finished == nil else { return nil }
            if let waiter {
                self.waiter = nil
                return waiter.continuation
            }
            guard data.count <= maxQueuedBytes - queuedBytes else {
                // Nothing over the budget stays in memory; the reader gets the failure next
                pieces = []
                queuedBytes = 0
                finished = .failure(SabrError("SABR response outran its reader by over \(maxQueuedBytes) bytes", kind: .transport))
                overBudget = true
                return nil
            }
            pieces.append(data)
            queuedBytes += data.count
            return nil
        }
        continuation?.resume(returning: .data(data))
        if overBudget { cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let (responseContinuation, waiting, ending) = lock.withLock {
            let ending: Piece
            if let finished {
                // The over-budget failure stands
                ending = finished
            } else if let error {
                ending = .failure((error as? URLError)?.code == .cancelled && cancelled ? CancellationError() : error)
            } else {
                ending = .end
            }
            finished = ending
            defer {
                self.responseContinuation = nil
                self.waiter = nil
            }
            return (self.responseContinuation, waiter?.continuation, ending)
        }
        if let responseContinuation {
            responseContinuation.resume(throwing: error ?? URLError(.badServerResponse))
        }
        waiting?.resume(returning: ending)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        // The 3xx itself comes back as the response, which the stream rejects
        completionHandler(nil)
    }
}
