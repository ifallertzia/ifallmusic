# Sidify 2.15.0

## The update check works on mobile data again

- **No more "Could not check".** The old check asked GitHub's API and nothing
  else — and on Indian mobile data a whole carrier's phones share one IP and
  spend the API's small hourly budget long before Settings is opened. A
  refusal there was read as "the server did not answer", which was never
  true. The check now reads the release's own download links first, which
  spend no API budget at all, and only asks the API for the release notes.
- **When something does go wrong, it says which.** A spent GitHub budget is
  named as exactly that — not blamed on the connection — and a missing APK
  is reported as a broken release. Every failure state carries a **Download
  in browser** action that opens the release page, where the APK sits behind
  no API.
- **A dropped download no longer starts over.** The APK is fetched into a
  partial file and resumed with an HTTP range, a stall gives up after 45
  seconds instead of hanging, and a retry after backing out of the installer
  reuses the file already on disk. A download is pinned to the release it
  came from, so a partial from one version can never be stitched onto
  another.

## The interface, redrawn from BitChord

- **The welcome is BitChord's.** A full-bleed colour mesh — six palettes,
  crossfading on a timer — under the app's wordmark, *Millions of songs,
  stream on Sidify* in the display face, and **What should we call you?**
  over one pill name field set in the heading's own weight. Next saves the
  name, then the page becomes the welcome's second page: what the app does,
  in three lines, and one **Start listening** capsule that crossfades into
  the shell.
- **Home** opens on the greeting row with the round avatar, and now carries
  BitChord's **New music videos** shelf — real videos in 16:9 cards with a
  play badge, which start in video mode.
- **The player** is BitChord's now-playing. A video song opens with its
  picture across the top at its own 16:9, the sleeve and an **Artwork mode**
  switch below it; a corner sound switch lets the video's own track join the
  audio (muted by default, the song's audio is what plays); the scrubber is
  the hairline capsule — no thumb, thickens under a finger — in the player
  and in fullscreen video.
- **The software-update notice** is the iOS-style *Software Update* alert: a
  narrow frosted card, the version line, a progress hairline while the APK
  downloads, the release notes as plain prose, and stacked full-bleed
  actions — Download now / Remind me later, Install now / Later, and Try
  again when a download fails.
- **The floating bar** picks tabs up on a horizontal drag as well as a tap,
  the way BitChord's selection lens does.
- **Nothing else moved.** Same package id, same release key, same library,
  settings and downloads, so this installs straight over the previous build.

# Sidify 2.14.0

## The old logo is back — and Movies points at SidStream

- **The logo is the cartoon listener again.** The round guy lost in his
  headphones, with "I fall music" beside him, is the logo everywhere a person
  can look: the launcher icon, the splash, the home header, the welcome
  screen, Settings and the update dialog. It is the artwork first uploaded as
  `I Fall Music Cartoon Logo.png`, kept as `assets/branding/ifall_cartoon_logo.png`.
- **A Movies button is back on Home**, in the spot the Movies switch used to
  sit. It no longer switches modes: it opens a page that says movies and TV
  shows are now at another app — **SidStream** — shows three screens of that
  app, and has one **Download SidStream** button.
- **The download runs in the app.** Tapping the button pulls the latest
  SidStream APK with a live size and percentage, then opens Android's
  installer. Leaving the page or tapping Cancel abandons the download, and an
  interrupted one is never handed to the installer. SidStream installs beside
  Sidify — this app's library, settings and downloads are untouched.
- **Nothing else moved.** Same package id, same release key, same library,
  settings and downloads, so this installs straight over the previous build.

# Sidify 2.13.0

## Music videos on songs — and Movies is gone

- **Songs can show their video now.** When a song is a music video, its
  picture plays where the sleeve used to be — in the mini player, in the
  full player at 16:9, and across the whole screen sideways from the
  fullscreen button. The picture is a second, silent player held to the
  audio clock (the way BitChord does it): the song's sound, cache, EQ and
  crossfade are untouched, and no video data is spent while the screen is
  off or the player is closed.
- **Video quality, your pick.** The box in the video's corner names what
  is playing (HD, FullHD, 4K…) and opens the quality list: Auto — 1080p
  on Wi-Fi, 480p on mobile data — or any height the video offers, held
  from then on. "Audio only" switches a video back to its artwork.
- **The look follows BitChord.** The type scale is set one cut lighter
  with Apple Music's spacing, the colour scheme is monochrome (white in
  dark mode, black in light — the red is reserved for the brand and
  now-playing), and the frosted glass bars sit a touch denser.
