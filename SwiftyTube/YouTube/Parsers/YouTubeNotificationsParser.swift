//
//  YouTubeNotificationsParser.swift
//  SwiftyTube
//
//  Created by 686udjie on 10/12/2026.
//

import Foundation

/// The inbox (`FEnotifications_inbox` browse page) and bell count (`notification/get_unseen_count`)
public enum YouTubeNotificationsParser: Sendable {
    /// Every notification in the response, in order, and the token for older ones
    public static func page(in page: JSONNode) -> YouTubeNotificationsPage {
        var items: [YouTubeNotification] = []
        var seen = Set<String>()
        var continuation: String?
        func add(_ row: JSONNode?, section: String?) {
            guard var item = row.flatMap(notification(from:)), seen.insert(item.id).inserted else { return }
            item.section = section
            items.append(item)
        }
        page.forEach([
            "multiPageMenuNotificationSectionRenderer", "notificationRenderer", "continuationItemRenderer"
        ]) { row, name in
            switch name {
            case 0:
                // Visited before its items, so each keeps the heading it's under
                let title = row["notificationSectionTitle"]?.text
                for entry in row["items"].elements { add(entry["notificationRenderer"], section: title) }
            case 1: add(row, section: nil)
            default: continuation = row.at("continuationEndpoint", "continuationCommand", "token")?.string ?? continuation
            }
            return true
        }
        return YouTubeNotificationsPage(items: items, continuation: continuation)
    }

    /// How many notifications you haven't seen; nil when the response has no count
    public static func unseenCount(in page: JSONNode) -> Int? {
        page["unseenCount"]?.intOrText ?? page["actions"].elements
            .compactMap { $0.at("updateNotificationsUnseenCountAction", "unseenCount")?.intOrText }.first
    }

    static func notification(from row: JSONNode) -> YouTubeNotification? {
        guard let message = row["shortMessage"]?.text, !message.isEmpty else { return nil }
        let endpoint = row["navigationEndpoint"]
        let click = row["recordClickEndpoint"].flatMap(clickRequest(in:))
        let menu = row["contextualMenu"].map(menuActions(in:))
        return YouTubeNotification(
            // No relative time in the fallback: "2 hours ago" ages, and a changed id alerts again
            id: row["notificationId"]?.string ?? row["notificationId"]?.int.map(String.init)
                ?? [message, click].compactMap { $0 }.joined(separator: "|"),
            message: message,
            sentTimeText: row["sentTimeText"]?.text,
            avatarURL: row["thumbnail"]?.thumbnailURLWithScheme,
            thumbnailURL: row["videoThumbnail"]?.thumbnailURLWithScheme,
            isRead: row["read"]?.bool ?? false,
            target: endpoint.flatMap { target(in: $0) },
            webURL: endpoint.flatMap(webURL(in:)),
            clickRequest: click,
            hideRequest: menu?.hide,
            optOuts: menu?.optOuts.isEmpty == false ? menu?.optOuts : nil
        )
    }

    /// The row's ⋮ menu: the request that hides it, and each "Turn off all from …"
    static func menuActions(in menu: JSONNode) -> (hide: String?, optOuts: [YouTubeNotification.OptOut]) {
        var hide: String?
        var optOuts: [YouTubeNotification.OptOut] = []
        for item in menu.at("menuRenderer", "items").elements {
            guard let service = item["menuServiceItemRenderer"], let endpoint = service["serviceEndpoint"] else { continue }
            if let optOut = endpoint["notificationOptOutEndpoint"],
               let serialized = optOut["serializedOptOut"]?.string, !serialized.isEmpty {
                optOuts.append(.init(
                    title: optOut["optOutText"]?.text ?? service["text"]?.text ?? "Turn off notifications",
                    serializedOptOut: serialized,
                    recordRequest: optOut["serializedRecordInteractionsRequest"]?.string
                ))
            } else if let record = endpoint["recordNotificationInteractionsEndpoint"],
                      record["actions"].elements.contains(where: { $0["hideEnclosingAction"] != nil }) {
                hide = clickRequest(in: endpoint)
            }
        }
        return (hide, optOuts)
    }

