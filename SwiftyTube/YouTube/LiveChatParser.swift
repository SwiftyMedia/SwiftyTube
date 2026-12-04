//
//  LiveChatParser.swift
//  SwiftyTube
//
//  Created by 686udjie on 04/12/2026.
//

import Foundation

/// Parses `live_chat/get_live_chat` and `get_live_chat_replay` responses and
/// finds the chat in `/next`.
public enum LiveChatParser {
    /// Where the chat starts, from a `/next` response: live chat while the
    /// video is broadcasting, chat replay for finished streams and
    /// premieres. Nil when the video has no chat.
    public static func source(inNext json: [String: Any]) -> LiveChatSource? {
        var source: LiveChatSource?
        YouTubeFeedParser.walk(json) { renderer, key in
            guard source == nil, key == "liveChatRenderer" else { return }
            let continuations = renderer["continuations"] as? [[String: Any]] ?? []
            guard let token = continuations.lazy.compactMap({ continuationAndTimeout(from: $0)?.token }).first
            else { return }
            source = LiveChatSource(continuation: token, isReplay: renderer["isReplay"] as? Bool ?? false)
        }
        return source
    }

    /// Why a stream has no chat ("Chat is disabled for this live stream."),
    /// from a `/next` response.
    public static func unavailableMessage(inNext json: [String: Any]) -> String? {
        var message: String?
        YouTubeFeedParser.walk(json) { renderer, key in
            guard message == nil, key == "conversationBarRenderer" else { return }
            message = InnerTubeDecode.runsTextTolerant(InnerTubeDecode.value(
                at: ["availabilityMessage", "messageRenderer", "text"], in: renderer
            ))
        }
        return message
    }

    public static func page(in json: [String: Any]) -> LiveChatPage {
        guard let chat = InnerTubeDecode.dict(
            at: ["continuationContents", "liveChatContinuation"], in: json
        ) else {
            // No chat object at all: the stream (and its chat) has ended.
            return LiveChatPage()
        }

        let next = (chat["continuations"] as? [[String: Any]] ?? [])
            .lazy.compactMap(continuationAndTimeout(from:)).first

        var page = LiveChatPage(
            actions: (chat["actions"] as? [[String: Any]] ?? []).compactMap(action(from:)),
            continuation: next?.token,
            pollInterval: next?.timeout,
            viewOptions: viewOptions(in: chat)
        )
        readActionPanel(chat["actionPanel"] as? [String: Any], into: &page)
        return page
    }

    public static func replayPage(in json: [String: Any]) -> LiveChatReplayPage {
        guard let chat = InnerTubeDecode.dict(
            at: ["continuationContents", "liveChatContinuation"], in: json
        ) else {
            return LiveChatReplayPage()
        }

        var page = LiveChatReplayPage(viewOptions: viewOptions(in: chat))
        for wrapper in chat["continuations"] as? [[String: Any]] ?? [] {
            if let token = InnerTubeDecode.string(at: ["liveChatReplayContinuationData", "continuation"], in: wrapper) {
                page.continuation = token
            } else if let token = InnerTubeDecode.string(at: ["playerSeekContinuationData", "continuation"], in: wrapper) {
                page.seekContinuation = token
            }
        }

        // Each entry wraps the actions that happened at one point in the video.
        for entry in chat["actions"] as? [[String: Any]] ?? [] {
            guard let replay = entry["replayChatItemAction"] as? [String: Any],
                  let offsetMs = InnerTubeDecode.intFromStringOrInt(replay["videoOffsetTimeMsec"]) else { continue }
            let offset = TimeInterval(offsetMs) / 1000
            for inner in replay["actions"] as? [[String: Any]] ?? [] {
                if let action = action(from: inner) {
                    page.items.append(LiveChatReplayItem(offset: offset, action: action))
                }
            }
        }
        page.items.sort { $0.offset < $1.offset }
        return page
    }

    /// The message echoed back by `live_chat/send_message`, if any.
    public static func sentMessage(in json: [String: Any]) -> LiveChatMessage? {
        for entry in json["actions"] as? [[String: Any]] ?? [] {
            if case .add(let message)? = action(from: entry) { return message }
        }
        return nil
    }

    // MARK: - Actions

    static func action(from entry: [String: Any]) -> LiveChatAction? {
        if let add = entry["addChatItemAction"] as? [String: Any],
           let item = add["item"] as? [String: Any] {
            return message(from: item).map(LiveChatAction.add)
        }
        if let replace = entry["replaceChatItemAction"] as? [String: Any],
           let target = replace["targetItemId"] as? String,
           let item = replace["replacementItem"] as? [String: Any],
           let message = message(from: item) {
            return .replace(id: target, with: message)
        }
        if let remove = entry["removeChatItemAction"] as? [String: Any],
           let target = remove["targetItemId"] as? String {
            return .remove(id: target)
        }
        if let deleted = entry["markChatItemAsDeletedAction"] as? [String: Any],
           let target = deleted["targetItemId"] as? String {
            return .markDeleted(id: target, text: InnerTubeDecode.runsTextTolerant(deleted["deletedStateMessage"]))
        }
        if let deleted = entry["markChatItemsByAuthorAsDeletedAction"] as? [String: Any],
           let channelId = deleted["externalChannelId"] as? String {
            return .markAuthorDeleted(
                channelId: channelId,
                text: InnerTubeDecode.runsTextTolerant(deleted["deletedStateMessage"])
            )
        }
        return nil
    }

