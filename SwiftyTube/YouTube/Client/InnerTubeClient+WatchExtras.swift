//
//  InnerTubeClient+WatchExtras.swift
//  SwiftyTube
//
//  Created by 686udjie on 21/12/2026.
//

import Foundation

public extension InnerTubeClient {
    /// The videos and channels shown over a video's last seconds; empty when its creator added none
    func endScreen(videoId: String) async throws -> [YouTubeEndScreenElement] {
        await primeVisitorData()
        // The web and VR clients leave it out
        let response: PlayerResponse = try await playerResponse(videoId: videoId, client: .iOS)
        return response.endscreen?.elements ?? []
    }

    /// A video's cards with the times they're announced at, which YouTube only gives to guests
    func timedInfoCards(videoId: String) async throws -> [YouTubeInfoCard] {
        YouTubeWatchParser.infoCards(in: try await guest().nextNode(videoId: videoId, client: .web))
    }

    /// When an upcoming stream or premiere starts and its "Notify me" button; nil once it has started
    func upcomingEvent(videoId: String) async throws -> YouTubeUpcomingEvent? {
        await primeVisitorData()
        async let app: PlayerResponse = playerResponse(videoId: videoId, client: .iOS)
        // Only the account's own client knows whether the reminder is on
        let account: PlayerResponse? = auth.sapisid == nil
            ? nil
            : try? await playerResponse(videoId: videoId, client: .web)
        if let event = account?.playabilityStatus?.upcomingEvent, event.addParams != nil { return event }
        return try await app.playabilityStatus?.upcomingEvent
    }

    /// Asks YouTube to notify this account when an upcoming video starts, or takes that back. Signed-in only
    func setUpcomingReminder(_ event: YouTubeUpcomingEvent, isOn: Bool) async throws {
        guard let params = isOn ? event.addParams : event.removeParams, !params.isEmpty else {
            throw InnerTubeError.decodingFailed
        }
        let body: [String: Any] = ["context": contextDict(client: nil, locale: nil), "params": params]
        let action = isOn ? "add" : "remove"
        _ = try await post(
            endpoint: "notification/\(action)_upcoming_event_reminder",
            body: body,
            client: nil,
            retryPolicy: .singleAttempt
        )
    }

    /// The video and times behind a youtube.com/clip link; nil when it isn't one or was deleted
    func clip(url: String) async throws -> YouTubeClip? {
        YouTubeWatchParser.clip(inResolved: try await resolveURLNode(url))
    }
}
