# Voice Screen "Now Playing + Lyrics" Card — Design

**Date:** 2026-09-25 · **Status:** approved (design approved inline by HP; spec is the written form of that approval)

## Problem

The Voice screen shows the command transcript/reply in a single panel. Music state
and lyrics are not visible there at all (the only lyrics UI is on the Dashboard),
so music playback "interferes" with the transcript experience: there is no place
to watch or control music while using voice commands.

## Goal

A self-contained **Now Playing + Lyrics card** at the top of the Voice screen,
fully separate from the transcript panel: shows the current track, transport
controls, and a collapsible lyrics section.

## Scope

In scope:

- New widget `lib/widgets/now_playing_card.dart`.
- Mounted in `VoiceScreen.build` above the transcript panel.
- Track row: `title — artist`, play/pause toggle, previous, next.
- Polls `AppState.music.current()` every 2 s while the card is mounted;
  timer cancelled on dispose.
- Collapsible lyrics section for the current track:
  - reads `AppState.readLyrics(title, artist)` (offline cache),
  - paste-lyrics dialog writes via `AppState.writeLyrics(title, artist, text)`
    (same flow the Dashboard `LyricsPanel` uses),
  - empty state: `no lyrics cached — paste`.
- Playing state from the `playing` flag on `music_current` (added to
  `TrackInfo` and the Kotlin side in the previous commit).

Out of scope (deferred):

- Auto-fetching lyrics from a network provider (lyrics.ovh etc.).
- Any backend endpoint changes.
- A global overlay / dashboard changes (Dashboard keeps its own `LyricsPanel`).

## Architecture / data flow

```
VoiceScreen
  └── NowPlayingCard (Timer.periodic 2s, cancelled on dispose)
        ├── MusicService.current()  → TrackInfo? (title, artist, playing)
        ├── MusicService.pause()/resume()/next()/prev()   (button taps)
        └── Lyrics section
              ├── AppState.readLyrics(title, artist) → cached text or ''
              └── AppState.writeLyrics(title, artist, text)  (paste dialog)
```

No new dependencies, no new native channels: everything goes through existing
services. The card never touches the transcript panel's state — the two panels
share only `AppState`.

## Error handling

- `music.current()` returns null (no playlist / non-Android / channel error) →
  card renders `no track playing` and disables transport buttons.
- Lyrics read/write failures resolve to the empty state (already how
  `LyricsService` behaves: it catches and returns null).
- Poll timer checks `mounted` before `setState`.

## Testing

- Widget test `test/now_playing_card_test.dart`:
  1. renders `no track playing` when the channel returns null;
  2. renders title/artist + playing state when the channel returns a track map;
  3. play/pause tap invokes `music_pause` / `music_resume` on the mock channel;
  4. lyrics section shows cached text after `writeLyrics`.
- Full suite + `dart analyze lib` must stay green.

## Alternatives considered

- **Reuse Dashboard `LyricsPanel` as-is:** no transport controls, no polling,
  dashboard-only — does not solve the complaint.
- **Global floating mini-player:** rejected by user (chose Voice-screen card).
- **Auto-fetch lyrics:** rejected for now to avoid a network dependency; can be
  layered onto the same card later.
