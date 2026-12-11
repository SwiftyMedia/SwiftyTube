//
//  YouTubePost.swift
//  SwiftyTube
//
//  Created by 686udjie on 10/12/2026.
//

import Foundation

/// A post on a channel's Posts tab: text, maybe with pictures, a video or a poll
public struct YouTubePost: Sendable, Hashable, Identifiable {
    public let postId: String
    public var authorName: String?
    public var authorChannelId: String?
    public var authorAvatarURL: String?
    public var text: String
    /// "2 days ago"
    public var publishedTimeText: String?
    /// "6K"; nil with no likes
    public var likeCountText: String?
    /// "191"; nil with no comments
    public var commentCountText: String?
    public var attachment: Attachment?
    /// How you voted on it
    public var voteStatus: VoteStatus
    /// Like and dislike tokens for `performCommentAction`; empty signed out
    public var actions: VoteActions
    /// `FEpost_detail` params for the post's own page, which holds its comments
    public var commentsParams: String?

    public var id: String { postId }

    public enum VoteStatus: String, Sendable, Hashable {
        case none, like, dislike
    }

    public struct VoteActions: Sendable, Hashable {
        public var like: String?
        public var unlike: String?
        public var dislike: String?
        public var undislike: String?

        public init(like: String? = nil, unlike: String? = nil, dislike: String? = nil, undislike: String? = nil) {
            self.like = like
            self.unlike = unlike
            self.dislike = dislike
            self.undislike = undislike
        }

        /// The token that moves your vote from `current` to `target`
        public func token(from current: VoteStatus, to target: VoteStatus) -> String? {
            guard current != target else { return nil }
            switch target {
            case .like: return like
            case .dislike: return dislike
            case .none: return current == .dislike ? undislike : unlike
            }
        }
    }

    public enum Attachment: Sendable, Hashable {
        /// One or more pictures, each its largest size
        case images([String])
        case video(YouTubeVideo)
        case playlist(YouTubePlaylist)
        case poll(Poll)
        /// The post a share passes on; the share itself carries the sharer's text and author
        indirect case sharedPost(YouTubePost)
    }

    public struct Poll: Sendable, Hashable {
        /// "448K votes"
        public var totalVotesText: String?
        public var choices: [Choice]

        public init(totalVotesText: String?, choices: [Choice]) {
            self.totalVotesText = totalVotesText
            self.choices = choices
        }

        public struct Choice: Sendable, Hashable {
            public var text: String
            public var imageURL: String?
            /// "42%"; YouTube sends it only once you've voted
            public var percentageText: String?
            public var isSelected: Bool
            /// Tokens for `performCommentAction`; nil signed out
            public var selectAction: String?
            public var deselectAction: String?
            /// Its share once you've voted: for this choice, or for another
            public var percentageIfSelected: String?
            public var percentageIfNotSelected: String?
            public var ratioIfSelected: Double?
            public var ratioIfNotSelected: Double?

            public init(
                text: String,
                imageURL: String? = nil,
                percentageText: String? = nil,
                isSelected: Bool = false,
                selectAction: String? = nil,
                deselectAction: String? = nil,
                percentageIfSelected: String? = nil,
                percentageIfNotSelected: String? = nil,
                ratioIfSelected: Double? = nil,
                ratioIfNotSelected: Double? = nil
            ) {
                self.text = text
                self.imageURL = imageURL
                self.percentageText = percentageText
                self.isSelected = isSelected
                self.selectAction = selectAction
                self.deselectAction = deselectAction
                self.percentageIfSelected = percentageIfSelected
                self.percentageIfNotSelected = percentageIfNotSelected
                self.ratioIfSelected = ratioIfSelected
                self.ratioIfNotSelected = ratioIfNotSelected
            }
        }
    }

    public init(
        postId: String,
        authorName: String? = nil,
        authorChannelId: String? = nil,
        authorAvatarURL: String? = nil,
        text: String = "",
        publishedTimeText: String? = nil,
        likeCountText: String? = nil,
        commentCountText: String? = nil,
        attachment: Attachment? = nil,
        voteStatus: VoteStatus = .none,
        actions: VoteActions = VoteActions(),
        commentsParams: String? = nil
    ) {
        self.postId = postId
        self.authorName = authorName
        self.authorChannelId = authorChannelId
        self.authorAvatarURL = authorAvatarURL
        self.text = text
        self.publishedTimeText = publishedTimeText
        self.likeCountText = likeCountText
        self.commentCountText = commentCountText
        self.attachment = attachment
        self.voteStatus = voteStatus
        self.actions = actions
        self.commentsParams = commentsParams
    }
}
