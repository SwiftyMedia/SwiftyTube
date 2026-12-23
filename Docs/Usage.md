# SwiftyTube Usage

Every snippet assumes `import SwiftyTube`. This is the shared transport and
infrastructure reference. Surface-specific guides:

- **[YouTube Music](Music.md)** - music home, library, playlists, library sync.
- **[YouTube](YouTube.md)** - feeds (and signed-out topic pages), search filters, watch/channel parsing (like counts), channel search and posts, hashtag pages, captions, video playback, seek previews, notifications.

## Client

```swift
let tube = InnerTubeClient(config: .music)   // YouTube Music
let tube = InnerTubeClient(config: .youtube) // YouTube

await tube.updateLocale(YouTubeLocale(gl: "DE", hl: "de")) // change region anytime
```

YouTube refuses every request that names a region it doesn't serve, such as `CN`, so those become `US`. `YouTubeLocale.regions` lists the ones it serves.

## Sign-in

```swift
let auth = try SessionImporter.importSession(from: cookieString)
// persist auth.cookies / .sapisid / .visitorData / .dataSyncId your way
await tube.loadState(from: store) // re-call after login/logout; store has 4 getters
```

YouTube rotates the `__Secure-*PSIDTS`/`PSIDCC` cookies on mutations. The
client absorbs `Set-Cookie` rotations into its auth state automatically —
persist `currentAuth()` again (e.g. on background) so the next launch
starts from fresh cookies.

If the exported cookies belong to a **non-default account** in a
multi-login browser profile (the `x-goog-authuser: N` header in devtools is
not 0), pass its index or mutating endpoints return
`401 UNAUTHENTICATED`:

```swift
let auth = try SessionImporter.importSession(from: cookieString, authUserIndex: 1)
```

### Webview sign-in

When a session is captured from a WKWebView instead of a pasted cookie
string, three steps are **required**. Skipping any of them produces a
healthy-looking 200 everywhere while authenticated endpoints (`account/account_menu`,
liked-songs sync) silently answer as an anonymous guest:

```swift
// 1. Present Google's login with the DESKTOP Safari user agent - Google
//    serves a cookie-incomplete mobile flow to mobile UAs.
webView.customUserAgent = LoginWebviewHarvest.userAgent

// 2. Poll for the harvest; do NOT read the cookie store once. The first
//    snapshot after the redirect is incomplete - Google reissues the
//    rotating __Secure-1PSIDTS/3PSIDTS through the redirect chain and the
//    landing page's first seconds.
let session = await LoginWebviewHarvest.collectSession(from: webView)
//    -> (cookies, sapisid); nil after 25s - ask the user to log in again.

// 3. Load it into the client.
await tube.loadState(from: store)
```

Rules `collectSession` (and everything below) are built around:

- The session cookie map is the **youtube.com cookie family only**. Google
  issues one family per auth domain (`.google.com`, `.google.com.hk`, …)
  with different domain-derived values, and a browser never sends
  `.google.com` cookies to a youtube.com host — mixing a google family's
  values into the overlapping youtube names (HSID/SSID/SID/…) makes every
  request answer as anonymous.
- Fresh `__Secure-1PSIDTS`/`__Secure-3PSIDTS` tokens live only in that
  youtube.com family; a session without them is rejected as expired.

### Refreshing a stale session

Google keeps rotating the yt-domain tokens, and a session reconstructed
from a webview too long ago can go stale overnight. Loading
music.youtube.com again does not re-mint anything — only a
**accounts.google.com round trip** does (`SessionTokenRefresher`, same rules
as above, offscreen). Run it once when `account/account_menu` starts
answering guest-shaped with a valid-looking session:

```swift
let reissued = await SessionTokenRefresher.shared.refreshRotatedTokens(baseCookies: savedCookies)
// empty -> re-login needed; otherwise persist `reissued`, re-call
// loadState, and confirm via accountInfo() (should be non-guest now)
```

