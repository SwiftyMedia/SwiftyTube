# YouTube

YouTube browsing and playback. Shared transport, streams, PoTokens
and helpers live in [Usage](Usage.md).

```swift
let tube = InnerTubeClient(config: .youtube) // WEB client
```

## Feeds

Feeds and channel tabs are just browse ids / `params`:

```swift
let home = try await tube.browseNode(browseId: YouTubeFeeds.home)
let shorts = try await tube.browseNode(browseId: YouTubeFeeds.shorts)
let subs = try await tube.browseNode(browseId: YouTubeFeeds.subscriptions)
let history = try await tube.browseNode(browseId: YouTubeFeeds.history) // signed in only
let liked = try await tube.browseNode(browseId: YouTubeFeeds.playlistBrowseId(YouTubeFeeds.likedVideosPlaylistId))
let comments = try await tube.nextNode(continuation: commentsToken)    // also related rows

// Reuse the tab params YouTube hands back rather than hardcoding them:
let tabs = YouTubeFeeds.channelTabs(in: try await tube.browseNode(browseId: channelId))

try await tube.dislike(videoId: id)
```

### Signed out

YouTube sends a guest with no watch history no home feed. `YouTubeFeeds.home`
answers with a single `feedNudgeRenderer` ("Try searching to get started")
and no videos. This happens on every client: web, mobile web, TV, iOS and
Android. Trending (`YouTubeFeeds.trending`) is gone too: YouTube retired it
in 2025, and the id now fails with "invalid argument".

YouTube's topic channels still answer signed out. Their home tabs are
shelves of what's popular:

```swift
let json = try await tube.browseNode(browseId: YouTubeFeeds.Topic.music) // .sports, .live, .news
let popular = YouTubeFeedParser.videos(in: json)
```

A guest feed can combine these with the related videos of what the person
has watched (`YouTubeWatchParser.watch(in: try await tube.nextNode(videoId:),
videoId:).related`), since search and playback work fine without signing in.

### Subscribed channels

`YouTubeFeeds.subscriptions` is the uploads; `YouTubeFeeds.subscribedChannels`
(`FEchannels`) is the channels themselves, every one the account subscribes
to. Signed in only:

```swift
let json = try await tube.browseNode(browseId: YouTubeFeeds.subscribedChannels)
let channels = YouTubeFeedParser.channels(in: json) // .channelId, .handle, .subscriberCountText, .thumbnailURL
let next = YouTubeFeedParser.continuation(in: json) // → tube.browseNode(continuation:)
```

## Search

Filters and sort combine in one `YouTubeSearchOptions`; its `params` is the
`/search` protobuf YouTube expects:

```swift
let options = YouTubeSearchOptions(type: .video, duration: .long, sort: .viewCount)
let results = YouTubeFeedParser.searchResults(
    in: try await tube.searchNode(query: "swift", params: options.params)
)

// The token carries the filters, so later pages need only the query:
let page2 = YouTubeFeedParser.searchResults(
    in: try await tube.searchNode(query: "swift", continuation: results.continuation!)
)
```

| Option | Values |
| --- | --- |
| `type` | `.video`, `.shorts`, `.channel`, `.playlist`, `.movie` |
| `uploadDate` | `.lastHour`, `.today`, `.thisWeek`, `.thisMonth`, `.thisYear` |
| `duration` | `.short` (under 4 min), `.medium` (4–20 min), `.long` (over 20 min) |
| `sort` | `.relevance` (default), `.viewCount` |
| `correctsSpelling` | `false` searches the query exactly as typed |

- `params` is nil when nothing is set (`options.isDefault`), and a single
  filter encodes the same as its old one-filter string
  (`YouTubeSearchFilter.video.rawValue` still works as `params`).
- YouTube now ignores `sort: .uploadDate` and `.rating` and returns
  relevance order; its own menu offers only Relevance and Popularity.
- Duration is numbered short 1, long 2, medium 3 on the wire. Versions
  before this one had `.medium` and `.long` swapped.

### Results in page order

`results.items` is the page as YouTube lays it out, so channels, shelves and
videos stay interleaved:

