# YouTube Music

Music-specific browsing, library and sync. Shared transport, streams, PoTokens
and helpers live in [Usage](Usage.md).

```swift
let tube = InnerTubeClient(config: .music)
```

## Browse, search, player

Feeds are browse ids; the same transport drives music shelves and search:

```swift
let home = try await tube.browseNode(browseId: "FEmusic_home")
let page2 = try await tube.browseNode(continuation: token)
let results = try await tube.searchNode(query: "lofi")
let upNext = try await tube.nextNode(videoId: id, playlistId: playlist)
let typed: PlayerResponse = try await tube.playerResponse(videoId: id)

// Collect all pages instead of handling continuations by hand:
let items = try await tube.paginateNode(
    browseId: "FEmusic_liked_playlists",
    parse: { MyParser.items(from: $0) },
    continuation: { MyParser.token(from: $0) }
)
```

`LibraryBrowseParser` / `BrowseLens` parse the library shelves into
`ParsedSong` / `ParsedAlbum` / `ParsedArtist` / `ParsedPlaylist` /
`ParsedPodcast` when you need the raw rows.

## Library and account

```swift
try await tube.like(videoId: id)
try await tube.unlike(videoId: id)
try await tube.dislike(videoId: id)
try await tube.feedback(tokens: [token]) // library add/remove
try await tube.ratePlaylist(playlistId: id, rating: "LIKE") // save album/podcast to library
try await tube.editPlaylist(
    playlistId: id,
    actions: PlaylistEditAction.dictionaries([.addVideo(videoId: id)])
)
try await tube.createPlaylist(title: "Gym")
try await tube.deletePlaylist(playlistId: id)
try await tube.subscribe(channelId: id)
try await tube.unsubscribe(channelId: id)
try await tube.setChannelNotificationPreference(
    videoId: videoOnChannel, channelId: id, preference: .all, client: .web
)
let me = try await tube.accountInfo() // name, optional email/handle/avatar/channelId

// Watch history, grouped into date sections ("Today", "Last week", ...)
let history = try await tube.musicHistory()
// history.sections[].title / .items[].song (ParsedSong) / .removeToken
try await tube.removeFromMusicHistory(item)
try await tube.recordWatch(videoId: id) // mark watched — lands in music history
```

`.addVideo(videoId:setVideoId:)`, `.removeVideo(setVideoId:)`, `.renamePlaylist(name:)`, `.moveVideoAfter(setVideoId:predecessorSetVideoId:)` and `.moveVideoBefore(setVideoId:successorSetVideoId:)` build the action dicts — the move actions are what YouTube Music's drag-reorder sends (`ACTION_MOVE_VIDEO_AFTER`/`BEFORE`; omit the predecessor/successor to move to the top/end). Pair local-then-remote writes with `OptimisticMutation.attemptingRemote(remote, rollback:)`.

Liked Songs is playlist `LM` — `addToLikedSongs(videoId:)` /
`removeFromLikedSongs(videoId:)` wrap the edit (remove resolves the entry's
`setVideoId` from `VLLM` first).

## Queue, suggestions, filtered search

```swift
let queuePage = try await tube.musicQueueNode(videoId: id)      // or playlistId:
let queue = YouTubeMusicQueueParser.queue(in: queuePage)
// queue.items / queue.autoplay / queue.continuation

let answer = try await tube.musicSearchSuggestionsNode(query: "daft")
let suggestions = YouTubeMusicSearchParser.suggestions(in: answer)
// .text / .query / .params / .browseId

// Result-type filters plug into the normal search endpoint:
let songs = try await tube.musicSearchNode(query: "daft punk", filter: .songs)
// YouTubeMusicSearchFilter: .songs .videos .albums .artists .playlists
//                          .profiles .podcasts .episodes
// ignoreSpelling: true = exact match (default), false = allow corrections
```

## Artist/album shelves

`YouTubeMusicShelfParser` pulls the titled `musicShelfRenderer` sections off
artist, album and playlist browse pages — each becomes a
`YouTubeMusicSongShelf` (`title` + `[ParsedSong]`):

```swift
let artistPage = try await tube.browseNode(browseId: "UC…")
let shelves = YouTubeMusicShelfParser.songShelves(in: artistPage)
// or flat: YouTubeMusicShelfParser.songs(in: artistPage)
```

