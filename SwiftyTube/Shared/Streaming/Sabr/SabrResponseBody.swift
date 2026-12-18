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

    private let lock = NSLock()
    private var task: URLSessionDataTask?
    private var cancelled = false
    private var responseContinuation: CheckedContinuation<HTTPURLResponse, Error>?
    private var pieces: [Data] = []
    private var finished: Piece?
    private var waiter: (id: Int, continuation: CheckedContinuation<Piece, Never>)?
    private var nextWaiterId = 0

    /// Sends `request` and waits for the response head
    static func open(_ request: URLRequest, session: URLSession) async throws -> (SabrResponseBody, HTTPURLResponse) {
        let body = SabrResponseBody()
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
                    body.lock.withLock { body.responseContinuation = nil }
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

    /// The next piece of the body, or `.timeout` once `deadline` passes
    func next(until deadline: ContinuousClock.Instant? = nil) async -> Piece {
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Piece, Never>) in
                lock.lock()
                if !pieces.isEmpty {
                    let piece = pieces.removeFirst()
                    lock.unlock()
                    continuation.resume(returning: .data(piece))
                    return
                }
                if let finished {
                    lock.unlock()
                    continuation.resume(returning: finished)
                    return
                }
                if Task.isCancelled {
                    lock.unlock()
                    continuation.resume(returning: .failure(CancellationError()))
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

    /// Stops the transfer; a pending `next` gets `.failure`
    func cancel() {
        let task = lock.withLock {
            cancelled = true
            return self.task
        }
        task?.cancel()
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
        let continuation: CheckedContinuation<Piece, Never>? = lock.withLock {
            if let waiter {
                self.waiter = nil
                return waiter.continuation
            }
            pieces.append(data)
            return nil
        }
        continuation?.resume(returning: .data(data))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let (responseContinuation, waiting, ending) = lock.withLock {
            let ending: Piece
            if let error {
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
