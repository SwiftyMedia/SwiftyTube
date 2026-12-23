//
//  InnerTubeClient+Inbox.swift
//  SwiftyTube
//
//  Created by 686udjie on 10/12/2026.
//

import Foundation

// The bell: inbox, unread count, read marks; needs a signed-in WEB client, parsed by `YouTubeNotificationsParser`
public extension InnerTubeClient {
    /// The inbox as youtube.com's bell loads it, the `FEnotifications_inbox` browse page. Pass a page's `continuation` for older ones
    func notificationMenuNode(
        continuation: String? = nil,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> JSONNode {
        let client = client ?? .web
        var body: [String: Any] = ["context": contextDict(client: client, locale: locale)]
        if let continuation {
            body["continuation"] = continuation
        } else {
            body["browseId"] = "FEnotifications_inbox"
        }
        return try await postNode(endpoint: "browse", body: body, client: client)
    }

    @available(*, deprecated, renamed: "notificationMenuNode")
    func notificationMenu(
        continuation: String? = nil,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> [String: Any] {
        try await notificationMenuNode(continuation: continuation, client: client, locale: locale).dictionary ?? [:]
    }

    /// How many notifications are new since the inbox was last opened
    func unseenNotificationCountNode(
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> JSONNode {
        let client = client ?? .web
        let body: [String: Any] = ["context": contextDict(client: client, locale: locale)]
        return try await postNode(endpoint: "notification/get_unseen_count", body: body, client: client)
    }

    @available(*, deprecated, renamed: "unseenNotificationCountNode")
    func unseenNotificationCount(
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> [String: Any] {
        try await unseenNotificationCountNode(client: client, locale: locale).dictionary ?? [:]
    }

    /// "Turn off all from …" in a notification's menu: stops that channel's (or that kind of) notifications
    func optOutOfNotifications(
        _ optOut: YouTubeNotification.OptOut,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> [String: Any] {
        let client = client ?? .web
        var body: [String: Any] = [
            "context": contextDict(client: client, locale: locale),
            "serializedOptOut": optOut.serializedOptOut
        ]
        if let record = optOut.recordRequest { body["serializedRecordInteractionsRequest"] = record }
        return try await post(endpoint: "notification/opt_out", body: body, client: client, retryPolicy: .singleAttempt)
    }

    /// Replays a notification's `clickRequest` (marks it read) or `hideRequest` (hides it), as youtube.com does
    func recordNotificationClick(
        _ request: String,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> [String: Any] {
        let client = client ?? .web
        let context = contextDict(client: client, locale: locale)
        let path = "notification/record_interactions"
        do {
            let body: [String: Any] = ["context": context, "serializedRecordNotificationInteractionsRequest": request]
            return try await post(endpoint: path, body: body, client: client, retryPolicy: .singleAttempt)
        } catch let refused as InnerTubeError {
            guard case .httpError(statusCode: 400, _) = refused else { throw refused }
            // The web client renames the endpoint's field; send it under its own name if that's refused
            SwiftyTubeLog.info("record_interactions refused the web field name; retrying with the endpoint's")
            let body: [String: Any] = ["context": context, "serializedInteractionsRequest": request]
            do {
                return try await post(endpoint: path, body: body, client: client, retryPolicy: .singleAttempt)
            } catch {
                // The first refusal is the one worth reporting
                throw refused
            }
        }
    }
}
