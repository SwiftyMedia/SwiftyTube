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
    public static func page(in json: [String: Any]) -> YouTubeNotificationsPage {
        var items: [YouTubeNotification] = []
        var seen = Set<String>()
        var continuation: String?
        YouTubeFeedParser.walk(json) { renderer, key in
            switch key {
            case "multiPageMenuNotificationSectionRenderer":
                // Visited before its items, so each keeps the heading it's under
                let title = InnerTubeDecode.runsTextTolerant(renderer["notificationSectionTitle"])
                for entry in renderer["items"] as? [[String: Any]] ?? [] {
                    guard let child = entry["notificationRenderer"] as? [String: Any],
                          var item = notification(from: child), seen.insert(item.id).inserted else { continue }
                    item.section = title
                    items.append(item)
                }
            case "notificationRenderer":
                guard let item = notification(from: renderer), seen.insert(item.id).inserted else { return }
                items.append(item)
            case "continuationItemRenderer":
                continuation = InnerTubeDecode.string(
                    at: ["continuationEndpoint", "continuationCommand", "token"], in: renderer
                ) ?? continuation
            default:
                break
            }
        }
        return YouTubeNotificationsPage(items: items, continuation: continuation)
    }

    /// How many notifications you haven't seen; nil when the response has no count
    public static func unseenCount(in json: [String: Any]) -> Int? {
        if let count = InnerTubeDecode.intFromStringOrInt(json["unseenCount"]) {
            return count
        }
        for action in json["actions"] as? [[String: Any]] ?? [] {
            if let count = InnerTubeDecode.intFromStringOrInt(
                InnerTubeDecode.value(at: ["updateNotificationsUnseenCountAction", "unseenCount"], in: action)
            ) {
                return count
            }
        }
        return nil
    }

    static func notification(from renderer: [String: Any]) -> YouTubeNotification? {
        guard let message = InnerTubeDecode.runsTextTolerant(renderer["shortMessage"]), !message.isEmpty else { return nil }
        let endpoint = renderer["navigationEndpoint"] as? [String: Any]
        let sentTimeText = InnerTubeDecode.runsTextTolerant(renderer["sentTimeText"])
        let click = (renderer["recordClickEndpoint"] as? [String: Any]).flatMap { clickRequest(in: $0) }
        // No relative time in the fallback: "2 hours ago" ages, and a changed id alerts again
        let id = (renderer["notificationId"] as? String)
            ?? InnerTubeDecode.intFromStringOrInt(renderer["notificationId"]).map(String.init)
            ?? [message, click].compactMap { $0 }.joined(separator: "|")
        let menu = menuActions(in: renderer["contextualMenu"] as? [String: Any] ?? [:])
        return YouTubeNotification(
            id: id,
            message: message,
            sentTimeText: sentTimeText,
            avatarURL: InnerTubeDecode.thumbnailURLWithScheme(renderer["thumbnail"]),
            thumbnailURL: InnerTubeDecode.thumbnailURLWithScheme(renderer["videoThumbnail"]),
            isRead: renderer["read"] as? Bool ?? false,
            target: endpoint.flatMap { target(in: $0) },
            webURL: endpoint.flatMap { webURL(in: $0) },
            clickRequest: click,
            hideRequest: menu.hide,
            optOuts: menu.optOuts.isEmpty ? nil : menu.optOuts
        )
    }

    /// The row's ⋮ menu: the request that hides it, and each "Turn off all from …"
    static func menuActions(in menu: [String: Any]) -> (hide: String?, optOuts: [YouTubeNotification.OptOut]) {
        var hide: String?
        var optOuts: [YouTubeNotification.OptOut] = []
        for item in InnerTubeDecode.array(at: ["menuRenderer", "items"], in: menu) ?? [] {
            guard let service = item["menuServiceItemRenderer"] as? [String: Any],
                  let endpoint = service["serviceEndpoint"] as? [String: Any] else { continue }
            if let optOut = endpoint["notificationOptOutEndpoint"] as? [String: Any],
               let serialized = optOut["serializedOptOut"] as? String, !serialized.isEmpty {
                let title = InnerTubeDecode.runsTextTolerant(optOut["optOutText"])
                    ?? InnerTubeDecode.runsTextTolerant(service["text"]) ?? "Turn off notifications"
                optOuts.append(.init(
                    title: title,
                    serializedOptOut: serialized,
                    recordRequest: optOut["serializedRecordInteractionsRequest"] as? String
                ))
            } else if let record = endpoint["recordNotificationInteractionsEndpoint"] as? [String: Any],
                      (record["actions"] as? [[String: Any]])?.contains(where: { $0["hideEnclosingAction"] != nil }) == true {
                hide = clickRequest(in: endpoint)
            }
        }
        return (hide, optOuts)
    }

    /// The `serializedInteractionsRequest` of a `recordClickEndpoint`'s `recordNotificationInteractionsEndpoint`
    static func clickRequest(in endpoint: [String: Any]) -> String? {
        var found: String?
        YouTubeFeedParser.walk(endpoint) { node, _ in
            guard found == nil else { return }
            found = node["serializedInteractionsRequest"] as? String
                ?? node["serializedRecordNotificationInteractionsRequest"] as? String
        }
        return found.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Where a `navigationEndpoint` goes; commands wrapped in others (`commandExecutorCommand`) are searched too
    public static func target(in endpoint: [String: Any], depth: Int = 0) -> YouTubeNotification.Target? {
        if let watch = endpoint["watchEndpoint"] as? [String: Any], let videoId = watch["videoId"] as? String {
            return .video(videoId: videoId, startSeconds: InnerTubeDecode.intFromStringOrInt(watch["startTimeSeconds"]))
        }
        if let videoId = InnerTubeDecode.string(at: ["reelWatchEndpoint", "videoId"], in: endpoint) {
            return .short(videoId: videoId)
        }
        if let browse = endpoint["browseEndpoint"] as? [String: Any], let browseId = browse["browseId"] as? String {
            return .browse(browseId: browseId, params: browse["params"] as? String)
        }
        if let url = InnerTubeDecode.string(at: ["urlEndpoint", "url"], in: endpoint) {
            return .url(url)
        }
        guard depth < 6 else { return nil }
        for (key, value) in endpoint where key != "commandMetadata" {
            let nested = (value as? [String: Any]).map { [$0] } ?? (value as? [[String: Any]]) ?? []
            for child in nested {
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
    public static func target(inResolved json: [String: Any]) -> YouTubeNotification.Target? {
        (json["endpoint"] as? [String: Any]).flatMap { target(in: $0) }
    }

    /// The endpoint's own `webCommandMetadata.url`; a nested command's only when it has none
    static func webURL(in endpoint: [String: Any]) -> String? {
        var found = InnerTubeDecode.string(at: ["commandMetadata", "webCommandMetadata", "url"], in: endpoint)
            .flatMap { $0.isEmpty ? nil : $0 }
        if found == nil {
            YouTubeFeedParser.walk(endpoint) { node, key in
                guard found == nil, key == "webCommandMetadata", let path = node["url"] as? String, !path.isEmpty else { return }
                found = path
            }
        }
        return found.map { $0.hasPrefix("http") ? $0 : "https://www.youtube.com" + ($0.hasPrefix("/") ? "" : "/") + $0 }
    }
}