```swift
for item in results.items {
    switch item {
    case .video(let video): break        // video.isShort marks Shorts rows
    case .channel(let channel): break    // .handle, .subscriberCountText, https avatar
    case .playlist(let playlist): break
    case .shelf(let shelf): break        // "Latest from …", a Shorts grid; shelf.title, .videos
    }
}
```

Continuation pages fill `items` too. `results.videos`, `.channels` and
`.playlists` are still there as flat lists. Search `channelRenderer`s shift
their fields (the handle sits in `subscriberCountText`, the subscriber count
in `videoCountText`), and the parser puts them back where they belong.

### Spelling corrections

```swift
if let correction = results.correction {
    switch correction.kind {
    case .showingResultsFor:
        // Results are already for correction.correctedQuery.
        // "Search instead for <originalQuery>":
        var exact = options
        exact.correctsSpelling = false
        _ = try await tube.searchNode(query: correction.originalQuery!, params: exact.params)
    case .didYouMean:
        // Results are for what was typed; YouTube suggests correction.correctedQuery.
        _ = try await tube.searchNode(query: correction.correctedQuery, params: options.params)
    }
}
```

`results.correctedQuery` is still there as a single string: the other query
you could search (the suggestion for `.didYouMean`, the original query for
`.showingResultsFor`).

### Suggestions

```swift
let hints = try await SearchSuggestions.suggest(query: "swi") // ["swift", "swiftui", …]
```

No auth or context needed. This uses youtube.com's own `client=youtube`. The
suggestion host now answers 400 to `client=firefox`, which earlier versions
sent.

## Parsing feeds, watch pages and channels

A response is a `JSONNode`, so `YouTubeFeedParser`, `YouTubeWatchParser` and
`YouTubeChannelParser` turn them into models. Current YouTube renders most rows as
`lockupViewModel` (channel tabs, related, search) mixed with classic
`videoRenderer`s; the parsers handle both:

```swift
let watch = YouTubeWatchParser.watch(in: try await tube.nextNode(videoId: id), videoId: id)
// watch.video / .related / .continuation / .chapters / .isSubscribed
// watch.details / .liveChat / .chatUnavailableMessage
// watch.transcriptParams / .commentsContinuation / .commentCountText

let page = YouTubeChannelParser.channelPage(in: try await tube.browseNode(browseId: channelId))
// page.channel / .bannerURL / .tabs / .videos / .playlists / .continuation
```

### Watch progress

`video.watchedPercent` is how much of a video the account has watched, 0
to 100: the red bar YouTube draws across the thumbnail. Classic rows send it
as `percentDurationWatched` (`thumbnailOverlayResumePlaybackRenderer`),
lockups as `startPercent` (`thumbnailOverlayProgressBarViewModel`), and the
parser reads both. It's nil for videos not started, and always nil signed out.

### Like count

`watch.video.likeCountText` is the count as YouTube shows it on the like
button ("19M", "1.2K", "42"). It's nil when the uploader hid it, and then the
button only says "Like".

Current watch pages send the button as a `segmentedLikeDislikeButtonViewModel`.
The count is the title of its like toggle. When you've already liked the
video, YouTube puts your like into the toggled state's title, so that one is
read first. Older pages send a `segmentedLikeDislikeButtonRenderer`, and the
parser reads that too. Its count is in the `likeCount` runs text or in the
button's accessibility label.

YouTube doesn't send dislike counts.

