//
//  YouTubeNotification.swift
//  SwiftyTube
//
//  Created by 686udjie on 10/12/2026.
//

import Foundation

/// One entry in YouTube's notification inbox, the list behind the bell
public struct YouTubeNotification: Sendable, Hashable, Identifiable, Codable {
    public let id: String
    /// "Channel uploaded: Title", "@someone replied: …"
    public var message: String
    /// "2 hours ago"
    public var sentTimeText: String?
    /// Who it's from
    public var avatarURL: String?
    /// The video or post it's about
    public var thumbnailURL: String?
    public var isRead: Bool
    /// What tapping it opens; nil when the notification links nowhere this knows
    public var target: Target?
    /// The same place on youtube.com, for when `target` has no screen; `resolveURL` maps it back to a target
    public var webURL: String?
    /// What YouTube's own click sends; replaying it marks the notification read there too
    public var clickRequest: String?
    /// The inbox heading it's under, such as "Important" or "More notifications"; nil on later pages, which continue the last
    public var section: String?
    /// What the row menu's "Hide this notification" sends; `recordNotificationClick` replays it
    public var hideRequest: String?
    /// The row menu's "Turn off all from …" choices
    public var optOuts: [OptOut]?

    /// One "Turn off all from …" choice; `optOutOfNotifications` sends it
    public struct OptOut: Sendable, Hashable, Codable {
        /// "Turn off all from Channel", "Turn off all recommendation notifications"
        public var title: String
        public var serializedOptOut: String
        public var recordRequest: String?

        public init(title: String, serializedOptOut: String, recordRequest: String? = nil) {
            self.title = title
            self.serializedOptOut = serializedOptOut
            self.recordRequest = recordRequest
        }
    }

    public enum Target: Sendable, Hashable, Codable {
        case video(videoId: String, startSeconds: Int?)
        case short(videoId: String)
        /// A channel (`UC…`), playlist (`VL…`), post (`FEpost_detail`) or other browse page
        case browse(browseId: String, params: String?)
        case url(String)
    }

    public init(
        id: String,
        message: String,
        sentTimeText: String? = nil,
        avatarURL: String? = nil,
        thumbnailURL: String? = nil,
        isRead: Bool = false,
        target: Target? = nil,
        webURL: String? = nil,
        clickRequest: String? = nil,
        section: String? = nil,
        hideRequest: String? = nil,
        optOuts: [OptOut]? = nil
    ) {
        self.id = id
        self.message = message
        self.sentTimeText = sentTimeText
        self.avatarURL = avatarURL
        self.thumbnailURL = thumbnailURL
        self.isRead = isRead
        self.target = target
        self.webURL = webURL
        self.clickRequest = clickRequest
        self.section = section
        self.hideRequest = hideRequest
        self.optOuts = optOuts
    }
}

/// A page of the inbox
public struct YouTubeNotificationsPage: Sendable {
    public var items: [YouTubeNotification]
    /// Pass to `notificationMenu(continuation:)` for older ones
    public var continuation: String?

    public init(items: [YouTubeNotification], continuation: String?) {
        self.items = items
        self.continuation = continuation
    }
}