- **Movies & Series has been removed entirely** — the mode chooser, the
  catalogs, downloads, library and the movie player are all gone, along
  with the bundled libmpv video libraries only it used. The app opens
  straight onto the music tabs and is noticeably lighter for it. Song
  downloads, your library and settings are unaffected.

# Sidify 2.12.0

## Movies — a new player, and the catalog cleaned up

- **A redesigned video player.** Portrait shows the video on top with the
  title, rating, genres, storyline, servers and related titles underneath;
  turn the phone (or press Fullscreen) and the video fills the screen. Both
  layouts share one player, so rotating never reloads the stream — position,
  speed, quality, audio and subtitles all carry over.
- **Playback Settings and Subtitles in glass sheets.** Speed, Quality and Audio
  each open their own list of the options the title really has; subtitles have
  their own CC button.
- **Lock.** One tap hides every control and ignores touches until the lock chip
  is tapped again — the back button included.
- **Picture-in-picture, aspect ratio and Play on TV.** The player can shrink
  into a floating window, cycle Fit / Fill / Stretch / 16:9 / 4:3 with a short
  on-screen label, and open Android's Cast screen to mirror to a TV.
- **Continue watching.** Leaving a movie, an episode or a downloaded file
  part-way through and opening it again resumes from the same moment.
- **Share and Report** from the player, plus **My List** and **Download** right
  under the video.
- **PREMIUM is now IMAX HD.** The second catalog's badge and home rail carry
  the new name, and the source site's own name no longer appears in titles,
  descriptions, track names or downloaded file names.
- **Ratings.** When a title's page states a score it is shown on the details
  page and in the player; when it does not, nothing is shown.
- **Deleting a download asks first**, and **Save to Downloads** now shows
  Saving / Saved and explains itself when it cannot save.
- **Posters that failed to load** are retried over the catalog's own
  connection, which brings back thumbnails on networks that blocked them.

# Sidify 2.11.0

## Movies — HDHub4U joins EonMovies

- **Two catalogs, one Movies tab.** HDHub4U is now a first-class provider next
  to EonMovies instead of a replacement: browsing (Recommended, Bollywood,
  Hollywood, …) stays on EonMovies, and the newest HDHub4U titles ride in their
  own *Premium catalog* rail on the Movies home page.
- **Search asks both.** Typing a title queries EonMovies and HDHub4U in
  parallel, so a film that exists in both shows up twice: the EonMovies row
  exactly as before, and the HDHub4U row underneath it with a gold
  **PREMIUM** badge. Only the premium row is badged.
- **A title opens in the catalog it came from.** Every quality, episode group
  and ZIP pack remembers its provider, so a premium link is always resolved by
  the premium resolver (HDHub4U → hubcloud / hubdrive → vcloud → Cloudflare
  Storage, Pixeldrain, FastDL, HubCDN, worker mirrors) and an EonMovies link by
  the EonMovies one. Watchlist and Recently watched keep that memory across
  restarts.
- **Playback starts light and climbs only on failure.** A title now opens at the
  *lowest* quality it can stream and escalates 480p → 720p → 1080p only when a
  stream actually fails, skipping mirrors that are dead or that the player
  cannot seek. The quality menu still lists the best print first, and downloads
  still default to the best available.