Keep `shouldContinue` false-able (dismiss/login-already-imported guards) and
always confirm the refresh worked through `accountInfo()` — a guest-shaped
menu is the only visible symptom of any of this going wrong.

## Artwork quality

YouTube serves every size from one URL via a `w<n>-h<n>` hint, and sources
run to ~1400px, so asking up is free. `ArtworkURLs` rewrites thumbnail URLs
for a given pixel size, and exposes a per-surface ladder so each surface
shares one cache entry:

```swift
ArtworkURLs.artwork(url, at: 1200)   // rewrite the hint on a CDN URL
ArtworkURLs.highRes(url)              // same, at the player rung
ArtworkURLs.sized(url, width: 480, height: 480)
ArtworkURLs.rung(for: 450)            // 480 — smallest ladder rung covering it
ArtworkURLs.maxResVariant(url)        // ytimg → maxresdefault (strip ?sqp=…)
ArtworkURLs.sdVariant(url)            // ytimg → sddefault (more likely to exist)
ArtworkURLs.fallback(for: videoId)    // guaranteed hqdefault
```

Rungs: rows 160, cards 480, headers 720, player 1200. Video thumbnails
(ytimg) carry no size hint — swap `hqdefault` via `maxResVariant`/`sdVariant`
instead of rewriting.

## Transport

A page comes back as a `JSONNode`, which every parser takes. All calls take
optional `client:` / `locale:` overrides. Browse ids, search filters and
parsers differ per surface; see [Music](Music.md) and [YouTube](YouTube.md).

```swift
let page = try await tube.browseNode(browseId: browseId)
let page2 = try await tube.browseNode(continuation: token)
let results = try await tube.searchNode(query: "lofi")
let upNext = try await tube.nextNode(videoId: id, playlistId: playlist) // or nextNode(continuation:)
let typed: PlayerResponse = try await tube.playerResponse(videoId: id)

// Collect all pages instead of handling continuations by hand:
let items = try await tube.paginateNode(
    browseId: browseId,
    parse: { MyParser.items(from: $0) },
    continuation: { MyParser.token(from: $0) }
)
```

If two callers ask the same client for the same page at the same time,
`browseNode`, `searchNode` and `nextNode` download it once and give both the
answer. Nothing is kept afterwards, so asking again always asks YouTube.
Cancelling one caller doesn't affect the others.

### Reading a page yourself

`JSONNode` reads the response once and only looks up what you ask for, so it's
much faster than `[String: Any]` on YouTube's big pages. Anything missing is
nil or empty:

```swift
let page = try await tube.browseNode(browseId: browseId)
page.at("header", "pageHeaderRenderer", "pageTitle")?.string
for tab in page.at("contents", "twoColumnBrowseResultsRenderer", "tabs").elements { … }

page.first("videoOwnerRenderer")          // the first one, however deep
page.forEach(["lockupViewModel", "videoRenderer"]) { row, _ in
    row["title"]?.text                    // joined `runs`, else `simpleText` or `text`
    row.thumbnailURL                      // the largest
    return true                           // false stops
}
let node = try JSONNode(data)             // from bytes of your own
```

### Moving from `[String: Any]`

The calls and parsers that take or return a dictionary still work, but are
marked deprecated and will go in a later version. Each one reads the page
twice. To move:

| Before | Now |
| --- | --- |
| `browse`, `search`, `next`, `resolveURL`, `paginate` | the same name + `Node` |
| `musicQueue`, `musicSearch`, `musicSearchSuggestions` | the same name + `Node` |
| `notificationMenu`, `unseenNotificationCount`, `accountsList`, `accountMenu`, `transcript` | the same name + `Node` |
| `fetchPlaylistRows` + `YouTubeMusicPlaylistParser.page(firstPage:rows:)` | `playlistPage(playlistId:)` |
| `json["a"] as? [String: Any]` | `page["a"]` |
| `InnerTubeJSON.runsText(dict)` | `node.text` |
| `InnerTubeJSON.musicThumbnailURL(dict)` | `node.thumbnailURL` |