`watch.commentsContinuation` is the comments section under the video (its
page has the comment count and the Top/Newest menu), not the engagement
panel's second copy. Loading, sorting, GIFs, replies, voting, posting,
editing, deleting and reporting are all in [Usage → Comments](Usage.md#comments).

`watch.commentCountText` is the count from the comments panel's header
("1.2K"), so a comments button can show it before the comments load. It's
nil when comments are off.

### Description, date and hashtags

`watch.details` is the "more" section, or nil when the response has none of it:

```swift
if let details = watch.details {
    details.description          // as displayed; long URLs are shown shortened
    details.dateText             // "Oct 9, 2014", "Premiered Oct 9, 2014"
    details.relativeDateText     // "12 years ago"
    details.subscriberCountText  // "285K subscribers"
    details.hashtags             // ["#swift", "#ios"], from above the title

    for link in details.descriptionLinks {
        guard let range = link.range(in: details.description) else { continue }
        switch link.target {
        case .url(let url): break                       // YouTube's /redirect?q= removed
        case .video(let videoId, let startSeconds): break // timestamps: this video + start
        case .browse(let browseId, let params): break   // channel, playlist or hashtag page
        }
    }
}
```

Link offsets are UTF-16 code units, as YouTube sends them; `range(in:)`
converts them and returns nil when they don't fit the text. The description
comes from `attributedDescription`, then the description panel, then legacy
`description.runs`. Standalone: `YouTubeWatchParser.details(in:)`,
`linkTarget(from:)` (any tap command → `YouTubeTextLink.Target`) and
`unwrapRedirect(_:)`.

### Hashtag pages

A hashtag's page is `browse` with `FEhashtag` and the tag's own `params`. A
hashtag link in a description already carries them
(`.browse(browseId: YouTubeHashtagParser.browseId, params:)`). For a bare tag,
such as one from `details.hashtags`, resolve its web link first:

```swift
let resolved = try await tube.resolveURLNode("https://www.youtube.com/hashtag/minecraft")
if let params = YouTubeHashtagParser.browseParams(inResolved: resolved) {
    let json = try await tube.browseNode(browseId: YouTubeHashtagParser.browseId, params: params)
    let page = YouTubeHashtagParser.page(in: json, tag: "minecraft")
    // page.title "#minecraft" / .statsText "49M videos • 5.8M channels"
    // page.videos / .continuation → tube.browseNode(continuation:)
}
```

`browseParams(inResolved:)` is nil when YouTube has no page for the tag.
`tag` only names the page when the response has no header.

### More related videos

`watch.continuation` is the related list's own token (the comments section
has a different one):

```swift
let more = try await tube.moreRelatedVideos(continuation: watch.continuation!)
// more.videos — next batch, in order; more.continuation — nil after the last
// By hand: YouTubeWatchParser.relatedPage(in: try await tube.nextNode(continuation: token))
```

Watch-next lockups name the channel without a link, so `channelId` comes from
the avatar's tap target.

### "Not interested"

Signed-in recommendations (home, related) carry their "Not interested" action:

```swift
if let feedback = video.notInterested {
    try await tube.sendFeedback(feedback)              // hide the row
    try await tube.sendFeedback(feedback, undo: true)  // the "Undo" on "Video removed"
}
```

`sendFeedback` returns whether YouTube reports the feedback as processed, and
throws `InnerTubeError.decodingFailed` when there's no token to send (say, no
`undoToken`). The menu item is matched by its icon (`HIDE` in lockup sheets,
`NOT_INTERESTED` in older menus), so it works in any language and "Don't
recommend channel" isn't picked up by mistake. Signed-out rows have none.

### Channel pages and tabs

```swift
let page = YouTubeChannelParser.channelPage(in: try await tube.browseNode(browseId: channelId))
page.channel?.handle   // "minecraft", without the "@"
page.bannerURL

if let tab = page.tabs.first(where: { $0.kind == .shorts }) {
    let json = try await tube.browseNode(browseId: channelId, params: tab.params)
    let shorts = YouTubeFeedParser.videos(in: json).filter(\.isShort)
    let next = YouTubeFeedParser.continuation(in: json) // → tube.browseNode(continuation:)
}
```

- `tab.kind` (`.home`, `.videos`, `.shorts`, `.live`, `.releases`,
  `.podcasts`, `.playlists`, `.posts`, `.other`) comes from the tab's web path
  (`tab.url`, like "/@handle/streams"), so it doesn't depend on the
  account's language the way `tab.title` does.
- The handle comes from the page's `vanityChannelUrl`, then the header's
  "@handle" row, then a canonical header link with any tab path dropped.
  Signed-in headers can lack the link, and attribution links can point at
  sister channels, so the link is the last resort.
- Shorts-tab items read their nested `thumbnailViewModel` image, with the reel
  endpoint's first frame as a fallback. Playlist lockups take their count
  from the thumbnail badge ("3 videos"), and the "View full playlist" label
  isn't taken as metadata. `playlistRenderer` thumbnails nested one level
  down are read too.
- `YouTubeFeedParser.continuation(in:)` prefers the page's own list over the
  header's About panel, which carries a continuation of its own.

### Searching a channel

