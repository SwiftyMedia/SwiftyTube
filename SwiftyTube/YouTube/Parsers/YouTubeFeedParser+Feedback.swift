//
//  YouTubeFeedParser+Feedback.swift
//  SwiftyTube
//
//  Created by 686udjie on 04/12/2026.
//

import Foundation

extension YouTubeFeedParser {
    /// "Not interested" from a lockup's ⋮ sheet.
    static func notInterested(inLockup lockup: [String: Any]) -> YouTubeFeedback? {
        notInterested(inMenu: lockupMenu(lockup))
    }

    static func notInterested(inMenu menu: [String: Any]?) -> YouTubeFeedback? {
        feedback(inMenu: menu, icons: notInterestedIcons)
    }

    /// "Don't recommend channel" from a lockup's ⋮ sheet
    static func dontRecommendChannel(inLockup lockup: [String: Any]) -> YouTubeFeedback? {
        dontRecommendChannel(inMenu: lockupMenu(lockup))
    }

    static func dontRecommendChannel(inMenu menu: [String: Any]?) -> YouTubeFeedback? {
        feedback(inMenu: menu, icons: dontRecommendIcons)
    }

    private static func lockupMenu(_ lockup: [String: Any]) -> [String: Any]? {
        InnerTubeDecode.dict(at: ["metadata", "lockupMetadataViewModel", "menuButton"], in: lockup)
    }

    /// Icons YouTube puts on "Not interested": `HIDE` in lockup sheets,
    /// `NOT_INTERESTED` in older menus. "Don't recommend channel" uses
    /// `REMOVE`, so neither is picked up for the other.
    private static let notInterestedIcons: Set<String> = ["HIDE", "NOT_INTERESTED"]
    private static let dontRecommendIcons: Set<String> = ["REMOVE"]

    /// The menu item with one of `icons`, in either menu shape:
    /// `listItemViewModel` (lockups) or `menuServiceItemRenderer` (older
    /// video renderers). Matched by icon so it works in any language.
    private static func feedback(inMenu menu: [String: Any]?, icons: Set<String>) -> YouTubeFeedback? {
        guard let menu else { return nil }
        var result: YouTubeFeedback?
        walk(menu) { item, key in
            guard result == nil else { return }
            let icon: String?
            switch key {
            case "listItemViewModel":
                icon = InnerTubeDecode.array(at: ["leadingImage", "sources"], in: item)?
                    .lazy
                    .compactMap { InnerTubeDecode.string(at: ["clientResource", "imageName"], in: $0) }
                    .first
            case "menuServiceItemRenderer":
                icon = InnerTubeDecode.string(at: ["icon", "iconType"], in: item)
            default:
                return
            }
            guard let icon, icons.contains(icon) else { return }
            result = feedback(in: item)
        }
        return result
    }

    /// The first `feedbackEndpoint` under `item`, plus the undo token from
    /// the "Video removed" notice YouTube shows in the row's place.
    static func feedback(in item: [String: Any]) -> YouTubeFeedback? {
        var endpoint: [String: Any]?
        walk(item) { renderer, key in
            if endpoint == nil, key == "feedbackEndpoint" { endpoint = renderer }
        }
        guard let endpoint,
              let token = endpoint["feedbackToken"] as? String, !token.isEmpty else { return nil }
        var undoToken: String?
        walk(endpoint) { renderer, key in
            if undoToken == nil, key == "undoFeedbackEndpoint" {
                undoToken = renderer["undoToken"] as? String
            }
        }
        return YouTubeFeedback(token: token, undoToken: undoToken)
    }
}
