//
//  SabrProxy+HTTP.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation
import Network

extension SabrProxy {
    struct HTTPRequest: Equatable {
        var method: String
        var path: String
        var range: String?

        init(head: String) {
            let lines = head.components(separatedBy: "\r\n")
            let parts = lines.first?.split(separator: " ") ?? []
            method = parts.first.map(String.init) ?? ""
            path = parts.count > 1 ? String(parts[1]) : ""
            range = lines.dropFirst()
                .first { $0.lowercased().hasPrefix("range:") }
                .map { String($0.dropFirst(6)).trimmingCharacters(in: .whitespaces) }
        }
    }

    enum RangeRequest: Equatable {
        case full
        case partial(ClosedRange<Int64>)
        case unsatisfiable
    }

    /// One `bytes=` range; anything else asks for the whole file
    static func parseRange(_ header: String?, total: Int64) -> RangeRequest {
        guard let header, header.lowercased().hasPrefix("bytes=") else { return .full }
        let spec = header.dropFirst(6)
        guard !spec.contains(","), let dash = spec.firstIndex(of: "-") else { return .full }
        let first = spec[..<dash].trimmingCharacters(in: .whitespaces)
        let last = spec[spec.index(after: dash)...].trimmingCharacters(in: .whitespaces)
        if first.isEmpty {
            guard let suffix = Int64(last) else { return .full }
            guard suffix > 0, total > 0 else { return .unsatisfiable }
            return .partial(max(0, total - suffix) ... total - 1)
        }
        guard let start = Int64(first), start >= 0 else { return .full }
        guard start < total else { return .unsatisfiable }
        if last.isEmpty { return .partial(start ... total - 1) }
        guard let end = Int64(last), end >= start else { return .full }
        return .partial(start ... min(end, total - 1))
    }

    nonisolated func serve(_ connection: NWConnection) {
        let task = Task { await self.handle(connection) }
        connection.stateUpdateHandler = { state in
            switch state {
            case .failed, .cancelled:
                task.cancel()
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    /// Answers requests one after another on a kept-alive connection
    private nonisolated func handle(_ connection: NWConnection) async {
        defer { connection.cancel() }
        var buffer = Data()
        while !Task.isCancelled {
            guard let head = await Self.readHead(connection, buffer: &buffer),
                  await respond(to: HTTPRequest(head: head), on: connection) else { return }
        }
    }

    /// False when the connection must close
    private nonisolated func respond(to request: HTTPRequest, on connection: NWConnection) async -> Bool {
        guard request.method == "GET" || request.method == "HEAD", let trackId = await trackId(forPath: request.path) else {
            return await Self.reply(connection, status: "404 Not Found")
        }
        let description: (totalLength: Int64, mimeType: String)?
        do {
            description = try await describe(trackId: trackId)
        } catch {
            SwiftyTubeLog.notice("SABR proxy: track \(trackId) failed to start: \(error.localizedDescription)")
            return await Self.reply(connection, status: "502 Bad Gateway")
        }
        guard let (total, mimeType) = description else {
            return await Self.reply(connection, status: "404 Not Found")
        }

        var headers = ["Content-Type": mimeType, "Accept-Ranges": "bytes"]
        let status: String
        let range: ClosedRange<Int64>
        switch Self.parseRange(request.range, total: total) {
        case .full:
            status = "200 OK"
            range = 0 ... total - 1
        case .partial(let partial):
            status = "206 Partial Content"
            range = partial
            headers["Content-Range"] = "bytes \(partial.lowerBound)-\(partial.upperBound)/\(total)"
        case .unsatisfiable:
            headers["Content-Range"] = "bytes */\(total)"
            return await Self.reply(connection, status: "416 Range Not Satisfiable", headers: headers)
        }
        headers["Content-Length"] = String(range.upperBound - range.lowerBound + 1)
        guard (try? await Self.send(connection, Self.head(status, headers))) != nil else { return false }
        if request.method == "HEAD" { return true }

        guard let readerId = await addReader(trackId: trackId) else { return false }
        var position = range.lowerBound
        do {
            while position <= range.upperBound {
                let limit = Int(min(256 * 1024, range.upperBound - position + 1))
                let data = try await read(trackId: trackId, readerId: readerId, at: position, limit: limit)
                try await Self.send(connection, data)
                position += Int64(data.count)
            }
        } catch {
            await removeReader(trackId: trackId, readerId: readerId)
            if !(error is CancellationError), !(error is NWError) {
                SwiftyTubeLog.notice("SABR proxy: stopped at byte \(position): \(error.localizedDescription)")
            }
            // A short body tells the player to reconnect from where it got to
            return false
        }
        await removeReader(trackId: trackId, readerId: readerId)
        return true
    }

    /// A header whose name or value holds a control character is left out rather than written
    static func head(_ status: String, _ headers: [String: String]) -> Data {
        var text = "HTTP/1.1 \(status)\r\n"
        for (name, value) in headers.sorted(by: { $0.key < $1.key })
        where SabrBootstrap.isPlainHeaderValue(name) && SabrBootstrap.isPlainHeaderValue(value) {
            text += "\(name): \(value)\r\n"
        }
        text += "Connection: keep-alive\r\n\r\n"
        return Data(text.utf8)
    }

    private static func reply(_ connection: NWConnection, status: String, headers: [String: String] = [:]) async -> Bool {
        var headers = headers
        headers["Content-Length"] = "0"
        return (try? await send(connection, head(status, headers))) != nil
    }

    /// The request head, keeping any bytes after it in `buffer`; nil when the client is gone
    private static func readHead(_ connection: NWConnection, buffer: inout Data) async -> String? {
        let separator = Data("\r\n\r\n".utf8)
        while true {
            if let end = buffer.range(of: separator) {
                let head = String(bytes: buffer[..<end.lowerBound], encoding: .utf8) ?? ""
                buffer = Data(buffer[end.upperBound...])
                return head
            }
            guard buffer.count < 64 * 1024, let data = await receive(connection) else { return nil }
            buffer.append(data)
        }
    }

    private static func receive(_ connection: NWConnection) async -> Data? {
        await withCheckedContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, isComplete, error in
                if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                } else if isComplete || error != nil {
                    continuation.resume(returning: nil)
                } else {
                    continuation.resume(returning: Data())
                }
            }
        }
    }

    private static func send(_ connection: NWConnection, _ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            })
        }
    }
}