## Home, explore and detail pages

Typed page parsers; shelf items come back as `YouTubeMusicItem`
(`.song` / `.album` / `.artist` / `.playlist` / `.podcast` / `.episode`):

```swift
let home = YouTubeMusicHomeParser.page(in: homePage)           // chips, sections, continuation
let more = YouTubeMusicHomeParser.continuation(in: nextPage)   // sections, continuation
let explore = YouTubeMusicExploreParser.sections(in: explorePage) // .rows / .cards / .moods
let album = YouTubeMusicAlbumParser.page(in: albumPage)
let podcast = YouTubeMusicPodcastParser.page(in: showPage)

// The header and every page's tracks; `onPage` gets each page's songs as it arrives
let detail = PlaylistDetailService(client: tube, store: store)
let playlist = try await detail.playlistPage(playlistId: id)
// playlist.isEditable: the account owns it
```

`YouTubeMusicItemParser` parses single cards and list rows
(`song(_:)`, `album(_:)`, `twoRowItem(_:)`, `items(in:)`, ...).

## Watch-time beacon

`recordWatch` fires the lightweight `api/stats/playback` ping that marks a
history entry. The signal YouTube Music's own client sends for real
play-time tracking is `api/stats/watchtime` — a POST with a
`session_token` form body and `x-youtube-*` headers scraped from the watch
page's `ytcfg`:

```swift
try await tube.recordWatchTime(videoId: id, watchedSeconds: 42)
// or lower-level:
let cfg = try await tube.ytcfg(videoId: id)   // XSRF_TOKEN, ID_TOKEN, …
```

**Verified live:** the watchtime beacon alone returns 204 but never writes a
`FEmusic_history` row — only the playback ping does. Use `recordWatchAndTime`
to fire both signals from a single `/player` fetch (what apps playing audio
should call):

```swift
try await tube.recordWatchAndTime(videoId: id, watchedSeconds: 42)
```

`recordWatchTime`/`recordWatchAndTime` re-fetch `/player` (pass
`.web`/`.webRemix` — mobile stats URLs are accepted but never recorded) and
take `videostatsWatchtimeUrl`/`videostatsPlaybackUrl` respectively. ytcfg
tokens are cached for 10 minutes. `attestation()` exposes the raw `att/get`
challenge for `PoTokenGenerator.runAttestation`.

`subscribe(channelId:)` harvests the channel page's `subscribeEndpoint` params itself — required for `setChannelNotificationPreference` to accept `.all`/`.personalized` (see Usage.md → Channel notifications).

## Playlists, albums, artists, podcasts

`MutationService` wraps the mutations above with local-store bookkeeping and
optimistic rollback — use it instead of the raw calls when you have a
`LibrarySyncStore`:

```swift
let mutations = MutationService(client: tube, store: store)

try await mutations.likeSong(videoId: id) / .unlikeSong(videoId: id)
try await mutations.addToPlaylist(playlistId: id, songId: videoId, setVideoId: setVideoId)
try await mutations.removeFromPlaylist(playlistId: id, songId: videoId, setVideoId: setVideoId)
_ = try await mutations.createPlaylist(title: "Gym")   // returns playlistId
try await mutations.deletePlaylist(playlistId: id)
try await mutations.renamePlaylist(playlistId: id, newName: "Run")
// A whole YouTube Music playlist in one edit; songIds are its songs, for the local store
try await mutations.addPlaylistToPlaylist(playlistId: id, sourcePlaylistId: "PL…", songIds: ids)

try await mutations.saveAlbum(browseId: albumBrowseId, title: "...", thumbnailUrl: url)
try await mutations.unsaveAlbum(browseId: albumBrowseId)
try await mutations.subscribeArtist(channelId: channelId, artistId: artistBrowseId)
try await mutations.unsubscribeArtist(channelId: channelId, artistId: artistBrowseId)

try await mutations.subscribePodcast(browseId: "MPSP…", name: "Show Name")
try await mutations.unsubscribePodcast(browseId: "MPSP…")
```

Notes:

- **Albums** save by rating the album's backing `OLAK…` playlist — the
  playlist id is resolved from the album page automatically.