The magnifying glass on a channel's tab bar is an `expandableTabRenderer`, so
it isn't in `page.tabs`. Take its `params` from the channel page and send them
with the query:

```swift
let json = try await tube.browseNode(browseId: channelId)
if let params = YouTubeFeeds.channelSearchParams(in: json) {
    let results = try await tube.browseNode(browseId: channelId, params: params, query: "redstone")
    let videos = YouTubeFeedParser.videos(in: results)
    let next = YouTubeFeedParser.continuation(in: results) // → tube.browseNode(continuation:)
}
```

`channelSearchParams(in:)` is nil when the channel has no Search tab.

### Posts

A channel's Posts tab loads like any other tab, and `YouTubePostsParser` reads
it:

```swift
if let tab = page.tabs.first(where: { $0.kind == .posts }) {
    let json = try await tube.browseNode(browseId: channelId, params: tab.params)
    let posts = YouTubePostsParser.posts(in: json)     // in order, one per post id
    let next = YouTubeFeedParser.continuation(in: json) // → tube.browseNode(continuation:)
}
```

A `YouTubePost` has `text`, `authorName`, `authorChannelId`,
`authorAvatarURL`, `publishedTimeText` ("2 days ago"), `likeCountText` and
`commentCountText` (nil when there are none), and an `attachment`:

| Attachment | Meaning |
| --- | --- |
| `.images([String])` | One or more pictures, each at its largest size |
| `.video(YouTubeVideo)` | A video |
| `.playlist(YouTubePlaylist)` | A playlist |
| `.poll(Poll)` | A poll; see Voting below |
| `.sharedPost(YouTubePost)` | The post a share passes on |

YouTube sends post pictures square-cropped (`…=s1130-c-fcrop64=1,…`); the
parser drops the crop options, so `.images` are whole. A share is the
sharer's post, with their text and author, and the original post as its
`.sharedPost` attachment.

#### Voting

Likes, dislikes and poll votes all replay a token through the comment action
endpoint. Every token is nil signed out, where the buttons only lead to
sign-in:

```swift
// Like, or take a like back:
if let token = post.actions.token(from: post.voteStatus, to: .like) {
    let json = try await tube.performCommentAction(action: token)
}

// Vote in a poll, or take the vote back:
if case .poll(let poll) = post.attachment, let choice = poll.choices.first,
   let token = choice.isSelected ? choice.deselectAction : choice.selectAction {
    let json = try await tube.performCommentAction(action: token)
}
```