    // MARK: - Messages

    static func message(from item: [String: Any]) -> LiveChatMessage? {
        if let renderer = item["liveChatTextMessageRenderer"] as? [String: Any] {
            return base(renderer, kind: .text)
        }
        if let renderer = item["liveChatPaidMessageRenderer"] as? [String: Any] {
            return base(renderer, kind: .superChat(
                amount: InnerTubeDecode.runsTextTolerant(renderer["purchaseAmountText"]) ?? "",
                headerColor: color(renderer["headerBackgroundColor"]),
                bodyColor: color(renderer["bodyBackgroundColor"])
            ))
        }
        if let renderer = item["liveChatPaidStickerRenderer"] as? [String: Any] {
            let sticker = (renderer["sticker"] as? [String: Any])
                .flatMap { InnerTubeDecode.thumbnailURLTolerant($0) }
                .map(absoluteURL)
            return base(renderer, kind: .superSticker(
                amount: InnerTubeDecode.runsTextTolerant(renderer["purchaseAmountText"]) ?? "",
                stickerURL: sticker,
                backgroundColor: color(renderer["backgroundColor"])
            ))
        }
        if let renderer = item["liveChatMembershipItemRenderer"] as? [String: Any] {
            // Milestones put "Member for 6 months" in the primary text and
            // the chat message in `message`; new members only have a subtext.
            let header = InnerTubeDecode.runsTextTolerant(renderer["headerPrimaryText"])
                ?? InnerTubeDecode.runsTextTolerant(renderer["headerSubtext"])
            return base(renderer, kind: .membership(header: header))
        }
        if let renderer = item["liveChatSponsorshipsGiftPurchaseAnnouncementRenderer"] as? [String: Any] {
            let header = InnerTubeDecode.dict(at: ["header", "liveChatSponsorshipsHeaderRenderer"], in: renderer) ?? [:]
            guard var message = base(header, kind: .membershipGift(
                header: InnerTubeDecode.runsTextTolerant(header["primaryText"])
            ), id: renderer["id"] as? String) else { return nil }
            if let channelId = renderer["authorExternalChannelId"] as? String {
                message.authorChannelId = channelId
            }
            if let time = timestamp(renderer["timestampUsec"]) {
                message.timestamp = time
            }
            return message
        }
        if let renderer = item["liveChatSponsorshipsGiftRedemptionAnnouncementRenderer"] as? [String: Any] {
            return base(renderer, kind: .membershipGift(header: nil))
        }
        if let renderer = item["liveChatViewerEngagementMessageRenderer"] as? [String: Any] {
            return base(renderer, kind: .system)
        }
        if let renderer = item["liveChatModeChangeMessageRenderer"] as? [String: Any] {
            guard let id = renderer["id"] as? String else { return nil }
            let title = InnerTubeDecode.runsTextTolerant(renderer["text"]) ?? ""
            let detail = InnerTubeDecode.runsTextTolerant(renderer["subtext"]) ?? ""
            let text = [title, detail].filter { !$0.isEmpty }.joined(separator: " · ")
            return LiveChatMessage(id: id, kind: .system, runs: [.text(text)], timestamp: timestamp(renderer["timestampUsec"]))
        }
        // Placeholders, tickers and banners aren't messages.
        return nil
    }

    private static func base(
        _ renderer: [String: Any],
        kind: LiveChatMessage.Kind,
        id overrideId: String? = nil
    ) -> LiveChatMessage? {
        guard let id = overrideId ?? renderer["id"] as? String else { return nil }
        return LiveChatMessage(
            id: id,
            kind: kind,
            authorName: InnerTubeDecode.runsTextTolerant(renderer["authorName"]) ?? "",
            authorChannelId: renderer["authorExternalChannelId"] as? String,
            authorPhotoURL: (renderer["authorPhoto"] as? [String: Any])
                .flatMap { InnerTubeDecode.thumbnailURLTolerant($0) },
            badges: badges(renderer["authorBadges"]),
            runs: runs(renderer["message"]),
            timestamp: timestamp(renderer["timestampUsec"])
        )
    }

    static func runs(_ message: Any?) -> [LiveChatRun] {
        guard let message = message as? [String: Any] else { return [] }
        if let simple = message["simpleText"] as? String { return [.text(simple)] }
        return (message["runs"] as? [[String: Any]] ?? []).compactMap { run in
            if let emoji = run["emoji"] as? [String: Any] {
                let id = emoji["emojiId"] as? String ?? ""
                let shortcut = (emoji["shortcuts"] as? [String])?.first
                // Standard emoji use the character itself as their id.
                guard emoji["isCustomEmoji"] as? Bool == true else {
                    return .text(id.isEmpty ? (shortcut ?? "") : id)
                }
                let image = (emoji["image"] as? [String: Any])
                    .flatMap { InnerTubeDecode.thumbnailURLTolerant($0) }
                    .map(absoluteURL)
                return .emoji(id: id, shortcut: shortcut, imageURL: image)
            }
            guard let text = run["text"] as? String else { return nil }
            if let url = InnerTubeDecode.string(
                at: ["navigationEndpoint", "urlEndpoint", "url"], in: run
            ) {
                return .link(text: text, url: YouTubeWatchParser.unwrapRedirect(url))
            }
            return .text(text)
        }
    }

