//
//  InnerTubeClient+SharedReads.swift
//  SwiftyTube
//
//  Created by 686udjie on 23/12/2026.
//

import Foundation

/// A running `browse`, `search` or `next` request and everyone waiting for it
struct SharedRead {
    /// Only requests that match on all of this get the same answer
    struct Key: Hashable {
        var endpoint: String
        var client: YouTubeClient
        var body: Data
    }

    var key: Key
    var task: Task<Void, Never>
    var callers: [Int: CheckedContinuation<JSONNode, any Error>] = [:]
}

extension InnerTubeClient {
    /// Endpoints that change nothing on YouTube; sending any other one forgets the running reads
    private static let readEndpoints: Set<String> = [
        "browse", "search", "next", "player", "guide", "att/get", "navigation/resolve_url", "get_transcript", "get_panel",
        "account/account_menu", "account/accounts_list", "music/get_queue", "music/get_search_suggestions",
        "reel/reel_watch_sequence", "notification/get_unseen_count", "live_chat/get_live_chat", "live_chat/get_live_chat_replay"
    ]

    static func changesAccount(_ endpoint: String) -> Bool { !readEndpoints.contains(endpoint) }

    /// `postNode`, sent once for everyone who asks for the same thing while it runs. Nothing is kept afterwards
    func sharedNode(endpoint: String, body: [String: Any], client: YouTubeClient?) async throws -> JSONNode {
        // The error `URLSession` gives a cancelled caller, which the apps check for
        if Task.isCancelled { throw URLError(.cancelled) }
        let key = SharedRead.Key(
            endpoint: endpoint,
            client: client ?? config.defaultClient,
            body: try JSONSerialization.data(withJSONObject: body, options: .sortedKeys)
        )
        let running = joinableReads[key]
        if running != nil { SwiftyTubeLog.debug("[HTTP] joined a running \(endpoint) \(Self.bodyDiagnostics(body))") }
        let read = running ?? startRead(key, body: body)
        lastReadNumber += 1
        let caller = lastReadNumber
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { sharedReads[read]?.callers[caller] = $0 }
        } onCancel: {
            Task { await self.leaveRead(read, caller: caller) }
        }
    }

    /// Callers already waiting still get their answer; later ones ask YouTube again
    func forgetRunningReads() {
        joinableReads.removeAll()
    }

    private func startRead(_ key: SharedRead.Key, body: [String: Any]) -> Int {
        lastReadNumber += 1
        let read = lastReadNumber
        // Runs once this actor is free, so the first caller is waiting by then
        let task = Task {
            let answer: Result<JSONNode, any Error>
            do {
                answer = .success(try await postNode(endpoint: key.endpoint, body: body, client: key.client))
            } catch {
                answer = .failure(error)
            }
            endRead(read)?.callers.values.forEach { $0.resume(with: answer) }
        }
        sharedReads[read] = SharedRead(key: key, task: task)
        joinableReads[key] = read
        return read
    }

    private func leaveRead(_ read: Int, caller: Int) {
        guard let continuation = sharedReads[read]?.callers.removeValue(forKey: caller) else { return }
        continuation.resume(throwing: URLError(.cancelled))
        if sharedReads[read]?.callers.isEmpty == true { endRead(read)?.task.cancel() }
    }

    @discardableResult
    private func endRead(_ read: Int) -> SharedRead? {
        guard let ended = sharedReads.removeValue(forKey: read) else { return nil }
        // After a change the same request may be running again under another number
        if joinableReads[ended.key] == read { joinableReads[ended.key] = nil }
        return ended
    }
}