- **Downloads that used to die now retry themselves.** A failed transfer is
  re-resolved from scratch — up to three automatic attempts with a short
  backoff — so a rotated mirror, an expired token or a dead host no longer means
  a permanent "download failed". Each attempt discards the partial file when the
  mirror or the filename changed, refuses to patch a different file together,
  and rejects a transfer that stops short of the advertised size. Season packs
  unzip episode-by-episode through the same premium resolver.

# Sidify 2.10.0

## Unreleased — the player talks, downloads post, Movies folds into Search

### Player

- **The waiting screen now tells you what it is doing.** One "please wait a bit"
  line has been replaced by a ticker that rotates through the steps the player
  is really taking while a stream comes up — *Trying modi ji…*,
  *Asking Rahul g..*, *Waiting for achhe din…*, *Connecting to ifallertzia…*,
  *Asking for Siddharth…*, *Collecting from Ritu…*, *Picking the fastest
  mirror…*, *Threading the reel…* — and the moment picture
  or sound arrives every line disappears. Local files keep their own "Opening
  video…" line, and an error always takes precedence over the ticker.
- **Dragging the progress bar actually lands where you dragged it.** Before,
  only the ±10 s taps worked: long drags snapped back to the old position,
  because a mirror that ignores HTTP Range requests also ignores an absolute
  seek, and the only recovery on offer was "try another mirror". The bar now
  paints the thumb where you put it straight away, a watchdog checks at
  1.4 / 2 / 3 / 4 s whether playback followed, and a stuck jump runs a ladder —
  reopen the same mirror starting *at* the new position, then the other mirrors,
  then a fresh quality resolve — before Sidify says once, plainly, that this
  particular stream cannot jump around and suggests downloading it to watch
  offline with full seeking. The watchdog starts before the native seek call,
  so an unanswered seek still recovers, and only actual buffering — not ordinary
  playback — extends the checks.
- **Track names are readable.** Audio and subtitle labels that used to render as
  `-eonmovies.com.hin.aac.2 ch` now read `Ifallertzia Hindi AAC Stereo`. The
  source domain is shown as **Ifallertzia** everywhere it appears (including
  `EONMOVIES.COM`, `[EonMovies.Com]` tags and bare stream URLs), while
  everything else the label carried — language, codec, channel layout, season
  and episode text, group tags — is preserved and cleaned up into words. Tracks
  with nothing to say fall back to `Audio 1`, `Subtitle 2` and so on.

### Downloads

- **Live progress notifications.** Every download — movie, episode or song —
  posts a notification with a real progress bar and percentage that updates as
  bytes arrive, and switches to *Downloaded · 1.2 GB* when it finishes.
  Failures say why, paused ones say they are paused, and a cancelled download
  withdraws its card instead of leaving a corpse in the shade.
- **They stay yours to dismiss.** The cards are deliberately *not* ongoing:
  swipe one away and Sidify notices through the active-notification list and
  stops redrawing it. Nothing here can be made unremovable.

### Library

- **Recently watched can be pruned.** Each entry in Recently watched now has its
  own delete button, and the section header has a *Clear all* action. Both
  confirm with a notice, and the rest of your library is untouched.

### Bottom bar

- **Movies folds into Search.** On the Movies page, scrolling down still folds
  the bar into two round glass buttons — but the left one is now **Search**
  rather than Home, and tapping it opens the movie search box and brings the bar
  back. Scroll up and the seat is Home again. The right-hand button keeps its
  job, and Music mode is unchanged.

## Unreleased — refreshed app identity

- Replaced the launcher, in-app, splash-screen, web, desktop and store-listing
  icons with the newly uploaded Spotify + YouTube Music merged mark.
- Fixed the logo asset generator: it now uses the committed uploaded artwork as
  its single source instead of missing mascot source files, and keeps the
  generated platform assets in sync.