Check `actionResults` for `STATUS_SUCCEEDED` as with comment votes
([Usage → Voting](Usage.md#voting-like--dislike)); the response doesn't
carry the new state, so apply it locally. A poll's `percentageText` ("42%")
only comes once you've voted. Each choice's `percentageIfSelected` and
`percentageIfNotSelected` (with `ratioIfSelected` and `ratioIfNotSelected`)
give its share either way, so the results can show as soon as you vote.

#### Post comments

A post's comments are on its own page, `FEpost_detail` with
`post.commentsParams`, and page with `/browse` rather than `/next`:

```swift
let json = try await tube.browseNode(browseId: "FEpost_detail", params: post.commentsParams!)
let detail = YouTubePostsParser.posts(in: json).first // the post itself
if let token = CommentsParser.findInitialCommentsToken(in: json) {
    let page = CommentsParser.parseCommentsPage(try await tube.browseNode(continuation: token))
    // page.nextPageToken → tube.browseNode(continuation:) as well
}
```

Everything else (sorting, replies, voting) works as it does under a video; see
[Usage → Comments](Usage.md#comments).

### Channel uploads without an account

`ChannelUploads` reads the feed a channel gives feed readers: its 15 newest
uploads with their exact dates. It takes no client and no account, so an app
can build a subscriptions feed for guests:

```swift
let uploads = try await ChannelUploads.latest(channelId: "UC…") // [YouTubeUpload], newest first
// upload.video — no length, and nothing says it's live
// upload.publishedAt — sort several channels' uploads by it
```

### Watch history

Watch history has a typed wrapper (main-YouTube host only — pass a
`.youtube`-config client):

```swift
let page = try await tube.history()                    // YouTubeHistoryPage
// page.items — [YouTubeHistoryItem]: .video + .removeToken
// page.continuation — feed back into history(continuation:)
let found = try await tube.history(query: "cats")      // the history page's own search
try await tube.removeFromHistory(item)                  // one row's feedback token
try await tube.recordWatch(videoId: id)                 // mark watched, no playback
// recordWatch uses the same client for /player + beacon — pass .web/.webRemix;
// mobile-client stats URLs are accepted but never recorded.
```

### Watch time

`YouTubeWatchTimeReporter` reports one playback the way the web player does,
so history shows how far you got and other devices resume there. Build it
from the raw WEB `/player` response (nil when signed out: no stats URLs),
feed it the position about once a second, and finish it when the video closes:

```swift
let json = try await tube.player(videoId: id, client: .web)
guard let reporter = YouTubeWatchTimeReporter(client: tube, playerResponse: json,
                                              playlistId: playlistId) else { return }
// every second while the video is open:
await reporter.update(position: seconds, isPlaying: isPlaying, speed: rate)
// when it closes or another video starts:
await reporter.finish(position: seconds)
```

The first `update` while playing sends `api/stats/playback` (the history
entry). `api/stats/watchtime` pings follow after 10, 20 and 30 seconds of
playback, then every 40, and on pause; each carries the stretches watched
since the last one (`st`/`et`, seeks split them), the position (`cmt`) and
the state. All of them share one `cpn`. Live streams get the playback ping
only. The XSRF token comes from the watch page's `ytcfg` (`tube.ytcfg()`,
cached 10 minutes); `YouTubeYtcfg.fromWatchPageHTML` skips the page's
key-value `ytcfg.set('…', …)` calls and uses the object that has `XSRF_TOKEN`.

## Shorts

Shorts come through the same parsers as `YouTubeFeedParser.videos` with `isShort` set.

The dedicated Shorts feed (`reel/reel_watch_sequence`) returns just video ids:

```swift
let page = try await tube.shorts()                       // YouTubeShortsPage
let more = try await tube.shorts(continuation: page.continuation!)
// page.videoIds — feed each into tube.next / StreamResolver like any video
// page.videos  — [YouTubeVideo] with title, channel, duration, views, likes
//                parsed from each entry's embedded player response
```

A fresh sequence only holds one Short, so `shorts()` automatically fetches
and merges the real feed's first continuation when the first page is tiny.
Only entries carrying `unserializedPrefetchData` produce `videos` rows.

## Transcripts

`get_transcript` now requires attestation, so prefer the caption track URL from an
iOS player response (no PoToken):

```swift
let player: PlayerResponse = try await tube.playerResponse(videoId: id, client: .iOS)
let track = YouTubeWatchParser.captionTracks(from: player).first { $0.languageCode == "en" }
if let url = YouTubeTranscript.json3URL(from: track!.baseURL) {
    let (data, _) = try await HttpClient.data(from: URL(string: url)!)
    let cues = YouTubeTranscript.segments(fromJSON3: data)
}
```

Styled uploads send each cue once per outline pen and pad words with
zero-width spaces; `segments(fromJSON3:)` keeps one copy of a cue per start
time and strips the padding. A signed-in WEB player response's track URLs
work too.

YouTube can translate any track. `captionLanguages(in:)` lists the languages a
player response offers, and `translated(to:)` gives a track to fetch like any
other. It answers 429 when asked too often, so check the status:

```swift
let languages = YouTubeWatchParser.captionLanguages(in: playerJSON)
let chinese = track.translated(to: languages.first { $0.code == "zh-Hans" }!)
// chinese.translatedFrom == "en"
```

`YouTubeWatchParser.watch(...).transcriptParams` and
`tube.transcriptNode(params:)` remain available for signed-in callers that can supply a
PoToken.

## Video playback

Playback uses the YouTube chain and an optional resolution cap:

```swift
var request = StreamResolveRequest(videoId: id, chain: ClientFallbackChain.youtube)
request.options.videoQuality = .p720 // nil-safe: falls to nearest available
let result = try await StreamFallback.resolveFirstValid(request, using: tube, providers: .live)
// result.muxedStreamUrl / .muxedWidth / .muxedHeight
```

## Video streams

```swift
switch try await StreamFallback.resolveVideo(request, using: tube, providers: providers) {
case .muxed(let url):
    play(url)
case .split(let video, let audio, _):
    playEDL(video, audio) // or StreamFallback.combineVideoAndAudio(videoURL:audioURL:duration:)
case .hls(let url):
    play(url)
}
```

`request.options.videoQuality` caps both the muxed stream and the video-only
half of `.split`: the tallest stream at or below the cap (avc1 first at equal
height), or the smallest stream when every one is taller. `.auto` (the default)
takes the highest resolution. Wide and vertical videos count as the quality
YouTube calls them: 3840x1600 is 2160p, 1080x1920 is 1080p.

YouTube has no H.264 above 1080p, only VP9 and AV1. For `.p1440` and `.p2160`,
say which of them your player decodes in hardware; HDR copies are left out:

```swift
request.options.videoQuality = .p2160
request.options.tallVideoCodecs = [.vp9] // and .av1 where VTIsHardwareDecodeSupported says so
let resolved = try await StreamFallback.resolveVideoStream(request, using: tube, providers: providers)
resolved.tallestResolution // 2160 when the video has it, for a quality menu
```

On iOS 26.2 and later, VP9 needs
`VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_VP9)` first.

`StreamError.isTemporary` tells a passing refusal ("The page needs to be
reloaded"), worth asking about again in a few seconds, from a private or
removed video.

## Audio tracks

A video with dubs lists one copy of each audio format per language, all
sharing the same itag. The picker keeps the creator's original by default, and
skips the "Stable volume" (DRC) copy when a plain one exists:

```swift
request.options.audioTrack = .original        // default
request.options.audioTrack = .youtubeDefault  // the track YouTube marks default for the viewer
request.options.audioTrack = .language("es")  // falls back to the original when absent

let tracks = response.audioTracks // [AudioTrack]: original first, then by name
tracks.first?.kind                // .original / .dubbed / .autoDubbed / .descriptive / .secondary
```

`Format.track` and `Format.tags` read the track and its `xtags` (acont, lang,
drc). Today only clients that need SABR or a PoToken list the dubs with
playable URLs; VISIONOS and ANDROID_VR return the original alone, so in
practice `.original` is what plays.

## Live streams

Use `resolveVideoStream` when the video might be live. It says whether it is,
and always resolves a live stream to its HLS multivariant playlist, since
their direct format URLs are single segments no player can follow:

```swift
do {
    let resolved = try await StreamFallback.resolveVideoStream(request, using: tube, providers: providers)
    // resolved.stream — .hls(url) while live, else .muxed / .split / .hls
    // resolved.isLive
    // resolved.hlsVariantBandwidth — HLS only: the variant matching
    //   request.options.videoQuality, for players that pick by bitrate
    //   (mpv's hls-bitrate); nil for .auto
    // resolved.clientName — the client that worked
    // resolved.loudnessDb — for VolumeNormalization; nil while live
} catch let upcoming as UpcomingLiveStreamError {
    // Scheduled stream or premiere that hasn't started.
    upcoming.reason              // "This live event will begin in 3 hours."
    upcoming.scheduledStartTime  // Date?
}
```

`resolveVideo` is the same call returning just `resolved.stream`. An upcoming
stream stops the chain at the first client, since every client reports it the
same way. Fetching the manifest also checks that the client's URL works before
it's returned.

The variants are only for choosing a bitrate. They reference separate audio
renditions, so players should load the multivariant playlist itself:

```swift
let playlist = try await HLSMultivariantPlaylist.fetch(url: hlsURL) // throws on non-2xx
let variants = HLSMultivariantPlaylist.variants(in: playlist)       // bandwidth, width, height, uri
let pick = HLSMultivariantPlaylist.variant(for: .p720, in: variants)
// best at or below 720p; the smallest when none fit; the highest bandwidth for .auto
```

`PlayerResponse` exposes the live state: `videoDetails.isLive` (broadcasting
now), `.isLiveContent` (a live stream or premiere, past or present),
`.isUpcoming`, `streamingData.hlsManifestUrl`, and
`playabilityStatus.scheduledStartTime`.

On the watch page, `watch.video?.isLive` is set while broadcasting, and
`viewCountText` reads "1,234 watching now".

## HLS for any video

Players that only take HLS, such as AVPlayer for picture in picture and
AirPlay, can get an HLS playlist for ordinary videos too. The iOS and visionOS
clients return one with every `/player` response, and it plays without a PO
token (checked December 2026):

```swift
let url = try await StreamFallback.resolveHLSManifest(videoId: id, using: tube)
let item = AVPlayerItem(url: URL(string: url)!)
```

Each client in `StreamFallback.hlsManifestClients` is tried in turn, and its
manifest is fetched once to check it works. Pass `clients:` to try others.
Throws `UpcomingLiveStreamError` for a stream that hasn't started, else the last
client's error. As with live streams, load the multivariant playlist itself:
the variants reference separate audio renditions.

## Seek previews

The frames a seek bar shows while scrubbing come as a storyboard: grids of
small frames on sprite sheets, at a few sizes. A `/player` response carries
the spec:

```swift
let json = try await tube.player(videoId: id, client: .web)
var board = YouTubeWatchParser.storyboard(in: json) // or playerResponse.storyboard
if board == nil {
    board = try await tube.storyboard(videoId: id)  // signed out
}

if let level = board?.largest,
   let frame = level.frame(at: 754, duration: 1800) {
    // crop frame.sheetURL to (frame.x, frame.y, frame.width, frame.height)
}
```

Signed out, the WEB response has no storyboard, and VISIONOS sends none
either, so `tube.storyboard(videoId:)` asks Android VR. Both are nil for
live streams and very short videos.

`board.levels` lists the sizes smallest first, and `largest` gives the
sharpest. Each level has `frameWidth`, `frameHeight`, `frameCount`, and
`columns` × `rows` frames per sheet (`framesPerSheet`, `sheetCount`,
`sheetURL(_:)`). `frame(at:duration:)` steps by `intervalMilliseconds`, or
spreads the frames evenly over the video when that's 0, and keeps times
past either end on the first or last frame. `YouTubeStoryboard(spec:)`
parses a spec string by itself.

## Live chat

`watch.liveChat` says where the chat starts: live chat while broadcasting,
chat replay for finished streams and premieres. When a stream has no chat,
`watch.chatUnavailableMessage` says why ("Chat is disabled for this live
stream."). From a `/next` page: `LiveChatParser.source(inNext:)` and
`unavailableMessage(inNext:)`.

### While live

Poll with the page's `continuation` until it comes back nil (the chat ended),
waiting `pollInterval` between polls:

```swift
guard let source = watch.liveChat, !source.isReplay else { return }
var token: String? = source.continuation
while let current = token {
    let page = try await tube.liveChat(continuation: current)
    for action in page.actions { apply(action) }
    token = page.continuation
    try await Task.sleep(for: .seconds(page.pollInterval ?? 5))
}
```

Apply `page.actions` in order:

| Action | Meaning |
| --- | --- |
| `.add(message)` | A new message |
| `.replace(id:with:)` | An updated message |
| `.remove(id:)` | Drop it |
| `.markDeleted(id:text:)` | A moderator removed it; YouTube keeps a stub |
| `.markAuthorDeleted(channelId:text:)` | A moderator removed everything one author wrote |

A `LiveChatMessage` has `authorName`, `authorChannelId`, `authorPhotoURL`,
`timestamp`, `badges` (`.owner`, `.moderator`, `.verified`, `.member`, with
`tooltip` and member badge `imageURL`; shortcuts `isOwner`, `isModerator`,
`isMember`) and `runs`: `.text`, `.link(text:url:)`, and `.emoji(id:shortcut:imageURL:)`
for a channel's custom emoji (Unicode emoji arrive as `.text`). `plainText`
joins them, with custom emoji as their shortcut. `kind` is `.text`,
`.superChat(amount:headerColor:bodyColor:)`,
`.superSticker(amount:stickerURL:backgroundColor:)` (colors ARGB, as YouTube
sends them), `.membership(header:)`, `.membershipGift(header:)`, or `.system`
(YouTube's own notices).

`page.viewOptions` is the Top chat / Live chat switch: poll with an option's
`continuation` to change views.

### Posting

`page.input` is present when the viewer can post. When it's nil,
`page.restrictionMessage` says why (signed out, subscribers-only mode, …) and
`page.requiresSignIn` tells whether signing in fixes it.

```swift
if let input = page.input {
    let echoed = try await tube.sendLiveChatMessage("hi!", params: input.sendParams)
    // input.placeholder — the field's hint; echoed — the message as YouTube echoed it
}
```

### Replay

A finished stream's chat comes in batches around a playback position. Show
each item when playback reaches its `offset`:

```swift
guard let source = watch.liveChat, source.isReplay else { return }
let batch = try await tube.liveChatReplay(continuation: source.continuation, playerOffset: 0)
// batch.items — [LiveChatReplayItem]: .offset (seconds into the video) + .action, in order
// batch.continuation — the batch after this one; nil at the end
// batch.viewOptions — "Top chat replay" / "Live chat replay"

// After a seek, reload around the new position:
let around = try await tube.liveChatReplay(continuation: batch.seekContinuation!, playerOffset: 754)
```

## Notifications

The bell's inbox. Signed in only; these calls default to the WEB client. The
per-channel bell setting is in [Usage → Channel notifications](Usage.md#channel-notifications).

```swift
let page = YouTubeNotificationsParser.page(in: try await tube.notificationMenuNode())
// page.items — [YouTubeNotification], newest first
// page.continuation — feed back into notificationMenuNode(continuation:) for older ones

let unseen = YouTubeNotificationsParser.unseenCount(
    in: try await tube.unseenNotificationCountNode()
) // the bell's badge: new since the inbox was last opened
```

A `YouTubeNotification` has `message` ("Minecraft uploaded: Title"),
`sentTimeText` ("2 hours ago"), `avatarURL` (who it's from),
`thumbnailURL` (the video or post it's about), `isRead`, and `target`, what
tapping it opens:

| Target | Opens |
| --- | --- |
| `.video(videoId:startSeconds:)` | A video, from `startSeconds` when it has one |
| `.short(videoId:)` | A Short |
| `.browse(browseId:params:)` | A channel (`UC…`), playlist (`VL…`), post (`FEpost_detail`) or other browse page |
| `.url(String)` | A web link |

Commands wrapped in others (`commandExecutorCommand`) are searched too. When
there's no target, or one an app has no screen for, `webURL` is the same place
on youtube.com; resolve it to get a target back:

```swift
if let url = item.webURL {
    let target = YouTubeNotificationsParser.target(inResolved: try await tube.resolveURLNode(url))
}
```

`id` is YouTube's `notificationId`. Without one it's built from the message
and click request, not the relative time, so it doesn't change as the
notification ages and won't alert twice.

### Marking read

```swift
if let request = item.clickRequest {
    _ = try await tube.recordNotificationClick(request)
}
```

This replays what youtube.com sends when you click a notification
(`notification/record_interactions`), so it shows as read there too. The web
client names the request's field `serializedRecordNotificationInteractionsRequest`;
if YouTube answers that with a 400, it's sent again as
`serializedInteractionsRequest`, and the first error is the one thrown.

### System notifications

`banner(for:)` splits a message into a title and body for a system
notification, with the sender as the title:

```swift
YouTubeNotificationsParser.banner(for: item)
// "Minecraft uploaded: Title"    → ("Minecraft", "New video: Title")
// the same, on a Short           → ("Minecraft", "New Short: Title")
// "Minecraft posted: “Text…”"    → ("Minecraft", "New post: Text…")
```

It knows "uploaded", "posted", "is live", "premiering now", "replied" and
"mentioned you". It reads YouTube's English wording, so it's nil for other
languages and anything it doesn't recognize; show `message` then.

## Links

`resolveURLNode` turns any youtube.com link into the call that opens it
(`navigation/resolve_url`):

```swift
let json = try await tube.resolveURLNode("https://www.youtube.com/@minecraft")
let target = YouTubeNotificationsParser.target(inResolved: json) // .video, .short, .browse or .url

let channelId = try await tube.resolveChannelId("https://www.youtube.com/@minecraft")
// "UC…"; nil when the link isn't a channel's
```

`resolveChannelId` suits @handle links, such as the ones in comment text,
which name the handle but not the channel id. Hashtag links resolve to
`FEhashtag`; see [Hashtag pages](#hashtag-pages).
