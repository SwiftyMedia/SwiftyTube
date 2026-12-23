//
//  YouTubeFeedParser+Feedback.swift
//  SwiftyTube
//
//  Created by 686udjie on 04/12/2026.
//

import Foundation

extension YouTubeFeedParser {
    /// "Not interested" from a row's ⋮ menu. Its icon is `HIDE` in lockup
    /// sheets and `NOT_INTERESTED` in older menus.
    static func notInterested(inMenu menu: JSONNode?) -> YouTubeFeedback? {
        feedback(inMenu: menu, icons: ["HIDE", "NOT_INTERESTED"])
    }

    /// "Don't recommend channel" from a row's ⋮ menu
    static func dontRecommendChannel(inMenu menu: JSONNode?) -> YouTubeFeedback? {
        feedback(inMenu: menu, icons: ["REMOVE"])
    }

    /// The menu item with one of `icons`, in either menu shape:
    /// `listItemViewModel` (lockups) or `menuServiceItemRenderer` (older
    /// video renderers). Matched by icon so it works in any language.
    private static func feedback(inMenu menu: JSONNode?, icons: Set<String>) -> YouTubeFeedback? {
        var result: YouTubeFeedback?
        menu?.forEach(["listItemViewModel", "menuServiceItemRenderer"]) { item, name in
            var icon = name == 1 ? item.at("icon", "iconType")?.string : nil
            if name == 0 {
                for source in item.at("leadingImage", "sources").elements {
                    icon = icon ?? source.at("clientResource", "imageName")?.string
                }
            }
            if let icon, icons.contains(icon) { result = feedback(in: item) }
            return result == nil
        }
        return result
    }

    /// The first `feedbackEndpoint` under `item`, plus the undo token from
    /// the "Video removed" notice YouTube shows in the row's place.
    private static func feedback(in item: JSONNode) -> YouTubeFeedback? {
        guard let endpoint = item.first("feedbackEndpoint"),
              let token = endpoint["feedbackToken"]?.string, !token.isEmpty else { return nil }
        return YouTubeFeedback(token: token, undoToken: endpoint.first("undoFeedbackEndpoint")?["undoToken"]?.string)
    }
}
