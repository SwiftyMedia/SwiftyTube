//
//  CommentsParser.swift
//  SwiftyTube
//
//  Created by 686udjie on 12/11/2026.
//

// creds to @lawrence-millard for the initial implementation 
import Foundation

public enum CommentsParser {
    // MARK: - Token discovery

    /// Pulls the first comments-section continuation from a WEB `/next` watch response.
    public static func findInitialCommentsToken(in page: JSONNode) -> String? {
        let sections = page.at("contents", "twoColumnWatchNextResults", "results", "results", "contents")
        for item in sections.elements {
            if let token = item["itemSectionRenderer"].flatMap(commentsToken(inSection:)) { return token }
        }
        // Posts and other layouts keep the section elsewhere
        var token: String?
        page.forEach(["itemSectionRenderer"]) { section, _ in
            token = commentsToken(inSection: section)
            return token == nil
        }
        return token
    }

    private static func commentsToken(inSection section: JSONNode) -> String? {
        let name = section["sectionIdentifier"]?.string ?? section["targetId"]?.string
        guard name == "comment-item-section" || name == "comments-section" else { return nil }
        return section["contents"].elements.compactMap(continuationToken).first
    }

    // MARK: - Pages

    public static func parseCommentsPage(_ page: JSONNode) -> CommentsPage {
        let entities = buildEntities(from: page)
        var result = CommentsPage(items: [], nextPageToken: nil, sortTokens: [:], totalCountText: nil, createCommentParams: nil)

        for row in rows(in: page) {
            if let thread = row["commentThreadRenderer"] {
                if let item = threadComment(thread, entities: entities) { result.items.append(item) }
            } else if let token = continuationToken(in: row) {
                result.nextPageToken = token
            } else if let header = row["commentsHeaderRenderer"] {
                result.totalCountText = countText(in: header) ?? result.totalCountText
                result.createCommentParams = header.at(
                    "createRenderer", "commentSimpleboxRenderer", "submitButton", "buttonRenderer",
                    "serviceEndpoint", "createCommentEndpoint", "createCommentParams"
                )?.string ?? result.createCommentParams
                let sorts = header.at("sortMenu", "sortFilterSubMenuRenderer", "subMenuItems").elements
                for (sort, item) in zip([CommentSort.top, .newest], sorts) {
                    if let token = item.at("serviceEndpoint", "continuationCommand", "token")?.string { result.sortTokens[sort] = token }
                }
            }
        }
        return result
    }

    private static func threadComment(_ thread: JSONNode, entities: Entities) -> CommentItem? {
        let viewModel = viewModel(of: thread)
        guard var item = makeComment(viewModel, entities: entities, isThread: true) else { return nil }
        item.pinnedText = viewModel?["pinnedText"]?.string
        item.isPinned = item.pinnedText?.isEmpty == false
        item.replyContinuation = thread.at("replies", "commentRepliesRenderer", "contents")
            .elements.compactMap(continuationToken).first
        return item
    }

    public static func parseRepliesPage(_ page: JSONNode) -> CommentRepliesPage {
        repliesPage(rows: rows(in: page), entities: buildEntities(from: page))
    }

    static func repliesPage(rows: [JSONNode], entities: Entities) -> CommentRepliesPage {
        var items: [CommentItem] = []
        var seen = Set<String>()
        var nextPageToken: String?
        func add(_ reply: CommentItem?) {
            if let reply, seen.insert(reply.id).inserted { items.append(reply) }
        }

        for row in rows {
            if row["commentViewModel"] != nil {
                add(makeComment(viewModel(of: row), entities: entities, isThread: false))
            } else if let thread = row["commentThreadRenderer"] {
                add(makeComment(viewModel(of: thread), entities: entities, isThread: false))
            } else if let token = continuationToken(in: row) {
                nextPageToken = token
            }
        }

        if items.isEmpty {
            for id in entities.commentIds {
                let level = entities.comments[id]?.at("properties", "replyLevel")?.intOrText ?? 0
                if level >= 1 { add(makeComment(id: id, viewModel: nil, entities: entities, isThread: false)) }
            }
        }
        return CommentRepliesPage(items: items, nextPageToken: nextPageToken)
    }

    private static func rows(in page: JSONNode) -> [JSONNode] {
        page["onResponseReceivedEndpoints"].elements.flatMap { endpoint in
            Array(endpoint.at("appendContinuationItemsAction", "continuationItems").elements)
                + endpoint.at("reloadContinuationItemsCommand", "continuationItems").elements
        }
    }

    private static func viewModel(of row: JSONNode) -> JSONNode? {
        row.at("commentViewModel", "commentViewModel") ?? row["commentViewModel"]
    }

    private static func makeComment(_ viewModel: JSONNode?, entities: Entities, isThread: Bool) -> CommentItem? {
        viewModel?["commentId"]?.string.flatMap {
            makeComment(id: $0, viewModel: viewModel, entities: entities, isThread: isThread)
        }
    }

