//
//  YouTubeLinkTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite("YouTube links")
struct YouTubeLinkTests {
    @Test("Song and video links", arguments: [
        "https://music.youtube.com/watch?v=dQw4w9WgXcQ&list=RDAMVM",
        "www.youtube.com/watch?v=dQw4w9WgXcQ",
        "https://youtu.be/dQw4w9WgXcQ?si=share",
        "https://m.youtube.com/shorts/dQw4w9WgXcQ",
        " https://youtube.com/watch?feature=share&v=dQw4w9WgXcQ "
    ])
    func videos(_ text: String) {
        #expect(YouTubeLink(text) == .video(id: "dQw4w9WgXcQ"))
    }

    @Test("Playlists, albums and artists")
    func collections() {
        #expect(YouTubeLink("https://music.youtube.com/playlist?list=PL0a7Qrrni8Y") == .playlist(id: "PL0a7Qrrni8Y"))
        #expect(YouTubeLink("https://www.youtube.com/playlist?list=OLAK5uy_abc") == .playlist(id: "OLAK5uy_abc"))
        #expect(YouTubeLink("https://music.youtube.com/playlist?list=OLAK5uy_abc") == .album(id: "OLAK5uy_abc"))
        #expect(YouTubeLink("https://music.youtube.com/browse/MPREb_abc123") == .album(id: "MPREb_abc123"))
        #expect(YouTubeLink("https://music.youtube.com/channel/UCabc-123") == .artist(channelId: "UCabc-123"))
    }

    @Test("Anything else is not a link", arguments: [
        "never gonna give you up",
        "https://youtu.be/short",
        "https://example.com/watch?v=dQw4w9WgXcQ",
        "ftp://youtube.com/watch?v=dQw4w9WgXcQ",
        "https://user:pass@youtube.com/watch?v=dQw4w9WgXcQ",
        "https://www.youtube.com/channel/UCabc",
        "https://music.youtube.com/browse/FEmusic_home",
        "https://youtube.com/watch?v=dQw4w9WgXc!"
    ])
    func rejects(_ text: String) {
        #expect(YouTubeLink(text) == nil)
    }

    @Test("Stream sizes only come from YouTube's media hosts")
    func mediaHosts() throws {
        #expect(InnerTubeClient.isMediaURL(try #require(URL(string: "https://rr1---sn-abc.googlevideo.com/videoplayback?id=1"))))
        #expect(!InnerTubeClient.isMediaURL(try #require(URL(string: "http://rr1---sn-abc.googlevideo.com/videoplayback"))))
        #expect(!InnerTubeClient.isMediaURL(try #require(URL(string: "https://googlevideo.com.example.com/videoplayback"))))
    }
}
