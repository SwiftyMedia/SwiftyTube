//
//  CommentsParser+Replies.swift
//  SwiftyTube
//
//  Created by 686udjie on 10/12/2026.
//

import Foundation

public extension CommentsParser {
    /// Each comment's `createReplyParams` by id from its reply button; none signed out (it asks to sign in)
    static func replyParams(in page: JSONNode) -> [String: String] {
        let surfaces = buildEntities(from: page).toolbarSurfaces
        guard !surfaces.isEmpty else { return [:] }
        var params: [String: String] = [:]
        page.forEach(["commentViewModel"]) { row, _ in
            if let id = row["commentId"]?.string, let key = row["toolbarSurfaceKey"]?.string,
               let token = surfaces[key]?["replyCommand"]?.firstString("createReplyParams") { params[id] = token }
            return true
        }
        return params
    }

    /// The reply `create_comment_reply` sends back, ready to show
    static func createdReply(in response: JSONNode) -> CommentItem? {
        let contents = response["actions"].elements.compactMap { $0.at("createCommentReplyAction", "contents") }.first
        // Shaped like a row of a replies page
        return repliesPage(rows: contents.map { [$0] } ?? [], entities: buildEntities(from: response)).items.first
    }
}
