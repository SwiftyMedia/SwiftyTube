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
        var comments: [String: JSONNode] = [:]
        /// The keys of `comments` in YouTube's order
        var commentIds: [String] = []
        var toolbarStates: [String: JSONNode] = [:]
        var toolbarSurfaces: [String: JSONNode] = [:]
        /// `commentSurfaceEntityPayload`s, which carry image attachments
        var commentSurfaces: [String: JSONNode] = [:]
    }

    static func buildEntities(from page: JSONNode) -> Entities {
        var entities = Entities()
        for mutation in page.at("frameworkUpdates", "entityBatchUpdate", "mutations").elements {
            guard let payload = mutation["payload"] else { continue }
            func key(_ entity: JSONNode) -> String? { entity["key"]?.string ?? mutation["entityKey"]?.string }

            if let comment = payload["commentEntityPayload"], let id = comment.at("properties", "commentId")?.string {
                if entities.comments.updateValue(comment, forKey: id) == nil { entities.commentIds.append(id) }
            }
            if let toolbar = payload["engagementToolbarStateEntityPayload"], let key = key(toolbar) {
                entities.toolbarStates[key] = toolbar
            }
            if let surface = payload["engagementToolbarSurfaceEntityPayload"], let key = key(surface) {
                entities.toolbarSurfaces[key] = surface
            }
            if let surface = payload["commentSurfaceEntityPayload"], let key = key(surface) {
                entities.commentSurfaces[key] = surface
            }
        }
        return entities
    }

    /// The GIF under a comment: the largest source of its
    /// `commentImageAttachmentViewModel`
    static func imageAttachment(in surface: JSONNode?) -> CommentImage? {
        let attachment = surface?.at("imageAttachmentViewModel", "commentImageAttachmentViewModel")
        let image = attachment?["image"]
        let best = (image?["sources"]).elements.max { ($0["width"]?.int ?? 0) < ($1["width"]?.int ?? 0) }
        guard let link = best?["url"]?.string,
              let url = URL(string: link.hasPrefix("//") ? "https:\(link)" : link), url.scheme != nil else { return nil }

        let width = attachment?["width"]?.int ?? best?["width"]?.int
        let height = attachment?["height"]?.int ?? best?["height"]?.int
        let aspectRatio = attachment?["aspectRatio"]?.double
            ?? width.flatMap { width in height.flatMap { $0 > 0 ? Double(width) / Double($0) : nil } }
        let format = image?["imageFormatHint"]?.string ?? ""
        return CommentImage(
            url: url,
            width: width,
            height: height,
            aspectRatio: aspectRatio,
            isAnimated: format.contains("ANIMATED") || url.path.contains("animated")
        )
    }
}
