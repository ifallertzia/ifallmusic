# Sidify

Sidify — *Stream beyond limits.* A premium, Apple-Music-style player built with
Flutter, from `ifallertzia/ifallmusic`. Version **2.15.0** (Android build number is managed by CI).

## What changed in 2.15

**The whole interface now follows BitChord's design, in Flutter.** The
welcome is BitChord's: a full-bleed colour mesh that cycles through six
palettes, the app's wordmark at the top, *Millions of songs, stream on
Sidify* set in the display face, and **What should we call you?** over one
pill name field with the name set in the heading's own weight. Next saves the
name and turns the page into the welcome's second page — what the app does, in
three lines — and *Start listening* crossfades into the shell.

Home opens on the greeting row with the round avatar, and carries BitChord's
**New music videos** shelf: real videos in 16:9 cards with a play badge, which
start playing in video mode. **The player** is BitChord's now-playing: a
video song opens with its picture across the top at its own 16:9, the sleeve
and the switch back to artwork below it, a corner sound switch that lets the
video's own track join the audio (muted by default), and the hairline
scrubber — a thin capsule with no thumb that thickens under a finger — in
place of the waveform. **The software-update notice** is the iOS-style
*Software Update* alert: a narrow frosted card, a progress hairline, the
release notes as plain prose and stacked full-bleed actions.

Details in `RELEASE_NOTES.md`.

## What changed in 2.14

**The old logo is back, and Movies points at SidStream.** The logo is the
cartoon listener again — the round guy lost in his headphones, with "I fall
music" beside him — on the launcher icon, the splash, the home header, the
welcome screen, Settings and the update dialog. It is the artwork first
uploaded as `I Fall Music Cartoon Logo.png`, kept in `assets/branding/`; every
icon and in-app slot is generated from it by
`scripts/generate_logo_assets.py`.

A **Movies** button is back on Home, where the Movies switch used to sit. It
opens a page that says movies and TV shows are now at another app,
**SidStream**, shows three screens of it, and has one **Download SidStream**
button: it pulls the latest SidStream APK with a live percentage and hands it
to Android's installer. SidStream installs beside Sidify. Details in
`RELEASE_NOTES.md`.

## What changed in 2.13

**Music videos on songs, and no more Movies.** A song that is a music
video now plays its picture in the mini player, the full player and a
sideways fullscreen — a second silent player synced to the audio clock,
with a quality picker (Auto / HD / FullHD / 4K…, held) in the corner.
The whole Movies & Series section (chooser, catalogs, downloads, player)
was removed, and with it the bundled libmpv libraries: the app opens
straight onto the music tabs and is lighter for it. The type scale and
colour scheme were re-set to match BitChord's monochrome, one-cut-lighter
look. Details in `RELEASE_NOTES.md`.

## What changed in 2.9

The entire interface was rebuilt to match [sidify.vercel.app](https://sidify.vercel.app):
five tabs (Home, Explore, Search, Library, Listen Together) under one floating
**glass tab bar** with a pill mini-player above it, a full-screen Now Playing
with an artwork-mesh backdrop and karaoke lyrics, and iOS-style Settings
groups. The playback engine (stream resolver, queue, downloads, rooms) is the
same one that has always powered this app — only the clothes are new.

The app is **Sidify** everywhere a person can look: the launcher label, the
splash, the About page. Underneath, the Android identity is unchanged —
`com.ifallmusic.app`, signed with the same release key as every build since
the start — so this APK installs straight over the old app: no package
conflict, library, settings and downloads all survive the update.
See `docs/RELEASE_SIGNING.md`.

## Features

- **Folding dock** — scroll down and the tab bar folds into the mini player:
  Home stays as a small round button on the left, the player slimmed into the
  bar's row beside it, Search keeping its seat on the right. Scroll up and
  the full bar unfolds through the same path. One driven animation, on
  liquid glass you can see straight through.
- **Home** — greeting with your name, Top picks, Quick picks, Recently
  played, New releases, Top artists with real faces, picks from your
  Liked Songs, and a Movies button that points at SidStream.
- **Explore** — new releases, trending songs, mood tiles (Chill, Workout,
  Romance, Party, Sleep…) and genre stations.
- **Search** — recent searches, browse categories, and Top results / Songs /
  Albums / Artists filters.
- **Player** — full-screen Now Playing: a background coloured by the sleeve
  itself (deep, quiet, no glow), square artwork that eases down when paused,
  a 2px timeline you can tap or drag anywhere along it, karaoke lyrics that
  follow the line, queue with Play next / shuffle, AutoPlay, crossfade,
  equalizer, sleep timer, speed, volume and the live download ring. When
  the song is a music video, its picture takes the sleeve's seat instead —
  16:9 in the player, cropped in the mini player, fullscreen sideways —
  with a held quality picker and an audio-only switch.
- **Music videos** — a silent second player follows the audio clock
  (rate-nudged for small drift, seeked for large), streaming only while a
  surface is on screen. Auto quality is 1080p on Wi-Fi / 480p on mobile
  data; the picked height is remembered.
- **Library** — Your Replay stats, Liked Songs, History, Downloads, the
  Lyrics finder, on-device music, playlists you can pin, and followed artists.
- **Listen Together** — start a room, share the six-character code, and
  everyone hears the same song at the same moment.
- **Settings** — Profile, Appearance (Dark / Light / Auto, colour from
  artwork), Playback, Sound (streaming quality, normalization, equalizer),
  Lyrics, Listen Together, Downloads & storage, backup & playlist codes, and
  update checks with in-place install.

## Building

```bash
flutter pub get
flutter build apk --release
```

Release signing is provided by CI (`docs/RELEASE_SIGNING.md`); local debug
builds need no keystore.
