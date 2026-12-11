//
//  CommentsParser+Entities.swift
//  SwiftyTube
//
//  Created by 686udjie on 10/12/2026.
//

import Foundation

extension CommentsParser {
    /// The entities a comments response ships under `frameworkUpdates`,
    /// by key
    struct Entities {
        var comments: [String: [String: Any]]
        var toolbarStates: [String: [String: Any]]
        var toolbarSurfaces: [String: [String: Any]]
        /// `commentSurfaceEntityPayload`s, which carry image attachments
        var commentSurfaces: [String: [String: Any]]
    }

    static func buildEntities(from json: [String: Any]) -> Entities {
        let mutations =
            dictionary(json, "frameworkUpdates", "entityBatchUpdate")?["mutations"] as? [[String: Any]]
            ?? []
        var comments: [String: [String: Any]] = [:]
        var toolbarStates: [String: [String: Any]] = [:]
        var toolbarSurfaces: [String: [String: Any]] = [:]
        var commentSurfaces: [String: [String: Any]] = [:]

        for mutation in mutations {
            guard let payload = mutation["payload"] as? [String: Any] else { continue }
            if let comment = payload["commentEntityPayload"] as? [String: Any],
               let id = dictionary(comment, "properties")?["commentId"] as? String {
                comments[id] = comment
            }
            if let toolbar = payload["engagementToolbarStateEntityPayload"] as? [String: Any] {
                let key = (toolbar["key"] as? String) ?? (mutation["entityKey"] as? String)
                if let key { toolbarStates[key] = toolbar }
            }
            if let surface = payload["engagementToolbarSurfaceEntityPayload"] as? [String: Any] {
                let key = (surface["key"] as? String) ?? (mutation["entityKey"] as? String)
                if let key { toolbarSurfaces[key] = surface }
            }
            if let surface = payload["commentSurfaceEntityPayload"] as? [String: Any] {
                let key = (surface["key"] as? String) ?? (mutation["entityKey"] as? String)
                if let key { commentSurfaces[key] = surface }
            }
        }
        return Entities(
            comments: comments,
            toolbarStates: toolbarStates,
            toolbarSurfaces: toolbarSurfaces,
            commentSurfaces: commentSurfaces
        )
    }

    /// The GIF under a comment: the largest source of its
    /// `commentImageAttachmentViewModel`
    static func imageAttachment(in surface: [String: Any]?) -> CommentImage? {
        guard let attachment = dictionary(surface ?? [:], "imageAttachmentViewModel", "commentImageAttachmentViewModel"),
              let image = attachment["image"] as? [String: Any],
              let sources = image["sources"] as? [[String: Any]] else { return nil }
        let best = sources.max { ($0["width"] as? Int ?? 0) < ($1["width"] as? Int ?? 0) }
        guard let urlString = best?["url"] as? String,
              let url = URL(string: urlString.hasPrefix("//") ? "https:\(urlString)" : urlString),
              url.scheme != nil else { return nil }

        let width = attachment["width"] as? Int ?? best?["width"] as? Int
        let height = attachment["height"] as? Int ?? best?["height"] as? Int
        let aspectRatio = (attachment["aspectRatio"] as? Double)
            ?? (attachment["aspectRatio"] as? Int).map(Double.init)
            ?? width.flatMap { width in height.flatMap { $0 > 0 ? Double(width) / Double($0) : nil } }
        let format = image["imageFormatHint"] as? String ?? ""
        return CommentImage(
            url: url,
            width: width,
            height: height,
            aspectRatio: aspectRatio,
            isAnimated: format.contains("ANIMATED") || url.path.contains("animated")
        )
    }
}