- **Podcasts** are library playlists, not channels: subscribe rates the
  show's `PL…` playlist (`MPSP…` browse id embeds it). `subscription/subscribe`
  rejects show ids.
- **Artists** subscribe through the artist's `UC…` channel id.

`LibrarySyncService` reads the same shelves back:
`syncLikedSongs` / `syncLikedPlaylists` / `syncSavedAlbums` /
`syncSubscribedArtists` / `syncSubscribedPodcasts` each return the remote id
set, and `syncAll(options:)` merges everything in one pass.

`RegionalCharts.trendingPlaylistId(country: "US", using: tube)` resolves a
region's charts playlist from `FEmusic_charts`.

`YouTubeMusicWatchParser.watch(in:)` turns a `/player` response into
`YouTubeMusicWatchInfo` (title, artist name/channel id, thumbnail, duration) —
the music `/next` response no longer ships the watch header, so `/player` is
the source for now-playing metadata. `YouTubeMusicArtistParser.biography(in:)`
pulls an artist page's bio; `ArtistCredits.parse(runs:)` splits byline runs
into `(name, browseId)` pairs.

## Lyrics

YouTube Music's own lyrics, from the song's Lyrics tab:

```swift
if let lyrics = try await tube.youTubeMusicLyrics(videoId: id) {
    lyrics.isSynced   // timed lines in lyrics.lines (start/end in seconds)
    lyrics.text       // the whole text either way
    lyrics.source     // "Source: Musixmatch"
}
```

It asks the iOS Music app's lyrics page first, the only one that can carry
timing, and the web page if that is refused. Signed out, the iOS page
currently has the lines without timing, so expect plain lyrics; nil means the
song has no Lyrics tab. The parsers (`YouTubeMusicLyricsParser`) work on raw
`/next` and `/browse` responses too.

## Uploads

Music the account uploaded to YouTube Music. Everything needs a signed-in session (`tube.canManageUploads`);
a guest gets `MusicUploadError.signInRequired` before any request.

```swift
let songs = try await tube.uploadedSongs()          // [UploadedSong], all pages

// mp3, m4a, wma, flac, ogg or opus under 300 MiB, streamed from disk
try await tube.uploadSong(fileURL: url)
// YouTube Music lists it in uploadedSongs() once it has processed the file, about a minute later

try await tube.deleteUpload(entityId: songs[0].entityId!)
```

`MusicUploads.validate(fileName:byteCount:)` runs the same checks up front.
A file the account already has throws `.alreadyUploaded` (HTTP 409).
Uploaded tracks play only for their owner through the signed-in web client:
resolve them with `ClientFallbackChain.uploads` as the request's chain.

### Playlist covers

```swift
// The account's own playlist, bare or VL… id; the image goes through the same upload service
try await tube.setPlaylistCover(playlistId: "PL…", imageData: jpeg)
try await tube.removePlaylistCover(playlistId: "PL…")   // back to YouTube Music's own cover
```

Failures throw `PlaylistCoverError`; the playlist only changes once the image is accepted.
`.refused` carries YouTube's reason when it gives one; accounts without a verified phone number get it.

## Library sync

The sync code (`SwiftyTube/Music/Sync/`) owns library orchestration; your
database stays yours. Conform a store to `LibrarySyncStore` (batch section merges plus song /
playlist / artist / album / podcast primitives), then drive the actors:

```swift
let store: any LibrarySyncStore = MyStore()
let tube = InnerTubeClient(config: .music)
let sync = LibrarySyncService(client: tube, store: store)
let mutations = MutationService(client: tube, store: store)
let incremental = IncrementalSyncService(client: tube, librarySync: sync)

let options = LibrarySyncOptions(syncArtists: true, syncSongs: true /* ... */)
let result = await sync.syncAll(options: options) {
    await likes.refresh()
}
await incremental.checkAndSyncIfStale(options: options)

try await mutations.likeSong(videoId: id)
try await mutations.addToPlaylist(playlistId: id, songId: videoId)
_ = try await mutations.createPlaylist(title: "Gym")
```

`SyncSong` / `SyncPlaylist` carry the same preserve-on-merge policy the actors apply.