    static func badges(_ value: Any?) -> [LiveChatBadge] {
        (value as? [[String: Any]] ?? []).compactMap { entry in
            guard let badge = entry["liveChatAuthorBadgeRenderer"] as? [String: Any] else { return nil }
            let tooltip = badge["tooltip"] as? String
            if let custom = badge["customThumbnail"] as? [String: Any] {
                // Only member badges use channel artwork.
                return LiveChatBadge(
                    kind: .member,
                    tooltip: tooltip,
                    imageURL: InnerTubeDecode.thumbnailURLTolerant(custom).map(absoluteURL)
                )
            }
            let kind: LiveChatBadge.Kind
            switch InnerTubeDecode.string(at: ["icon", "iconType"], in: badge) {
            case "OWNER": kind = .owner
            case "MODERATOR": kind = .moderator
            case "VERIFIED", "CHECK_CIRCLE_THICK": kind = .verified
            default: kind = .other
            }
            return LiveChatBadge(kind: kind, tooltip: tooltip)
        }
    }

    // MARK: - Page chrome

    private static func viewOptions(in chat: [String: Any]) -> [LiveChatViewOption] {
        let items = InnerTubeDecode.array(at: [
            "header", "liveChatHeaderRenderer", "viewSelector", "sortFilterSubMenuRenderer", "subMenuItems"
        ], in: chat) ?? []
        return items.compactMap { item in
            guard let title = item["title"] as? String,
                  let continuation = (item["continuation"] as? [String: Any])
                    .flatMap(continuationAndTimeout(from:))?.token else { return nil }
            return LiveChatViewOption(
                title: title,
                continuation: continuation,
                isSelected: item["selected"] as? Bool ?? false
            )
        }
    }

    private static func readActionPanel(_ panel: [String: Any]?, into page: inout LiveChatPage) {
        guard let panel else { return }
        if let input = panel["liveChatMessageInputRenderer"] as? [String: Any] {
            if let params = InnerTubeDecode.string(at: [
                "sendButton", "buttonRenderer", "serviceEndpoint", "sendLiveChatMessageEndpoint", "params"
            ], in: input) {
                let placeholder = InnerTubeDecode.runsTextTolerant(InnerTubeDecode.value(
                    at: ["inputField", "liveChatTextInputFieldRenderer", "placeholder"], in: input
                ))
                page.input = LiveChatInput(sendParams: params, placeholder: placeholder)
            }
            // Slow mode or members-only can still show a notice here.
            if let restricted = input["liveChatRestrictedParticipationRenderer"] as? [String: Any] {
                page.restrictionMessage = InnerTubeDecode.runsTextTolerant(restricted["message"])
            }
            return
        }
        if let restricted = panel["liveChatRestrictedParticipationRenderer"] as? [String: Any] {
            page.restrictionMessage = InnerTubeDecode.runsTextTolerant(restricted["message"])
            return
        }
        if let message = panel["messageRenderer"] as? [String: Any] {
            let button = InnerTubeDecode.dict(at: ["button", "buttonRenderer"], in: message)
            page.requiresSignIn = InnerTubeDecode.value(at: ["navigationEndpoint", "signInEndpoint"], in: button ?? [:]) != nil
            page.restrictionMessage = InnerTubeDecode.runsTextTolerant(message["text"])
                ?? InnerTubeDecode.runsTextTolerant(button?["text"])
        }
    }

    // MARK: - Small decoders

    /// Token and suggested wait from any of YouTube's continuation wrappers.
    static func continuationAndTimeout(from wrapper: [String: Any]) -> (token: String, timeout: TimeInterval?)? {
        for key in [
            "invalidationContinuationData", "timedContinuationData",
            "reloadContinuationData", "liveChatReplayContinuationData"
        ] {
            guard let data = wrapper[key] as? [String: Any],
                  let token = data["continuation"] as? String else { continue }
            let timeout = InnerTubeDecode.intFromStringOrInt(data["timeoutMs"]).map { TimeInterval($0) / 1000 }
            return (token, timeout)
        }
        return nil
    }

    private static func timestamp(_ value: Any?) -> Date? {
        guard let usec = (value as? String).flatMap(Double.init) else { return nil }
        return Date(timeIntervalSince1970: usec / 1_000_000)
    }

    private static func color(_ value: Any?) -> UInt32? {
        guard let number = InnerTubeDecode.intFromStringOrInt(value) else { return nil }
        return UInt32(truncatingIfNeeded: number)
    }

    private static func absoluteURL(_ url: String) -> String {
        url.hasPrefix("//") ? "https:" + url : url
    }
}