    private static func makeComment(id: String, viewModel: JSONNode?, entities: Entities, isThread: Bool) -> CommentItem? {
        guard let entity = entities.comments[id],
              let properties = entity["properties"],
              let content = properties["content"], content["content"]?.string != nil else { return nil }

        let toolbar = entity["toolbar"]
        let stateKey = viewModel?["toolbarStateKey"]?.string ?? properties["toolbarStateKey"]?.string
        let state = stateKey.flatMap { entities.toolbarStates[$0] }
        let voteState = voteState(from: state?["likeState"]?.string)
        let liked = numberText(toolbar?["likeCountLiked"]), notLiked = numberText(toolbar?["likeCountNotliked"])
        let surface = viewModel?["toolbarSurfaceKey"]?.string.flatMap { entities.toolbarSurfaces[$0] }
        let commentSurface = viewModel?["commentSurfaceKey"]?.string.flatMap { entities.commentSurfaces[$0] }
        // The ⋮ menu is on the toolbar now; older responses keep it on the comment
        let menus = [
            surface?.at("menuCommand", "innertubeCommand", "menuEndpoint", "menu", "menuRenderer", "items"),
            entity.at("actionMenu", "menuRenderer", "items"), entity.at("menu", "menuRenderer", "items")
        ].compactMap { $0 }

        return CommentItem(
            id: id,
            author: makeAuthor(from: entity["author"]),
            runs: toRuns(content),
            publishedTime: numberText(properties["publishedTime"]) ?? "",
            likeCountText: (voteState == .liked ? liked ?? notLiked : notLiked ?? liked) ?? "",
            isHearted: state?["heartState"]?.string == "TOOLBAR_HEART_STATE_HEARTED",
            isPinned: false,
            pinnedText: nil,
            replyCount: isThread ? parseCompactNumber(toolbar?["replyCount"]) : 0,
            replyCountText: isThread ? numberText(toolbar?["replyCount"]) ?? "" : "",
            replyContinuation: nil,
            voteState: voteState,
            likeAction: action(surface?["likeCommand"]),
            unlikeAction: action(surface?["unlikeCommand"]),
            dislikeAction: action(surface?["dislikeCommand"]),
            undislikeAction: action(surface?["undislikeCommand"]),
            deleteAction: menus.compactMap(deleteToken).first,
            editParams: menus.compactMap(editToken).first,
            reportParams: menus.compactMap(reportToken).first,
            image: imageAttachment(in: commentSurface)
        )
    }

    private static func voteState(from likeState: String?) -> CommentVoteState {
        switch likeState {
        case "TOOLBAR_LIKE_STATE_LIKED": return .liked
        case "TOOLBAR_LIKE_STATE_DISLIKED": return .disliked
        default: return .indifferent
        }
    }

    private static func action(_ command: JSONNode?) -> String? {
        command?.at("innertubeCommand", "performCommentActionEndpoint", "action")?.string
    }

    private static func editToken(in items: JSONNode) -> String? {
        for item in items.elements {
            let row = item["menuNavigationItemRenderer"] ?? item["menuServiceItemRenderer"]
            let endpoint = row?["navigationEndpoint"] ?? row?["serviceEndpoint"]
            if let params = endpoint?.at(
                "updateCommentDialogEndpoint", "dialog", "commentDialogRenderer", "submitButton", "buttonRenderer",
                "serviceEndpoint", "updateCommentEndpoint", "updateCommentParams"
            )?.string { return params }
        }
        return nil
    }

    private static func deleteToken(in items: JSONNode) -> String? {
        var fallback: String?
        for item in items.elements {
            guard let row = item["menuServiceItemRenderer"] ?? item["menuNavigationItemRenderer"],
                  let endpoint = row["serviceEndpoint"] ?? row["navigationEndpoint"],
                  let token = menuActionToken(in: endpoint) else { continue }
            if row.at("icon", "iconType")?.string == "DELETE" || row["text"]?.text == "Delete" { return token }
            fallback = fallback ?? token
        }
        return fallback
    }

    private static func menuActionToken(in endpoint: JSONNode) -> String? {
        if let action = endpoint.at("performCommentActionEndpoint", "action")?.string { return action }
        let confirm = endpoint["confirmDialogEndpoint"]
        let dialog = confirm?.at("content", "confirmDialogRenderer") ?? confirm?.at("dialog", "confirmDialogRenderer")
        let button = dialog?["confirmButton"]
        let target = button?["serviceEndpoint"] ?? button?.at("buttonRenderer", "serviceEndpoint")
        return target?.at("performCommentActionEndpoint", "action")?.string
    }

    private static func makeAuthor(from author: JSONNode?) -> CommentAuthor {
        let channelId = author?["channelId"]?.string ?? ""
        let path = channelId.isEmpty
            ? author?.at("channelCommand", "innertubeCommand", "commandMetadata", "webCommandMetadata", "url")?.string
            : "/channel/\(channelId)"
        return CommentAuthor(
            name: author?["displayName"]?.string ?? "",
            avatarURL: author?["avatarThumbnailUrl"]?.string,
            channelURL: path.map(absoluteYouTubeURL),
            isCreator: author?["isCreator"]?.bool ?? false,
            isVerified: author?["isVerified"]?.bool ?? false,
            isArtist: author?["isArtist"]?.bool ?? false
        )
    }

