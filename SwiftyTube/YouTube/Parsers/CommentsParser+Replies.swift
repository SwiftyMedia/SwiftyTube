//
//  CommentsParser+Replies.swift
//  SwiftyTube
//
//  Created by 686udjie on 10/12/2026.
//

import Foundation

public extension CommentsParser {
    /// Each comment's `createReplyParams` by id from its reply button; none signed out (it asks to sign in)
    static func replyParams(in json: [String: Any]) -> [String: String] {
        let surfaces = buildEntities(from: json).toolbarSurfaces
        guard !surfaces.isEmpty else { return [:] }
        var params: [String: String] = [:]
        walkViewModels(json) { viewModel in
            guard let id = viewModel["commentId"] as? String,
                  let key = viewModel["toolbarSurfaceKey"] as? String,
                  let surface = surfaces[key],
                  let token = firstString(forKey: "createReplyParams", in: surface["replyCommand"]) else { return }
            params[id] = token
        }
        return params
    }

    /// The reply `create_comment_reply` sends back, ready to show
    static func createdReply(in json: [String: Any]) -> CommentItem? {
        let contents = (json["actions"] as? [[String: Any]])?
            .compactMap { dictionary($0, "createCommentReplyAction")?["contents"] as? [String: Any] }
            .first
        // Shaped like a replies page, so its parser reads the new entity
        var page: [String: Any] = [
            "onResponseReceivedEndpoints": [
                ["appendContinuationItemsAction": ["continuationItems": contents.map { [$0] } ?? []]]
            ]
        ]
        page["frameworkUpdates"] = json["frameworkUpdates"]
        return parseRepliesPage(page).items.first
    }

    private static func walkViewModels(_ value: Any, depth: Int = 0, _ visit: ([String: Any]) -> Void) {
        guard depth < 30 else { return }
        if let dict = value as? [String: Any] {
            if dict["commentId"] != nil, dict["toolbarSurfaceKey"] != nil {
                visit(dict)
            }
            for nested in dict.values {
                walkViewModels(nested, depth: depth + 1, visit)
            }
        } else if let array = value as? [Any] {
            for nested in array {
                walkViewModels(nested, depth: depth + 1, visit)
            }
        }
    }

    private static func firstString(forKey key: String, in value: Any?, depth: Int = 0) -> String? {
        guard depth < 16 else { return nil }
        if let dict = value as? [String: Any] {
            if let found = dict[key] as? String { return found }
            for nested in dict.values {
                if let found = firstString(forKey: key, in: nested, depth: depth + 1) { return found }
            }
        } else if let array = value as? [Any] {
            for nested in array {
                if let found = firstString(forKey: key, in: nested, depth: depth + 1) { return found }
            }
        }
        return nil
    }
}