`player` and the calls that change something (likes, comments, playlist edits,
reports) still answer with a dictionary, and the parsers for those answers
aren't deprecated.

## Comments

Video comments ride the same `/next` transport. Use the **YouTube** config
(`.youtube`, WEB client) — the Music config's default `.webRemix` client does
not return the comments section; you can also force `client: .web` on any call.

### Loading and paging

```swift
// Seed token from the watch page's next response:
let watch = try await tube.nextNode(videoId: id)
let token = CommentsParser.findInitialCommentsToken(in: watch)
// …or YouTubeWatchParser.watch(in: watch, videoId: id).commentsContinuation

let page: CommentsPage = CommentsParser.parseCommentsPage(
    try await tube.nextNode(continuation: token)
)
page.items           // [CommentItem]
page.totalCountText  // "1,234 Comments" (display only)
page.nextPageToken   // feed into tube.nextNode(continuation:) for more
page.sortTokens      // [CommentSort: String] — see Sorting below
page.createCommentParams  // needed to post, nil when signed out
```

`CommentItem` carries the rendered text (`runs` → join with
`CommentsParser.plainText(for:)`), author, `likeCountText`, `replyCount`,
`replyContinuation`, plus the **server-issued action tokens** for mutations
below. All tokens are `nil` for signed-out viewers — YouTube only ships them
on signed-in payloads.

