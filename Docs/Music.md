# YouTube Music

Music-specific browsing, library and sync. Shared transport, streams, PoTokens
and helpers live in [Usage](Usage.md).

```swift
let tube = InnerTubeClient(config: .music)
```

## Browse, search, player

Feeds are browse ids; the same transport drives music shelves and search:

```swift
let home = try await tube.browse(browseId: "FEmusic_home")
let page2 = try await tube.browse(continuation: token)
let results = try await tube.search(query: "lofi")
let upNext = try await tube.next(videoId: id, playlistId: playlist)
let typed: PlayerResponse = try await tube.playerResponse(videoId: id)

// Collect all pages instead of handling continuations by hand:
let items = try await tube.paginate(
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

`.addVideo(videoId:setVideoId:)`, `.removeVideo(setVideoId:)`, `.renamePlaylist(name:)` build the action dicts. Pair local-then-remote writes with `OptimisticMutation.attemptingRemote(remote, rollback:)`.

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

## Library sync

The `Sync` module owns library orchestration; your database stays yours.
Conform a store to `LibrarySyncStore` (batch section merges plus song /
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
