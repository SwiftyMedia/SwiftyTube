//
//  YouTubePostsParserTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 10/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite("Channel posts")
struct YouTubePostsParserTests {
    private func json(_ text: String) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    private let postsPage = """
    {"contents": {"twoColumnBrowseResultsRenderer": {"tabs": [{"tabRenderer": {"content": {"sectionListRenderer": {"contents": [
      {"itemSectionRenderer": {"contents": [
        {"backstagePostThreadRenderer": {"post": {"backstagePostRenderer": {
          "postId": "UgkxImage",
          "authorText": {"runs": [{"text": "Some Channel"}]},
          "authorEndpoint": {"browseEndpoint": {"browseId": "UCabc"}},
          "authorThumbnail": {"thumbnails": [{"url": "//yt3.example/a=s32"}, {"url": "//yt3.example/a=s88"}]},
          "contentText": {"runs": [{"text": "New video soon, see "}, {"text": "https://example.com"}]},
          "backstageAttachment": {"backstageImageRenderer": {"image": {"thumbnails": [
            {"url": "https://yt3.example/i=s288"}, {"url": "https://yt3.example/i=s1080"}
          ]}}},
          "publishedTimeText": {"runs": [{"text": "1 month ago"}]},
          "voteCount": {"simpleText": "6K"},
          "actionButtons": {"commentActionButtonsRenderer": {"replyButton": {"buttonRenderer": {"text": {"simpleText": "191"}}}}}
        }}}},
        {"backstagePostThreadRenderer": {"post": {"backstagePostRenderer": {
          "postId": "UgkxPoll",
          "contentText": {"runs": [{"text": "Which one?"}]},
          "backstageAttachment": {"pollRenderer": {
            "totalVotes": {"simpleText": "448K votes"},
            "choices": [
              {"text": {"runs": [{"text": "First"}]}, "image": {"thumbnails": [{"url": "https://yt3.example/c1"}]}},
              {"text": {"runs": [{"text": "Second"}]}, "votePercentage": {"simpleText": "58%"}, "selected": true}
            ]
          }}
        }}}},
        {"backstagePostThreadRenderer": {"post": {"sharedPostRenderer": {
          "postId": "UgkxShare",
          "displayName": {"runs": [{"text": "Sharer", "navigationEndpoint": {"browseEndpoint": {"browseId": "UCsharer"}}}]},
          "thumbnail": {"thumbnails": [{"url": "//yt3.example/s=s48"}, {"url": "//yt3.example/s=s88"}]},
          "content": {"runs": [{"text": "Look at this"}]},
          "publishedTimeText": {"runs": [{"text": "2 days ago"}]},
          "originalPost": {"backstagePostRenderer": {
            "postId": "UgkxOriginal",
            "authorText": {"runs": [{"text": "Some Channel"}]},
            "contentText": {"simpleText": "Shared text"},
            "backstageAttachment": {"postMultiImageRenderer": {"images": [
              {"backstageImageRenderer": {"image": {"thumbnails": [{"url": "https://yt3.example/m1"}]}}},
              {"backstageImageRenderer": {"image": {"thumbnails": [{"url": "https://yt3.example/m2"}]}}}
            ]}}
          }}
        }}}},
        {"continuationItemRenderer": {"continuationEndpoint": {"continuationCommand": {"token": "next-page"}}}}
      ]}}
    ]}}}}]}}}
    """

    @Test("An image post's text, author, counts and picture")
    func imagePost() throws {
        let posts = YouTubePostsParser.posts(in: .converted(try json(postsPage)))
        #expect(posts.map(\.postId) == ["UgkxImage", "UgkxPoll", "UgkxShare"])
        let post = try #require(posts.first)
        #expect(post.authorName == "Some Channel")
        #expect(post.authorChannelId == "UCabc")
        #expect(post.authorAvatarURL == "https://yt3.example/a=s88")
        #expect(post.text == "New video soon, see https://example.com")
        #expect(post.publishedTimeText == "1 month ago")
        #expect(post.likeCountText == "6K")
        #expect(post.commentCountText == "191")
        #expect(post.attachment == .images(["https://yt3.example/i=s1080"]))
    }