- Kept the Android application ID, signing identity and build-number release
  flow unchanged so this remains an in-place update for compatible installs.


## Unreleased — the dock folds, the player goes quiet

### Bottom bar & mini player

- **The bar folds into the player instead of vanishing.** Scrolling down now
  slides the tab bar's cells away one by one: Home remains as a small round
  glass button on the left, the mini player slimmed drops into the row the bar
  just gave up, and Search keeps its seat on the right of both. Scrolling up
  walks the exact same path back. It is one animation driving three surfaces —
  the pieces look like they come out of each other, because they do.
- **Liquid glass, for real.** The panes dropped most of their opacity and got a
  stronger frost, a second inner rim, and a specular streak that travels while
  the dock folds — the page shows straight through the chrome. Settings ›
  Liquid glass turns it off; high-performance mode thins the blur.
- **Sheets wear the same glass** — playback, queue menus and the track menu are
  frosted panes now, not flat cards.

### Now Playing

- **The oversized glow is gone.** The backdrop used to light four 340px radial
  blobs from the sleeve's quadrants, which turned any yellow cover into a
  spotlight behind the artwork and a second one under the controls. It is now
  one deep colour sampled from the actual artwork — hue kept, saturation cut to
  a third, lightness pinned under 0.17 so white type stays readable — plus a
  single low-alpha wash for depth.
- **A real timeline.** The progress card became a 2px line: soft white played,
  translucent unplayed, a thumb that only exists while you hold it, elapsed and
  remaining under it. Tap or drag anywhere along the 26px band to seek; the
  line is still driven by the player's own position stream and nothing else.
- **Transport, re-weighted.** Shuffle and repeat moved up beside the primaries
  (same toggles as before, marked with a dot when on), like and "…" are bare
  icons on the title row, and the "OFFLINE" word moved from under the timeline
  to the artist line. Every existing action — queue, lyrics, download, speed,
  equalizer, sleep, crossfade, playlist, share — is still one tap away.
- **Colour cross-fades between tracks** instead of flashing, and missing or
  unreadable artwork lands on a neutral graphite screen rather than a brand
  colour.
The floating chrome got a proper glass pass — and a pile of polish underneath.
Same package (`com.ifallmusic.app`), same release key: install straight over
your current app, no conflict. Your library, settings, playlists and downloads
all carry over untouched.

## Bottom bar & mini player

- **Redesigned tab bar** — Home · Explore · Library live in one glass pill, with
  a separate round glass Search button beside it. Listen Together steps out of
  the bar for now.
- **Scroll-aware chrome** — scroll down and the tab bar tucks away while the
  mini player slides into its slot; the smallest scroll up brings the bar back
  with the mini player riding above it. Works on every page.
- **Heavier glassmorphism** — deep frosted blur, a soft diagonal sheen and lit
  rims, matching the site's bar glass.
- **No more overflow stripes** — labels and titles now shrink or ellipsize
  instead of overflowing on narrow screens and large font scales.

## Explore

- **Mood & genre tiles show photos again** — each tile carries a duotone sleeve
  from the top YouTube Music result for its seed, just like sidify.vercel.app.

## Catalog

- **Top picks, Trending and New releases are YouTube Music only** — real songs
  and albums, never plain YouTube video results.

## Player

- **Live artwork backdrop** — the sleeve's colours now follow the track the
  moment it changes; no more reopening the player to refresh them.
- **Buttons swapped** — the playback panel opens from the left button, and the
  lyrics toggle moved into the capsule where playback used to sit.
- **Playback sheet** — the Speed row is icon + rate chips only, so nothing
  squeezes on narrow screens.

## Library & on-device music

- **On-device songs show a music note** instead of the app logo wherever a
  cover is missing.

## Settings

- **Streaming quality · Wi-Fi / Mobile rows removed** — they were dead
  controls.

## Listen Together

- **Coming soon** — the rooms feature is parked behind a Coming soon card while
  it gets finished.