    /// The `serializedInteractionsRequest` of a `recordClickEndpoint`'s `recordNotificationInteractionsEndpoint`
    static func clickRequest(in endpoint: JSONNode) -> String? {
        let request = endpoint.firstString("serializedInteractionsRequest")
            ?? endpoint.firstString("serializedRecordNotificationInteractionsRequest")
        return request?.isEmpty == false ? request : nil
    }

    /// Where a `navigationEndpoint` goes; commands wrapped in others (`commandExecutorCommand`) are searched too
    public static func target(in endpoint: JSONNode, depth: Int = 0) -> YouTubeNotification.Target? {
        if let watch = endpoint["watchEndpoint"], let videoId = watch["videoId"]?.string {
            return .video(videoId: videoId, startSeconds: watch["startTimeSeconds"]?.intOrText)
        }
        if let videoId = endpoint.at("reelWatchEndpoint", "videoId")?.string {
            return .short(videoId: videoId)
        }
        if let browse = endpoint["browseEndpoint"], let browseId = browse["browseId"]?.string {
            return .browse(browseId: browseId, params: browse["params"]?.string)
        }
        if let url = endpoint.at("urlEndpoint", "url")?.string {
            return .url(url)
        }
        guard depth < 6 else { return nil }
        for (key, value) in endpoint.members where key != "commandMetadata" {
            for child in value.isObject ? [value] : Array(value.elements) {
                if let found = target(in: child, depth: depth + 1) { return found }
            }
        }
        return nil
    }

    /// (title, body) for a system notification, parsed from YouTube's English text; nil if no sender leads
    public static func banner(for notification: YouTubeNotification) -> (title: String, body: String)? {
        let isShort = if case .short = notification.target { true } else { false }
        // Earliest match wins; on a tie the first listed does, so " posted: " beats " posted "
        let phrases: [(phrase: String, label: String)] = [
            (" uploaded: ", isShort ? "New Short: " : "New video: "),
            (" posted: ", "New post: "),
            (" posted ", "New post: "),
            (" is live now: ", "Live now: "),
            (" is live: ", "Live now: "),
            (" premiering now: ", "Premiering now: "),
            (" replied: ", "Replied: "),
            (" mentioned you: ", "Mentioned you: ")
        ]
        let message = notification.message
        var match: (range: Range<String.Index>, label: String)?
        for (phrase, label) in phrases {
            guard let range = message.range(of: phrase) else { continue }
            if let found = match, found.range.lowerBound <= range.lowerBound { continue }
            match = (range, label)
        }
        guard let match else { return nil }
        let title = message[..<match.range.lowerBound].trimmingCharacters(in: .whitespaces)
        var rest = message[match.range.upperBound...].trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty, !rest.isEmpty else { return nil }
        // A post comes quoted: posted "Text…"
        let quotes: Set<Character> = ["\"", "\u{201C}", "\u{201D}"]
        if rest.count > 1, let first = rest.first, let last = rest.last, quotes.contains(first), quotes.contains(last) {
            rest = String(rest.dropFirst().dropLast())
        }
        return (title, match.label + rest)
    }

    /// Where a resolved youtube.com link (`navigation/resolve_url`) goes
    public static func target(inResolved json: JSONNode) -> YouTubeNotification.Target? {
        json["endpoint"].flatMap { target(in: $0) }
    }

    /// The endpoint's own `webCommandMetadata.url`; a nested command's only when it has none
    static func webURL(in endpoint: JSONNode) -> String? {
        let own = endpoint.at("commandMetadata", "webCommandMetadata", "url")?.string
        let path = own?.isEmpty == false ? own : endpoint
            .first("webCommandMetadata") { $0["url"]?.string?.isEmpty == false }?["url"]?.string
        return path.map { $0.hasPrefix("http") ? $0 : "https://www.youtube.com" + ($0.hasPrefix("/") ? "" : "/") + $0 }
    }
}