A channel post's comments live on the post's own page and page with
`/browse` instead; see [YouTube → Post comments](YouTube.md#post-comments).

### GIFs

A GIF posted under a comment comes as `comment.image`, nil when there's none:

```swift
if let image = comment.image {   // CommentImage
    image.url          // the largest source; a GIF is an animated WebP
    image.width        // 498
    image.height       // 498
    image.aspectRatio  // width over height, to size it before it loads
    image.isAnimated   // a GIF rather than a still picture
}
```

The comment's own entity doesn't hold it. YouTube sends it in a separate
`commentSurfaceEntityPayload` under `frameworkUpdates`, found through the
view model's `commentSurfaceKey`, as a `commentImageAttachmentViewModel`.
The parser takes the widest of its sources and adds "https:" to a link
that starts with "//". `aspectRatio` is YouTube's own figure, else width
over height when both are known. `isAnimated` comes from the image's
`imageFormatHint` (`IMAGE_FORMAT_ANIMATED_WEBP`) or an "animated" URL.

### Sorting

The header hands back one continuation token per sort order; switching sorts
is just another `nextNode(continuation:)`:

```swift
let top = page.sortTokens[.top]        // "Top comments"
let newest = page.sortTokens[.newest]  // "Newest first"

let sorted = CommentsParser.parseCommentsPage(
    try await tube.nextNode(continuation: newest!)
)
```

### Replies

A comment's `replyContinuation` opens its thread:

```swift
if let replyToken = comment.replyContinuation {
    let replies: CommentRepliesPage = CommentsParser.parseRepliesPage(
        try await tube.nextNode(continuation: replyToken)
    )
    replies.items        // [CommentItem], flattened
    replies.nextPageToken  // more replies, same loop
}
```

### Replying

Each comment's reply button carries its server-issued `createReplyParams`.
They aren't on `CommentItem`, so read them from the same page, keyed by
comment id:

```swift
let node = try await tube.nextNode(continuation: token)
let page = CommentsParser.parseCommentsPage(node)
let replyParams = CommentsParser.replyParams(in: node) // [commentId: createReplyParams]

if let params = replyParams[comment.id] {
    let json = try await tube.createCommentReply(params: params, text: "Thanks!")
    if json["showErrorAction"] != nil {
        // rejected (rate limit, empty text, …)
    } else if let reply = CommentsParser.createdReply(in: json) {
        // the new reply as a CommentItem, ready to show under the comment
    }
}
```

`replyParams(in:)` is empty signed out, where the reply button only asks you
to sign in.

### Voting (like / dislike)

```swift
// Pick the token matching the transition you want:
let action = direction == .like
    ? (comment.voteState == .liked ? comment.unlikeAction : comment.likeAction)
    : (comment.voteState == .disliked ? comment.undislikeAction : comment.dislikeAction)

let json = try await tube.performCommentAction(action: action!)
let ok = (json["actionResults"] as? [[String: Any]])?.first?["status"] as? String == "STATUS_SUCCEEDED"
// The response carries no framework updates — apply the new
// CommentVoteState (.liked/.disliked/.indifferent) locally.
```

### Posting a comment

```swift
guard let params = page.createCommentParams else { return } // signed out

let json = try await tube.createComment(params: params, text: "Hello!")
if json["showErrorAction"] != nil {
    // rejected (rate limit, empty text, …)
} else if let created = (json["actions"] as? [[String: Any]])?.first?["createCommentAction"] {
    // success — the created comment renderer is in `created`
}
```

`createCommentParams` embeds the video id, so there is no separate target
field. It is only present on the initial comments page (header simplebox),
not on continuation pages.

### Editing and deleting your comments

Both replay tokens from the comment's own menu items; both report success via
`actionResults`:

```swift
// Edit — `editParams` comes from the Edit menu item:
let json = try await tube.updateComment(params: comment.editParams!, text: "Updated text")
let ok = (json["actionResults"] as? [[String: Any]])?.first?["status"] as? String == "STATUS_SUCCEEDED"

// Delete — `deleteAction` is a performComment-action token:
let json2 = try await tube.performCommentAction(action: comment.deleteAction!)
let deleted = (json2["actionResults"] as? [[String: Any]])?.first?["status"] as? String == "STATUS_SUCCEEDED"
```

### Reporting a comment

YouTube's report flow is a multi-step state machine: open the panel, then
advance it with `/flow` until the server returns the confirmation step.

**1. Open the panel** — `reportParams` is the Report menu item's
`showEngagementPanelEndpoint.globalConfiguration.params`:

```swift
let json = try await tube.abuseReportPanel(params: comment.reportParams!)
guard let panel = CommentsParser.parseReportPanel(json) else { return }
// panel.reasons            — [CommentReportReason] (key + localized text + command)
// panel.flowState          — the flow-state entity to echo back on every /flow call
// panel.flowStateEntityKey — its key
// panel.flowId / .targetId — route (both "abuse_report_flow" in practice)
```

**2. Select a reason** (mutate the entity locally, exactly like the web's
radio handler — the POST happens on submit):

```swift
guard var abuse = panel.flowState["abuseReportFlowState"] as? [String: Any] else { return }
let reason = panel.reasons.first { $0.key == "SPAM" }! // SEXUAL, VIOLENCE, HATE,
                                                        // HARASSMENT, DANGEROUS,
                                                        // SUICIDE_SELF_HARM_OR_EATING_DISORDERS,
                                                        // MISINFORMATION, CHILD_ABUSE,
                                                        // TERRORISM, SPAM
abuse["reasonKey"] = reason.key                    // required — 400 INVALID_ARGUMENT without
abuse["navigationEnabled"] = true
abuse["isReportFormDirty"] = true
abuse["navigationCommand"] = reason.command        // the step's getFlowCommand
var state = panel.flowState
state["abuseReportFlowState"] = abuse
```

**3. Advance the flow:**

```swift
let update = CommentsParser.parseReportFlowUpdate(
    try await tube.abuseReportFlow(
        flowState: state,
        flowStateEntityKey: panel.flowStateEntityKey,
        flowId: panel.flowId,
        targetId: panel.targetId
    )
)
```

`update.outcome` is one of:

- `.steps([[String: Any]])` — advanced; classify each (unwrapped) step with
  `CommentsParser.parseReportStep(_:)` → `step.page`:
  - `.reasons` — reason list (also what the panel returns first)
  - `.details(CommentReportDetailsPage)` — optional free-text step; read
    `abuse` from the current `state["abuseReportFlowState"]`, set
    `abuse["userComments"] = text` (respect `page.maxChars`), then assign it
    back to `state["abuseReportFlowState"]` alongside
    `state["flowFormState"] = ["isValid": true]` before the next advance
  - `.confirmation` — **the report was accepted**; stop here
  - `.signIn` — YouTube wants a session
- `.failure(String?)` — the server rejected our state; carries its toast text
  (e.g. `"Something went wrong. Try again later."` when signed out)
- `.noOp` — 200 without an `updateFlowCommand`; the state wasn't accepted

```swift
if case .details(let page) = step.page,
   var abuse = state["abuseReportFlowState"] as? [String: Any] {
    abuse["userComments"] = String(text.prefix(page.maxChars))
    state["abuseReportFlowState"] = abuse
    state["flowFormState"] = ["isValid": true]
}
```

After each advance, adopt the replacement entity and re-read its route:

```swift
if let newState = update.flowState {
    state = newState
    if let key = update.flowStateEntityKey { /* use for the next call */ }
    if let abuse = state["abuseReportFlowState"] as? [String: Any],
       let command = abuse["navigationCommand"] as? [String: Any], !command.isEmpty {
        let route = CommentsParser.flowRoute(from: command) // (flowId, targetId)
    }
}
// Prefer the step matching state["currentStepId"]; fall back to the last step.
```

The panel call works signed-out (YouTube gates the submission server-side and
answers the first `/flow` with a toast instead).

## Channel notifications

The subscription bell's per-channel preference (all / personalized / none)
lives behind `notification/modify_channel_preference`. Its `params` are
server-issued per (channel, video, preference) — the client can't build them —
so the call fetches the web `/next` for a video on that channel, lifts the
matching endpoint out of the bell menu, and echoes it back:

```swift
try await tube.setChannelNotificationPreference(
    videoId: videoOnThatChannel,   // any video by the channel
    channelId: channelId,
    preference: .all,              // .personalized / .none
    client: .web                   // the bell menu only ships on web
)
```

Requires an active subscription — calling it on an unsubscribed channel
fails. Subscriptions created through `subscribe(channelId:)` carry the
server-issued `subscribeEndpoint` params automatically (harvested from the
channel page), which is what marks them notification-enabled; a bare
`channelIds`-only subscribe leaves the bell unable to enable `.all` /
`.personalized`. YouTube occasionally answers the modify endpoint with a
bare 400 even for freshly minted params; retry later rather than rebuilding
the request. `YouTubeNotificationPreference` is `String`-raw-valued and
`Codable` if you want to persist the choice.

Read the current value back from the same menu:

```swift
let current = try await tube.channelNotificationPreference(
    videoId: videoOnThatChannel, channelId: channelId, client: .web
) // .all / .personalized / .none, nil when the bell menu isn't present
```

## Play a stream

Walks the fallback chain, mints PoTokens lazily, validates, caches - returns the first working stream:

```swift
var request = StreamResolveRequest.playback(videoId: id)
request.options.audioQuality = .high
let result = try await StreamFallback.resolveFirstValid(
    request, using: tube, providers: .live
)
// result.streamUrl, .title, .author, .duration, .loudnessDb, ...

let download = StreamResolveRequest.download(videoId: id) // no cache, AAC preferred
```

Signed out, two things happen before a URL comes back:

- A client with no visitor data gets some first (one `guide` call, about
  150 ms, once). VISIONOS returns no streams without it, and its own replies
  never include one.
- A web-client URL (WEB_REMIX, WEB) longer than about 1 MB is checked at its
  tail. Signed out, googlevideo stops serving those URLs after about the first
  MB unless it accepts the GVS PoToken. When it doesn't, the client counts as
  failed instead of returning a URL that 403s on open.

PoTokens are minted from the start of the resolve, alongside the clients
tried first. A web client's `/player` request does not wait for them: it
carries the player PoToken only if minting has already finished (yt-dlp sends
none for web_music), and the GVS token is awaited only when it is appended to
the stream URL (`&pot=`). So a cold first mint overlaps the request and the
cipher instead of coming before them.

The chain stops early in two cases:

- A client answers "This content isn't available, try again later": YouTube
  has rate-limited the session, and the other direct clients give the same
  answer for that video. They are skipped; web clients are still tried. The
  next resolve starts from the top again.
- A client answers "YouTube is no longer supported in this application or
  device": that client version is retired. The `InnerTubeClient` skips it
  from then on.

Some sessions and guest ids are refused by the direct clients for as long as
they last ("Precondition check failed", or signed out "Sign in to confirm
you're not a bot"). The `InnerTubeClient` then asks as up to three new guests
and keeps the first one YouTube accepts for those clients. If it refuses all
three, no new ones are tried for 30 seconds.

Each URL gets a 1 KiB Range request for its end before it comes back (one
round trip, 40 to 120 ms): ANDROID_VR URLs can serve only the first minute. An
app that can recover from a URL its player cannot open can
skip that check for clients whose URLs passed it in the last 10 minutes:

```swift
var request = StreamResolveRequest.playback(videoId: id)
request.policy.trustRecentlyValidatedClients = true
let result = try await StreamFallback.resolveFirstValid(request, using: tube, providers: .live)

// Later, if the player cannot open result.streamUrl (or it dies mid-play):
await StreamFallback.streamFailed(videoId: id, using: tube)
// drops the cached URL and the trust, so resolving again checks the URL
```

`.live` wires the shared cipher fetcher, SwiftyJS cipher engine, config
store, and format tracking. Add yours:

```swift
var providers = StreamResolveProviders.live
providers.poTokenProvider = { videoId in
    try? await PoTokenGenerator.shared.generate(videoId: videoId, sessionId: mySessionId)
}
providers.resolvedFormatHandler = { info in
    // persist info.itag / .mimeType / .playbackUrl for tracking
}
```

One client, no loop:

```swift
let result = try await StreamResolver.resolve(
    videoId: id, client: .androidVr1_65_10, using: tube, providers: providers
)
let ok = await StreamResolver.validateStream(url: result.streamUrl)
```

A client that fails twice in a row is tried last for 2 minutes, and one whose
URL googlevideo rejected for 10 minutes; a success clears it. Each
`InnerTubeClient` keeps its own record, and a video that simply can't play
doesn't count.

The size of a resolved stream, from a HEAD request (googlevideo URLs only):

```swift
let bytes = await tube.mediaContentLength(of: URL(string: result.streamUrl)!)   // nil if unknown
```

### SABR

A web client (WEB_REMIX, WEB) can answer with SABR only: formats with neither
a URL nor a cipher, plus a `serverAbrStreamingUrl`. `resolveFirstValid` then
streams the audio through `SabrProxy`, which serves it to the player as one
ordinary file on `127.0.0.1` with Range support, so seeking works. The
returned `streamUrl` is that local URL. Downloads don't use it.

```swift
// The same thing on its own; nil when the response has no SABR stream
let result = try await StreamFallback.resolveSabr(videoId: id, using: tube, providers: providers)
await SabrProxy.shared.stop()   // ends every session and frees their memory
```

The GVS PoToken is minted only if googlevideo asks for one.

### TV sign-in

A Google sign-in as the YouTube TV app, entered on another device. Stream
resolution uses it only for Premium-quality audio: with a token, the TV client
is asked as well, and its stream is kept only when its bitrate is higher.

```swift
let signIn = TVSignIn()
let code = try await signIn.requestCode()
// show code.userCode and code.verificationURL (www.google.com/device)
var tokens = try await signIn.waitForTokens(code)   // polls until entered; .denied, .codeExpired
// keep tokens (Codable) in the keychain

var providers = StreamResolveProviders.live
providers.tvAccessToken = { await myStore.currentAccessToken() }

if tokens.isExpiring() { tokens = try await signIn.refresh(tokens) }   // .signedOut: sign in again
await signIn.revoke(tokens)
```

Downloads and video requests don't use it, nor `audioQuality` `.low`/`.medium`.
Google has been restricting this sign-in; it can stop working at any time.

For video (muxed, split or HLS), live streams and streams that haven't
started yet, see [YouTube → Live streams](YouTube.md#live-streams).

Report watch progress with the player's `sts`/`lact` tracking URL when the
surface needs it: `try await tube.registerPlayback(trackingUrl: url, playlistId: pl)`.

## Watch page extras

`YouTubeWatchParser.watch(in:videoId:)` also reads the "most replayed" graph (`heatmap`), the creator's cards
(`infoCards`) and the video's `reportParams`, which start the same flow as [reporting a comment](#reporting-a-comment).

```swift
let elements = try await client.endScreen(videoId: id)        // positions are fractions of a 16:9 picture
let cards = try await client.timedInfoCards(videoId: id)      // signed in, `next` leaves out the times
let clip = try await client.clip(url: "https://www.youtube.com/clip/…")  // videoId, startSeconds, endSeconds

if let event = try await client.upcomingEvent(videoId: id) {  // nil once it has started
    try await client.setUpcomingReminder(event, isOn: true)   // "Notify me"; signed in only
}
```

Topic pages (Gaming, News, Podcasts…) and their shelves' full lists. Podcasts needs `podcastsParams`:

```swift
let page = try await client.explorePage(YouTubeBrowseTarget(browseId: YouTubeFeeds.Topic.news))
page.tabs; page.shelves    // each with videos, playlists, channels or games
page.list                  // instead of shelves on a plain list; page.continuation has more
```

Restricted Mode, for every request after it: `await client.updateRestrictedMode(true)`.

## Volume normalization

`loudnessDb` is how much louder than YouTube's target a stream is, in dB.
YouTube turns louder streams down by the difference and plays quieter ones as
they are; `VolumeNormalization` does the same:

```swift
let gain = VolumeNormalization.gainDb(forLoudnessDb: result.loudnessDb)   // 6.2 dB loud → -6.2
let volume = VolumeNormalization.volume(forLoudnessDb: result.loudnessDb) // the same as a factor, 0.49
```

The gain is never above 0, and nil loudness gives 0 (full volume).
`resolveFirstValid` returns it on `PlaybackResult.loudnessDb`, and
`resolveVideoStream` on `ResolvedVideoStream.loudnessDb` (nil while live).
Both take the chosen format's own figure, else the video's
(`playerConfig.audioConfig`); from a typed `/player` response,
`response.loudnessDb(of: format)`.

## Durations

Never throws - cached value, fresh fetch, or nil while another task fetches:

```swift
if let seconds = await tube.resolveDuration(videoId: id) { ... }
// completion posts NotificationCenter .durationDidUpdate with ["videoId": id]
```

Each lookup is a `/player` request, and at most four run at once; the rest
wait their turn. A lookup whose task is cancelled before its turn (a row that
scrolled away) returns nil without a request.

A video's length never changes, so keep them between launches. Call this once
at launch, before the first lookups:

```swift
let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
DurationCache.persist(to: caches.appendingPathComponent("SwiftyTube/durations.json"))
```

It loads the saved durations and writes new ones there (2 s after a change,
newest 5,000 kept).

## PoTokens and cipher (standalone)

```swift
let tokens = try await PoTokenGenerator.shared.generate(videoId: id, sessionId: sid)
// tokens.playerRequestPoToken → /player body, .streamingDataPoToken → &pot=

let sts = try await PlayerJsFetcher.shared.getSignatureTimestamp()
let url = try await CipherExecutor.shared.resolveCipherURL(cipherText: cipher)
let config = await PlayerConfigStore.shared.config(for: hash)
```

Cipher runs on [SwiftyJS](https://github.com/SwiftyMedia/SwiftyJS): player.js is compiled once per
player in JavaScriptCore on a background queue (about 60-100 ms, against
300 ms or more for the hidden WebView's cold start) and each signature or `n`
call then takes well under a millisecond, with no main-thread hops. Registry
hints are used when the player is known; for a new player SwiftyJS reads
them from the source itself and checks them before use, so a rotation does
not wait on a registry refresh. When the registry later learns new hints for
a player that is already compiled, they are checked in the loaded player (a
few milliseconds) rather than compiling it again. Only the player in use stays
loaded: an older one is dropped 30 s after its last use, and on a memory
warning. There is no WebView cipher path any more:
if SwiftyJS cannot sign a stream, that client fails and the fallback chain
moves on to the next one.

Warm it up so the first ciphered stream never waits for the compile:

```swift
// At launch, at utility priority (downloads player.js if it isn't cached):
CipherExecutor.shared.prewarm(allowNetwork: true)
// PoToken WebView + minter, off the playback path:
PoTokenGenerator.shared.prewarm()
```

The PoToken warm-up is the bigger of the two: the first mint launches
WebKit's web content, GPU and networking processes (about 0.6 s on a
simulator) before BotGuard can run, and a resolve that has to wait for it
starts that much later. Concurrent `generate` calls share one page load and
one minter setup, and a resolve that ends early (a direct client answered)
does not cancel it, so the next song finds the minter ready.

`StreamFallback` also calls `providers.prepare` (set by `.live`) when a
resolve first reaches a client that signs its streams (WEB_REMIX, WEB and the
TV clients). It compiles the player at the resolve's priority, in parallel
with that client's PoToken wait and InnerTube request. Songs a direct client
answers never load player.js.

player.js stays on disk; every 6 h the current player hash is checked again
(one small request, shared by everything that needs the player at that
moment), and the ~3 MB player is downloaded only when the hash has changed.

PoTokens stay on the WebView: BotGuard only issues an integrity token to a
real browser engine, and a headless JavaScriptCore page does not get one.

`po_token.html` ships with the package; apps with their own copy keep working as a fallback.

## Parsing helpers

Links people paste, from youtube.com, youtu.be and music.youtube.com:

```swift
switch YouTubeLink(text) {
case .video(let id)?: ...          // watch, shorts, youtu.be
case .playlist(let id)?: ...
case .album(let id)?: ...          // MPRE… browse id, or an OLAK5uy_ album playlist
case .artist(let channelId)?: ...
case nil: ...                      // not a YouTube link: search for it
}
```

For the answers that are still dictionaries, nil instead of crashes:

```swift
InnerTubeDecode.dict(at: ["contents", "x"], in: json)
InnerTubeDecode.string(at: [...], in: json)
InnerTubeDecode.intFromStringOrInt(value) // String-or-Int fields
InnerTubeDecode.continuationToken(in: shelf)
```

## Keychain, HTTP, logging

```swift
let store = SecureStore(service: "com.myapp.session")
try store.save(data, for: "key")
let data = try store.load(for: "key") // throws .notFound when missing

let (data, response) = try await HttpClient.validatedData(for: request)
try await RetryPolicy.innerTube.run({ try await fetch() }, isRetryable: { _ in true })

SwiftyTubeLog.handler = { message, level in myLogger.log("\(level): \(message)") }
// default forwards to os.Logger, subsystem "SwiftyTube"
```
