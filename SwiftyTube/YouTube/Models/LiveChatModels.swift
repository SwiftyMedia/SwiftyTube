//
//  LiveChatModels.swift
//  SwiftyTube
//
//  Created by 686udjie on 04/12/2026.
//

import Foundation

/// One item in a live stream's chat.
public struct LiveChatMessage: Sendable, Hashable, Identifiable {
    public enum Kind: Sendable, Hashable {
        case text
        /// Super Chat. Colors are ARGB, as YouTube sends them.
        case superChat(amount: String, headerColor: UInt32?, bodyColor: UInt32?)
        case superSticker(amount: String, stickerURL: String?, backgroundColor: UInt32?)
        /// New member or membership milestone; `header` is e.g. "Welcome to …".
        case membership(header: String?)
        /// "X gifted 5 memberships".
        case membershipGift(header: String?)
        /// Messages from YouTube itself (welcome notice, slow mode on, …).
        case system
    }

    public var id: String
    public var kind: Kind
    public var authorName: String
    public var authorChannelId: String?
    public var authorPhotoURL: String?
    public var badges: [LiveChatBadge]
    public var runs: [LiveChatRun]
    public var timestamp: Date?
    /// Set when a moderator removed the message but YouTube keeps a stub.
    public var deletedText: String?

    public init(
        id: String,
        kind: Kind = .text,
        authorName: String = "",
        authorChannelId: String? = nil,
        authorPhotoURL: String? = nil,
        badges: [LiveChatBadge] = [],
        runs: [LiveChatRun] = [],
        timestamp: Date? = nil,
        deletedText: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.authorName = authorName
        self.authorChannelId = authorChannelId
        self.authorPhotoURL = authorPhotoURL
        self.badges = badges
        self.runs = runs
        self.timestamp = timestamp
        self.deletedText = deletedText
    }

    /// The message as plain text; custom emoji become their shortcut.
    public var plainText: String {
        runs.map { run in
            switch run {
            case .text(let text): return text
            case .link(let text, _): return text
            case .emoji(_, let shortcut, _): return shortcut ?? ""
            }
        }.joined()
    }

    public var isOwner: Bool { badges.contains { $0.kind == .owner } }
    public var isModerator: Bool { badges.contains { $0.kind == .moderator } }
    public var isMember: Bool { badges.contains { $0.kind == .member } }
}

/// A piece of a chat message.
public enum LiveChatRun: Sendable, Hashable {
    case text(String)
    case link(text: String, url: String)
    /// A channel's custom emoji. Standard Unicode emoji arrive as `.text`.
    case emoji(id: String, shortcut: String?, imageURL: String?)
}

public struct LiveChatBadge: Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        case owner
        case moderator
        case verified
        case member
        case other
    }

    public var kind: Kind
    /// e.g. "Member (6 months)".
    public var tooltip: String?
    /// Channel-specific member badge image.
    public var imageURL: String?

    public init(kind: Kind, tooltip: String? = nil, imageURL: String? = nil) {
        self.kind = kind
        self.tooltip = tooltip
        self.imageURL = imageURL
    }
}

/// "Top chat" / "Live chat" switch.
public struct LiveChatViewOption: Sendable, Hashable {
    public var title: String
    public var continuation: String
    public var isSelected: Bool

    public init(title: String, continuation: String, isSelected: Bool) {
        self.title = title
        self.continuation = continuation
        self.isSelected = isSelected
    }
}

/// A change to apply to the visible chat, in order.
public enum LiveChatAction: Sendable, Hashable {
    case add(LiveChatMessage)
    case replace(id: String, with: LiveChatMessage)
    case remove(id: String)
    case markDeleted(id: String, text: String?)
    /// A moderator removed everything one author wrote.
    case markAuthorDeleted(channelId: String, text: String?)
}

/// What the viewer needs to post a message.
public struct LiveChatInput: Sendable, Hashable {
    /// `sendLiveChatMessageEndpoint.params`.
    public var sendParams: String
    public var placeholder: String?

    public init(sendParams: String, placeholder: String? = nil) {
        self.sendParams = sendParams
        self.placeholder = placeholder
    }
}

/// Where a video's chat starts, from its `/next` response.
public struct LiveChatSource: Sendable, Hashable, Codable {
    public var continuation: String
    /// Chat replay of a finished stream or premiere. Load it with
    /// `liveChatReplay(continuation:playerOffset:)` and show each message
    /// when playback reaches its offset.
    public var isReplay: Bool

    public init(continuation: String, isReplay: Bool) {
        self.continuation = continuation
        self.isReplay = isReplay
    }
}

/// A replayed chat action and when it happened in the video.
public struct LiveChatReplayItem: Sendable, Hashable {
    /// Seconds from the start of the video.
    public var offset: TimeInterval
    public var action: LiveChatAction

    public init(offset: TimeInterval, action: LiveChatAction) {
        self.offset = offset
        self.action = action
    }
}

/// One `get_live_chat_replay` response: a batch of messages around the
/// requested position, in offset order.
public struct LiveChatReplayPage: Sendable {
    public var items: [LiveChatReplayItem]
    /// The batch after this one; nil at the end of the replay.
    public var continuation: String?
    /// Reloads around a new position after the viewer seeks.
    public var seekContinuation: String?
    /// "Top chat replay" / "Live chat replay".
    public var viewOptions: [LiveChatViewOption]

    public init(
        items: [LiveChatReplayItem] = [],
        continuation: String? = nil,
        seekContinuation: String? = nil,
        viewOptions: [LiveChatViewOption] = []
    ) {
        self.items = items
        self.continuation = continuation
        self.seekContinuation = seekContinuation
        self.viewOptions = viewOptions
    }
}

/// One `get_live_chat` response.
public struct LiveChatPage: Sendable {
    public var actions: [LiveChatAction]
    /// Token for the next poll; nil when the chat has ended.
    public var continuation: String?
    /// Wait YouTube suggests before the next poll.
    public var pollInterval: TimeInterval?
    public var viewOptions: [LiveChatViewOption]
    /// Present when the viewer can post (signed in, not restricted).
    public var input: LiveChatInput?
    /// Why the viewer can't post: signed out, subscribers-only mode, …
    public var restrictionMessage: String?
    /// The restriction goes away by signing in.
    public var requiresSignIn: Bool

    public init(
        actions: [LiveChatAction] = [],
        continuation: String? = nil,
        pollInterval: TimeInterval? = nil,
        viewOptions: [LiveChatViewOption] = [],
        input: LiveChatInput? = nil,
        restrictionMessage: String? = nil,
        requiresSignIn: Bool = false
    ) {
        self.actions = actions
        self.continuation = continuation
        self.pollInterval = pollInterval
        self.viewOptions = viewOptions
        self.input = input
        self.restrictionMessage = restrictionMessage
        self.requiresSignIn = requiresSignIn
    }
}