    public static func plainText(for runs: [CommentTextRun]) -> String {
        runs.map { run in
            switch run {
            case .text(let text), .link(text: let text, _), .timestamp(text: let text, _, _):
                return text
            }
        }.joined()
    }

    // MARK: - Text runs

    private static func toRuns(_ content: JSONNode) -> [CommentTextRun] {
        let text = content["content"]?.string ?? ""
        let utf16 = Array(text.utf16)
        let commands = content["commandRuns"].elements.compactMap { run -> (start: Int, run: JSONNode)? in
            run["startIndex"]?.int.map { ($0, run) }
        }

        var runs: [CommentTextRun] = []
        var cursor = 0
        for (start, run) in commands.sorted(by: { $0.start < $1.start }) {
            guard let length = run["length"]?.int, length >= 0,
                  start >= cursor, start <= utf16.count, length <= utf16.count - start else { continue }
            if start > cursor {
                runs.append(.text(utf16String(utf16[cursor..<start])))
            }
            runs.append(runFromCommand(text: utf16String(utf16[start..<(start + length)]), command: run.at("onTap", "innertubeCommand")))
            cursor = start + length
        }
        if cursor < utf16.count {
            runs.append(.text(utf16String(utf16[cursor...])))
        }
        return runs.filter { if case .text(let text) = $0 { !text.isEmpty } else { true } }
    }

    private static func runFromCommand(text: String, command: JSONNode?) -> CommentTextRun {
        if let watch = command?["watchEndpoint"], let seconds = watch["startTimeSeconds"]?.double {
            return .timestamp(text: text, seconds: seconds, videoId: watch["videoId"]?.string)
        }
        let link = command?.at("urlEndpoint", "url")?.string
            ?? command?.at("commandMetadata", "webCommandMetadata", "url")?.string
        if let link, let url = URL(string: unwrapRedirect(absoluteYouTubeURL(link))) {
            return .link(text: text, url: url)
        }
        return .text(text)
    }

    // MARK: - Helpers

    private static func continuationToken(in row: JSONNode) -> String? {
        let item = row["continuationItemRenderer"]
        return item?.at("continuationEndpoint", "continuationCommand", "token")?.string
            ?? item?.at("button", "buttonRenderer", "command", "continuationCommand", "token")?.string
    }

    private static func countText(in header: JSONNode) -> String? {
        let runs = header.at("countText", "runs").elements.compactMap {
            numberText($0["text"])?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return runs.first { $0.rangeOfCharacter(from: .decimalDigits) != nil }
            ?? header["commentsCount"]?.text ?? header["countText"]?.text
    }

    private static let compactNumber = try? NSRegularExpression(pattern: #"^([\d.,\s\u00a0]+)\s*([kKmM])?"#)

    private static func parseCompactNumber(_ value: JSONNode?) -> Int {
        let raw = numberText(value)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !raw.isEmpty else { return 0 }
        guard let match = compactNumber?.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)),
              let digitsRange = Range(match.range(at: 1), in: raw) else {
            return Int(raw.filter(\.isNumber)) ?? 0
        }
        let digits = raw[digitsRange].filter { !$0.isWhitespace }
        let suffix = Range(match.range(at: 2), in: raw).map { raw[$0].lowercased() }
        // "1,2K" and "1.2K" have a decimal; "1,234" and "1.234" are whole
        let number = suffix == nil
            ? Double(digits.filter { $0 != "," && $0 != "." })
            : Double(digits.replacingOccurrences(of: ",", with: "."))
        let multiplier: Double = suffix == "k" ? 1_000 : suffix == "m" ? 1_000_000 : 1
        return Int(exactly: ((number ?? 0) * multiplier).rounded()) ?? 0
    }

    private static func absoluteYouTubeURL(_ path: String) -> String {
        if path.hasPrefix("http://") || path.hasPrefix("https://") { return path }
        return "https://www.youtube.com\(path.hasPrefix("/") ? "" : "/")\(path)"
    }

    private static func unwrapRedirect(_ urlString: String) -> String {
        guard let url = URL(string: urlString),
              let host = url.host,
              host.hasSuffix("youtube.com"),
              url.path == "/redirect",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let target = components.queryItems?.first(where: { $0.name == "q" })?.value else {
            return urlString
        }
        return target
    }

    /// Counts are text, or a bare number in some responses
    private static func numberText(_ value: JSONNode?) -> String? {
        value?.string ?? value?.int.map(String.init)
    }

    private static func utf16String(_ slice: ArraySlice<UInt16>) -> String {
        guard !slice.isEmpty else { return "" }
        let units = Array(slice)
        return units.withUnsafeBufferPointer { buffer in
            String(utf16CodeUnits: buffer.baseAddress!, count: buffer.count)
        }
    }
}
