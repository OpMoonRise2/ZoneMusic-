# 2.0.7 · VanaCore

Open /zm → Settings → Status → Background audio. Follow VanaCore uses the client background sound setting by default. Choose Always play, Mute, Pause or Reduce volume. Mute keeps time advancing. Pause holds playback until focus returns. Reduce volume uses a percentage of the current level. Focus fade ranges from 0 (instant) to 3000 ms. Save settings for your character. Native audio is unchanged.

# Changelog

## 2.0.6 — 2026-12-02

- Chocobo music no longer sounds scratchy, and the **Play Chocobo Music** setting works again. Mounting makes the server send the game's mount song (Dash de Chocobo, or Full Speed Ahead! for other mounts). ZoneMusic mistook it for cutscene music and let the game play it on top of `chocobo.wav`, slightly out of sync. With the setting off, the game's song still played. Where ZoneMusic plays a zone's music, that song is now blocked: you hear `chocobo.wav` with the setting on and the zone's music with it off. Zones ZoneMusic stays out of keep the game's mount music.
- Chocobo music no longer restarts from the beginning when you ride into a new zone, including the zone change after renting a chocobo. It keeps playing through the zone load and the moment before the game marks you mounted again.
- Zones tab: **Show zones with no music** lists every zone, not only zones with music files, with empty zones grayed out (issue #9, from Cramoisi-San). Off by default.
- Empty track slots now show the file name to use, like `No file: day_102.mp3` or `battle_102_solo.mp3`, instead of just "No file".

Sound pack (Nexus): 39 cover `.bgw` files had the wrong song ID in their header (37 had ID 100), so a song could start where another one stopped. Each file's ID now matches the number in its name (issue #10, from vekien).

## 2.0.5 — 2026-11-29

Requested by Shomachan.

- Zone names in the window are no longer garbled on Japanese clients. They came back in Shift-JIS, which the window's font can't draw, and showed as `?e???K????`. A Japanese client now sees real Japanese names (テリガン岬), converted to UTF-8 and drawn with a Japanese font Windows already has (Yu Gothic, Meiryo or MS Gothic). If no Japanese font can be loaded, the window shows English names instead, and never garbage. `/zm names auto | english | japanese` picks the language (auto: the client's own).
- Boss music on Japanese clients. Bosses were matched by their English names, which a Japanese client never shows. ZoneMusic now recognizes bosses by monster ID (`zm_boss_ids.lua`, 782 IDs for 294 of 295 bosses), which is the same in every client language. Music file names are unchanged, and anything without an ID is still matched by name. `tools/gen_boss_ids.py` rebuilds the table. `/zm testboss Fafnir` (or a monster ID) makes ZoneMusic believe that boss is engaged, using its ID and a name that matches nothing, so boss music can be tested anywhere; `/zm testboss off` stops it. Nothing is sent to the server.
- Adjustable text size. Settings tab, left column: **Text size** with − and + (80% to 200%), or `/zm textsize 140`, `/zm textsize +`, `/zm textsize reset`. The whole window scales with it, so rows, cards and the footer grow with the text. Saved for each character.

## 2.0.4 — 2026-11-29

VanaCore (CatsEyeXI) cutscene music. Thanks to **Tsukasa** ([@Tsukasa-17](https://github.com/Tsukasa-17)), who found the cause, wrote the fix, and tested it in Port Bastok.

- ZMHelper 1.3 also hooks `CreateFileW`. VanaCore's client and Pivot open music files that way, sometimes asking for `FILE_READ_DATA` only, so 1.2 never saw cutscene tracks. Any of `GENERIC_READ`, `GENERIC_ALL` or `FILE_READ_DATA` now counts as a read.
- ZMHelper 1.3 writes a repeat of the same track at most once per second instead of on every reopen (about every 0.2s).
- When a cutscene's own track is known, ZoneMusic no longer restores the zone's resident music over it. When it isn't known (cinematic zones), the resident music is restored for the cutscene and silenced again afterward. `engine_restore()` was defined but never called before.

## 2.0.3 — 2026-11-27

VanaCore (CatsEyeXI) support. Fixes issue #1: cutscene music playing over field music, Home Point menus pausing the music, and `/zm doctor` saying ZMHelper is missing.

- ZMHelper 1.2 writes `engine_music.signal` into the folder ZoneMusic is actually in. VanaCore keeps Ashita addons in `addons\ashita\zonemusic\`, so 1.1 was writing to a folder that did not exist.
- ZMHelper 1.2 writes a ready line when it loads, and logs the signal path it chose (or a write failure) to the log and chat.
- ZoneMusic looks for the signal file in its own folder first, then the standard Ashita folder, and ignores the ready line for cutscene handoff.
- `/zm doctor` treats a signal file written by ZMHelper as proof it is running, since VanaCore answers `IsLoaded('ZMHelper')` false.
- The missing-helper fix text now covers VanaCore's `plugins\ashita\` folder and `/plugin load ZMHelper ashita`.
- README: VanaCore install steps.
- GitHub Actions builds `ZMHelper.dll` with MSVC and publishes tagged releases.

## Helper source — 2026-10-20

- Published the complete ZMHelper 1.1 build source in `helper/` (CMake project, vendored Microsoft Detours under MIT; Ashita SDK headers come from your Ashita install).
- Rebuilt `ZMHelper.dll` from that source so the published binary matches the published source. Hooks, signal format and chat messages are unchanged; the Lua files are unchanged.
- Added a "How it works" section to the README listing every packet, memory read and file the addon touches.

## 2.0.2 — 2026-10-18

- Restricted Tenzen boss music to the engaged mission encounter in Sealion's Den; the same-named party trust no longer selects his boss theme.

## 2.0.1 — 2026-10-18

- Added separate Shadow Lord phase-one and phase-two battle themes: shadow_battle.mp3 and shadow_battle_2.mp3.
- Kept the Throne Room day theme unchanged; solo and party engagement select the same boss theme.
- Added encounter-aware phase switching using phase-one defeat and boss re-engagement, with Implosion as a phase-two fallback.
- Prevented ordinary disengage/re-engage from advancing the phase or restarting the intro.
- Smoothed native music handover on teleport/menu exit and battle engagement by clearing all covered music slots and handling event exit before the normal music-update delay.
- Recovered missing native music IDs after reloading inside the battlefield without overwriting fresh packet values.
- Locked repeated intro music outside genuine event windows until the next visit/logout; later real cutscenes retain native music ownership.
- Routed named boss battle tracks through the battle playback channel.
- Added resolved track-start and intro-lock messages to cutscene debug logging.
- Added automated encounter and handover regression coverage. Final behavior was confirmed by the author in live testing.
