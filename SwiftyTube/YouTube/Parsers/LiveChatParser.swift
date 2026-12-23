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
    public static func source(inNext page: JSONNode) -> LiveChatSource? {
        var source: LiveChatSource?
        page.forEach(["liveChatRenderer"]) { chat, _ in
            source = next(in: chat).map {
                LiveChatSource(continuation: $0.token, isReplay: chat["isReplay"]?.bool ?? false)
            }
            return source == nil
        }
        return source
    }

    /// Why a stream has no chat ("Chat is disabled for this live stream."),
    /// from a `/next` response.
    public static func unavailableMessage(inNext page: JSONNode) -> String? {
        var message: String?
        page.forEach(["conversationBarRenderer"]) { bar, _ in
            message = bar.at("availabilityMessage", "messageRenderer", "text")?.text
            return message == nil
        }
        return message
    }

    public static func page(in response: JSONNode) -> LiveChatPage {
        guard let chat = response.at("continuationContents", "liveChatContinuation") else {
            // No chat object at all: the stream (and its chat) has ended.
            return LiveChatPage()
        }
        let next = next(in: chat)
        var page = LiveChatPage(
            actions: chat["actions"].elements.compactMap(action(from:)),
            continuation: next?.token,
            pollInterval: next?.timeout,
            viewOptions: viewOptions(in: chat)
        )
        if let panel = chat["actionPanel"] { readActionPanel(panel, into: &page) }
        return page
    }

    public static func replayPage(in response: JSONNode) -> LiveChatReplayPage {
        guard let chat = response.at("continuationContents", "liveChatContinuation") else { return LiveChatReplayPage() }

        var page = LiveChatReplayPage(viewOptions: viewOptions(in: chat))
        for wrapper in chat["continuations"].elements {
            if let token = wrapper.at("liveChatReplayContinuationData", "continuation")?.string {
                page.continuation = token
            } else if let token = wrapper.at("playerSeekContinuationData", "continuation")?.string {
                page.seekContinuation = token
            }
        }

        // Each entry wraps the actions that happened at one point in the video.
        for entry in chat["actions"].elements {
            guard let replay = entry["replayChatItemAction"],
                  let offset = replay["videoOffsetTimeMsec"]?.intOrText else { continue }
            page.items += replay["actions"].elements.compactMap(action(from:)).map {
                LiveChatReplayItem(offset: TimeInterval(offset) / 1000, action: $0)
            }
        }
        page.items.sort { $0.offset < $1.offset }
        return page
    }

    /// The message echoed back by `live_chat/send_message`, if any.
    public static func sentMessage(in response: JSONNode) -> LiveChatMessage? {
        for entry in response["actions"].elements {
            if case .add(let message)? = action(from: entry) { return message }
        }
        return nil
    }

    // MARK: - Actions

    static func action(from entry: JSONNode) -> LiveChatAction? {
        if let item = entry.at("addChatItemAction", "item") {
            return message(from: item).map(LiveChatAction.add)
        }
        if let replace = entry["replaceChatItemAction"], let target = replace["targetItemId"]?.string,
           let message = replace["replacementItem"].flatMap(message(from:)) {
            return .replace(id: target, with: message)
        }
        if let target = entry.at("removeChatItemAction", "targetItemId")?.string {
            return .remove(id: target)
        }
        if let deleted = entry["markChatItemAsDeletedAction"], let target = deleted["targetItemId"]?.string {
            return .markDeleted(id: target, text: deleted["deletedStateMessage"]?.text)
        }
        if let deleted = entry["markChatItemsByAuthorAsDeletedAction"], let channelId = deleted["externalChannelId"]?.string {
            return .markAuthorDeleted(channelId: channelId, text: deleted["deletedStateMessage"]?.text)
        }
        return nil
    }

    // MARK: - Messages

    static func message(from item: JSONNode) -> LiveChatMessage? {
        if let row = item["liveChatTextMessageRenderer"] {
            return base(row, kind: .text)
        }
        if let row = item["liveChatPaidMessageRenderer"] {
            return base(row, kind: .superChat(
                amount: row["purchaseAmountText"]?.text ?? "",
                headerColor: color(row["headerBackgroundColor"]),
                bodyColor: color(row["bodyBackgroundColor"])
            ))
        }
        if let row = item["liveChatPaidStickerRenderer"] {
            return base(row, kind: .superSticker(
                amount: row["purchaseAmountText"]?.text ?? "",
                stickerURL: row["sticker"]?.thumbnailURLWithScheme,
                backgroundColor: color(row["backgroundColor"])
            ))
        }
        if let row = item["liveChatMembershipItemRenderer"] {
            // Milestones put "Member for 6 months" in the primary text and
            // the chat message in `message`; new members only have a subtext.
            return base(row, kind: .membership(header: row["headerPrimaryText"]?.text ?? row["headerSubtext"]?.text))
        }
        if let row = item["liveChatSponsorshipsGiftPurchaseAnnouncementRenderer"] {
            let header = row.at("header", "liveChatSponsorshipsHeaderRenderer") ?? .empty
            let kind = LiveChatMessage.Kind.membershipGift(header: header["primaryText"]?.text)
            guard var message = base(header, kind: kind, id: row["id"]?.string) else { return nil }
            message.authorChannelId = row["authorExternalChannelId"]?.string ?? message.authorChannelId
            message.timestamp = timestamp(row["timestampUsec"]) ?? message.timestamp
            return message
        }
        if let row = item["liveChatSponsorshipsGiftRedemptionAnnouncementRenderer"] {
            return base(row, kind: .membershipGift(header: nil))
        }
        if let row = item["liveChatViewerEngagementMessageRenderer"] {
            return base(row, kind: .system)
        }
        if let row = item["liveChatModeChangeMessageRenderer"] {
            guard let id = row["id"]?.string else { return nil }
            let text = [row["text"]?.text ?? "", row["subtext"]?.text ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
            return LiveChatMessage(id: id, kind: .system, runs: [.text(text)], timestamp: timestamp(row["timestampUsec"]))
        }
        // Placeholders, tickers and banners aren't messages.
        return nil
    }

    private static func base(_ row: JSONNode, kind: LiveChatMessage.Kind, id overrideId: String? = nil) -> LiveChatMessage? {
        guard let id = overrideId ?? row["id"]?.string else { return nil }
        return LiveChatMessage(
            id: id,
            kind: kind,
            authorName: row["authorName"]?.text ?? "",
            authorChannelId: row["authorExternalChannelId"]?.string,
            authorPhotoURL: row["authorPhoto"]?.thumbnailURL,
            badges: badges(row["authorBadges"]),
            runs: runs(row["message"]),
            timestamp: timestamp(row["timestampUsec"])
        )
    }

    static func runs(_ message: JSONNode?) -> [LiveChatRun] {
        if let simple = message?["simpleText"]?.string { return [.text(simple)] }
        return (message?["runs"]).elements.compactMap { run in
            if let emoji = run["emoji"] {
                let id = emoji["emojiId"]?.string ?? ""
                let shortcut = emoji["shortcuts"].elements.first?.string
                // Standard emoji use the character itself as their id.
                guard emoji["isCustomEmoji"]?.bool == true else { return .text(id.isEmpty ? shortcut ?? "" : id) }
                return .emoji(id: id, shortcut: shortcut, imageURL: emoji["image"]?.thumbnailURLWithScheme)
            }
            guard let text = run["text"]?.string else { return nil }
            if let url = run.at("navigationEndpoint", "urlEndpoint", "url")?.string {
                return .link(text: text, url: YouTubeWatchParser.unwrapRedirect(url))
            }
            return .text(text)
        }
    }

    static func badges(_ list: JSONNode?) -> [LiveChatBadge] {
        list.elements.compactMap { entry in
            guard let badge = entry["liveChatAuthorBadgeRenderer"] else { return nil }
            let tooltip = badge["tooltip"]?.string
            if let custom = badge["customThumbnail"] {
                // Only member badges use channel artwork.
                return LiveChatBadge(kind: .member, tooltip: tooltip, imageURL: custom.thumbnailURLWithScheme)
            }
            let kind: LiveChatBadge.Kind = switch badge.at("icon", "iconType")?.string {
            case "OWNER": .owner
            case "MODERATOR": .moderator
            case "VERIFIED", "CHECK_CIRCLE_THICK": .verified
            default: .other
            }
            return LiveChatBadge(kind: kind, tooltip: tooltip)
        }
    }

    // MARK: - Page chrome

    private static func viewOptions(in chat: JSONNode) -> [LiveChatViewOption] {
        chat.at("header", "liveChatHeaderRenderer", "viewSelector", "sortFilterSubMenuRenderer", "subMenuItems")
            .elements.compactMap { item in
                guard let title = item["title"]?.string,
                      let token = item["continuation"].flatMap(continuationAndTimeout(from:))?.token else { return nil }
                return LiveChatViewOption(title: title, continuation: token, isSelected: item["selected"]?.bool ?? false)
            }
    }

    private static func readActionPanel(_ panel: JSONNode, into page: inout LiveChatPage) {
        if let input = panel["liveChatMessageInputRenderer"] {
            if let params = input.at(
                "sendButton", "buttonRenderer", "serviceEndpoint", "sendLiveChatMessageEndpoint", "params"
            )?.string {
                page.input = LiveChatInput(
                    sendParams: params,
                    placeholder: input.at("inputField", "liveChatTextInputFieldRenderer", "placeholder")?.text
                )
            }
            // Slow mode or members-only can still show a notice here.
            page.restrictionMessage = input.at("liveChatRestrictedParticipationRenderer", "message")?.text
        } else if let restricted = panel["liveChatRestrictedParticipationRenderer"] {
            page.restrictionMessage = restricted["message"]?.text
        } else if let message = panel["messageRenderer"] {
            let button = message.at("button", "buttonRenderer")
            page.requiresSignIn = button?.at("navigationEndpoint", "signInEndpoint") != nil
            page.restrictionMessage = message["text"]?.text ?? button?["text"]?.text
        }
    }

    // MARK: - Small decoders

    private static func next(in chat: JSONNode) -> (token: String, timeout: TimeInterval?)? {
        chat["continuations"].elements.compactMap(continuationAndTimeout(from:)).first
    }

    /// Token and suggested wait from any of YouTube's continuation wrappers.
    static func continuationAndTimeout(from wrapper: JSONNode) -> (token: String, timeout: TimeInterval?)? {
        for data in [
            wrapper["invalidationContinuationData"], wrapper["timedContinuationData"],
            wrapper["reloadContinuationData"], wrapper["liveChatReplayContinuationData"]
        ] {
            guard let token = data?["continuation"]?.string else { continue }
            return (token, data?["timeoutMs"]?.intOrText.map { TimeInterval($0) / 1000 })
        }
        return nil
    }

    private static func timestamp(_ value: JSONNode?) -> Date? {
        value?.string.flatMap(Double.init).map { Date(timeIntervalSince1970: $0 / 1_000_000) }
    }

    private static func color(_ value: JSONNode?) -> UInt32? {
        value?.intOrText.map { UInt32(truncatingIfNeeded: $0) }
    }
}