    @Test("A poll's choices, with percentages only where YouTube sends them")
    func pollPost() throws {
        let posts = YouTubePostsParser.posts(in: .converted(try json(postsPage)))
        guard case .poll(let poll) = posts[1].attachment else {
            Issue.record("Expected a poll")
            return
        }
        #expect(poll.totalVotesText == "448K votes")
        #expect(poll.choices == [
            .init(text: "First", imageURL: "https://yt3.example/c1"),
            .init(text: "Second", percentageText: "58%", isSelected: true)
        ])
    }

    @Test("A share keeps the sharer's words and author, with the original post inside")
    func sharedPost() throws {
        let share = YouTubePostsParser.posts(in: .converted(try json(postsPage)))[2]
        #expect(share.postId == "UgkxShare")
        #expect(share.authorName == "Sharer")
        #expect(share.authorChannelId == "UCsharer")
        #expect(share.authorAvatarURL == "https://yt3.example/s=s88")
        #expect(share.text == "Look at this")
        #expect(share.publishedTimeText == "2 days ago")
        #expect(share.likeCountText == nil)
        #expect(share.commentCountText == nil)
        #expect(share.actions == YouTubePost.VoteActions())
        guard case .sharedPost(let original) = share.attachment else {
            Issue.record("Expected the shared post")
            return
        }
        #expect(original.postId == "UgkxOriginal")
        #expect(original.authorName == "Some Channel")
        #expect(original.text == "Shared text")
        #expect(original.attachment == .images(["https://yt3.example/m1", "https://yt3.example/m2"]))
    }

    @Test("Two shares of one post stay apart, each with its own counts")
    func sharesOfOnePost() throws {
        let page = try json("""
        {"contents": {"itemSectionRenderer": {"contents": [
          {"backstagePostThreadRenderer": {"post": {"sharedPostRenderer": {
            "postId": "UgkxShareA",
            "content": {"simpleText": "First share"},
            "voteCount": {"simpleText": "3"},
            "originalPost": {"backstagePostRenderer": {"postId": "UgkxSame", "contentText": {"simpleText": "Original"}}}
          }}}},
          {"backstagePostThreadRenderer": {"post": {"sharedPostRenderer": {
            "postId": "UgkxShareB",
            "content": {"simpleText": "Second share"},
            "originalPost": {"backstagePostRenderer": {"postId": "UgkxSame", "contentText": {"simpleText": "Original"}}}
          }}}}
        ]}}}
        """)
        let shares = YouTubePostsParser.posts(in: .converted(page))
        #expect(shares.map(\.postId) == ["UgkxShareA", "UgkxShareB"])
        #expect(shares.map(\.text) == ["First share", "Second share"])
        #expect(shares.map(\.likeCountText) == ["3", nil])
        #expect(shares[0].attachment == shares[1].attachment)
    }

    @Test("The posts tab pages on")
    func continuation() throws {
        #expect(YouTubeFeedParser.continuation(in: .converted(try json(postsPage))) == "next-page")
    }

    @Test("Post pictures drop YouTube's square crop")
    func picturesAreUncropped() {
        #expect(
            YouTubePostsParser.uncropped("https://yt3.ggpht.com/abc=s1130-c-fcrop64=1,19110000ac81ffff-rw-nd-v1")
                == "https://yt3.ggpht.com/abc=s1130"
        )
        #expect(
            YouTubePostsParser.uncropped("https://yt3.ggpht.com/abc=s2304-c-fcrop64=1,00002000ffffdfff-rw-nd-v1")
                == "https://yt3.ggpht.com/abc=s2048"
        )
        #expect(YouTubePostsParser.uncropped("https://yt3.ggpht.com/abc=s1080") == "https://yt3.ggpht.com/abc=s1080")
        #expect(YouTubePostsParser.uncropped("https://yt3.example/i") == "https://yt3.example/i")
    }

    @Test("Signed in, a post gives your vote, like tokens and its comments page")
    func signedInPost() throws {
        let page = try json("""
        {"contents": {"backstagePostThreadRenderer": {"post": {"backstagePostRenderer": {
          "postId": "UgkxSigned",
          "voteStatus": "LIKE",
          "actionButtons": {"commentActionButtonsRenderer": {
            "likeButton": {"toggleButtonRenderer": {
              "isToggled": true,
              "defaultServiceEndpoint": {"performCommentActionEndpoint": {"action": "like-token"}},
              "toggledServiceEndpoint": {"commandExecutorCommand": {"commands": [
                {"performCommentActionEndpoint": {"action": "unlike-token"}}
              ]}}
            }},
            "dislikeButton": {"toggleButtonRenderer": {
              "defaultServiceEndpoint": {"performCommentActionEndpoint": {"action": "dislike-token"}},
              "toggledServiceEndpoint": {"performCommentActionEndpoint": {"action": "undislike-token"}}
            }},
            "replyButton": {"buttonRenderer": {
              "text": {"simpleText": "12"},
              "navigationEndpoint": {"browseEndpoint": {"browseId": "FEpost_detail", "params": "detail-params"}}
            }}
          }},
          "backstageAttachment": {"pollRenderer": {"choices": [
            {"text": {"simpleText": "Yes"}, "selected": true,
             "selectServiceEndpoint": {"performCommentActionEndpoint": {"action": "select-yes"}},
             "deselectServiceEndpoint": {"performCommentActionEndpoint": {"action": "deselect-yes"}},
             "votePercentageIfSelected": {"simpleText": "61%"}, "votePercentageIfNotSelected": {"simpleText": "60%"},
             "voteRatioIfSelected": 0.61, "voteRatioIfNotSelected": 0.6},
            {"text": {"simpleText": "No"}, "voteRatioIfNotSelected": 0.4}
          ]}}
        }}}}}
        """)
        let post = try #require(YouTubePostsParser.posts(in: .converted(page)).first)
        #expect(post.voteStatus == .like)
        #expect(post.commentsParams == "detail-params")
        #expect(post.actions.token(from: .like, to: .none) == "unlike-token")
        #expect(post.actions.token(from: .dislike, to: .none) == "undislike-token")
        #expect(post.actions.token(from: .none, to: .dislike) == "dislike-token")
        guard case .poll(let poll) = post.attachment else {
            Issue.record("expected a poll")
            return
        }
        #expect(poll.choices[0].selectAction == "select-yes")
        #expect(poll.choices[0].deselectAction == "deselect-yes")
        #expect(poll.choices[0].percentageIfSelected == "61%")
        #expect(poll.choices[0].ratioIfNotSelected == 0.6)
        #expect(poll.choices[1].selectAction == nil)
        #expect(poll.choices[1].ratioIfNotSelected == 0.4)
    }

    @Test("Asking for the vote you already have sends nothing")
    func sameVoteHasNoToken() {
        let actions = YouTubePost.VoteActions(like: "like", unlike: "unlike", dislike: "dislike", undislike: "undislike")
        #expect(actions.token(from: .none, to: .none) == nil)
        #expect(actions.token(from: .like, to: .like) == nil)
        #expect(actions.token(from: .dislike, to: .dislike) == nil)
        #expect(actions.token(from: .none, to: .like) == "like")
        #expect(actions.token(from: .dislike, to: .like) == "like")
        #expect(actions.token(from: .like, to: .none) == "unlike")
    }

    @Test("Signed out, a post has no vote tokens")
    func signedOutPost() throws {
        let post = try #require(YouTubePostsParser.posts(in: .converted(json(postsPage))).first)
        #expect(post.voteStatus == .none)
        #expect(post.actions == YouTubePost.VoteActions())
    }
}
