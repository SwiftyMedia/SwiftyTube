# SwiftyTube

InnerTube package for iOS. Talk to YouTube's servers, resolve playable streams, mint PoTokens.

## Requirements

iOS 17+ / macOS 13+, Swift 5.9+, Xcode 16+. No third-party dependencies.

## Install

**File → Add Package Dependencies**, enter the repo URL:

```swift
.package(url: "https://github.com/686udjie/SwiftyTube.git", from: "0.1.8")
```

Add `SwiftyTube` to your target, then `import SwiftyTube`.

## Quick start

```swift
let tube = InnerTubeClient(config: .music) // or .youtube

let auth = try SessionImporter.importSession(from: cookieString)
await tube.loadState(from: myStore) // conforms to AuthStateProvider

let request = StreamResolveRequest.playback(videoId: id)
let result = try await StreamFallback.resolveFirstValid(
    request, using: tube, providers: .live
)
player.play(url: result.streamUrl)
```

Guest (signed-out) use works for public content - skip sign-in. YouTube
sends guests no home feed and Trending is retired, so build a guest home from
the topic pages (`YouTubeFeeds.Topic`) and related videos - see
[Docs/YouTube.md "Signed out"](Docs/YouTube.md#signed-out).

Sessions captured from a webview have hard requirements (desktop Safari UA,
poll-not-snap cookie harvest, accounts.google.com round trip for stale
tokens) — see [Docs/Usage.md "Webview sign-in"](Docs/Usage.md#webview-sign-in).

## What it covers

Transport (`browse`/`search`/`next`/`player`), likes, playlists, subscriptions, channel notification preferences, comments (load, sort, GIFs, replies, reply, vote, post, edit, delete, report), podcasts and albums, stream resolution (format scoring, 9-client fallback, validation, caches, volume normalization), cipher (player.js, deobfuscation, n-transform, self-healing configs), PoToken minting, session import, Keychain helper, library sync, YouTube Music uploads (list, upload, delete). YouTube support (feeds, subscribed channels, topic pages for signed-out browsing, Shorts, search with combined filters, results in page order and spelling corrections, suggestions, watch-page details with description links, like and comment counts, watch progress, related-video paging, "Not interested", channel tabs, channel search, posts with polls and post comments, hashtag pages, youtube.com link resolving, live streams over HLS, HLS for any video (for AVPlayer), seek preview storyboards, live chat and chat replay, watch-time reporting, the notification inbox, `YouTubeFeedParser`/`YouTubeWatchParser`/`YouTubeChannelParser`/`YouTubePostsParser`/`YouTubeHashtagParser`/`YouTubeNotificationsParser`/`LiveChatParser`/`YouTubeTranscript`). Details with examples: [Docs/Usage](Docs/Usage.md), [Music](Docs/Music.md), [YouTube](Docs/YouTube.md).

Authenticated live tests live in `Tests/SwiftyTubeTests/Live/` — they run only when `.live-tests/live-config.json` (gitignored) contains a cookie string or `YOUTUBE_LIVE_COOKIE` is set. For a non-default account in a multi-login profile, use the JSON form `{"cookie": "…", "authUser": 1}` — mutations 401 without the right `X-Goog-AuthUser` index. The easy way to fill it: on a signed-in music.youtube.com tab, DevTools → Network → right-click a request → Copy → Copy as cURL, then run `python3 Scripts/import-live-cookie.py`. It takes the cookie and `authUser` from the clipboard (or a file passed as its argument), writes both into the config and clears the clipboard.

## What apps own

UI, databases, settings, Keychain service names, playback. Transport returns the page as a `JSONNode`; the bundled YouTube parsers are optional helpers - you decide the rest.

## Resources

Bundled with the package (`SwiftyTube/Resources/`, resolved via `Bundle.module`):

- `po_token.html` - PoToken minter page

Apps that already embed their own copies keep working — those are checked as a fallback.

## License

This repo is licensed under [GPLv3](https://github.com/686udjie/SwiftyTube/blob/main/LICENSE.txt). SwiftyTube is not affiliated with, endorsed, or sponsored by Google or YouTube.
