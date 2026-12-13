# ZoneMusic

Dynamic zone and battle music for Ashita v4. Version **2.0.6**.

## Editions

This branch is the **VanaCore (CatsEyeXI)** edition. Download the addon ZIP from [Releases](https://github.com/OpMoonRise2/ZoneMusic-/releases), not the source code archive.

| Edition | Branch | Install into |
| --- | --- | --- |
| Ashita v4 | [`main`](https://github.com/OpMoonRise2/ZoneMusic-/tree/main) | `<Ashita>\addons\zonemusic\` |
| VanaCore (CatsEyeXI) | [`vanacore`](https://github.com/OpMoonRise2/ZoneMusic-/tree/vanacore) | `<VanaCore>\addons\ashita\zonemusic\` |
| Windower 4 | [`windower4`](https://github.com/OpMoonRise2/ZoneMusic-/tree/windower4) | `<Windower>\addons\zonemusic\` |

## Download and install the addon

Download **ZoneMusic-2.0.6-addon.zip** from [GitHub Releases](https://github.com/OpMoonRise2/ZoneMusic-/releases/latest). GitHub is the addon download and source-review location. This installation ZIP contains code, documentation and the helper plugin, without music recordings or DAT overlays.

1. Unload the addon before updating. Preserve your existing character settings and audio library.
2. Extract the ZIP into your Ashita folder. It already has `addons/` and `plugins/` folders; do not extract it inside `addons/zonemusic/`.
3. Confirm `addons/zonemusic/` contains `zonemusic.lua`, `zm_ui.lua`, `zm_doctor.lua`, and `zm_shadow.lua`. The helper belongs at `plugins/ZMHelper.dll`.
4. Supply permitted MP3/WAV recordings in `addons/zonemusic/sounds/`, or install an optional audio pack below. The code ZIP alone provides no replacement recordings.
5. Load `/load ZMHelper`, then `/addon load zonemusic`. Open settings with `/zm`; use `/zm doctor` for installation checks. If the window text is too small, use Settings > Text size or `/zm textsize 140`. Zone names follow the client's language; `/zm names english` or `/zm names japanese` picks one. ZMHelper is required. Without it, cutscene music can play over the field music. Add `/load ZMHelper` to your Ashita boot script so it loads every time. See its [source and build instructions](helper/README.md).

### VanaCore (CatsEyeXI)

VanaCore keeps Ashita addons and plugins in their own subfolders. Extract the ZIP somewhere temporary, then copy:

- `addons/zonemusic/` to `<VanaCore>\addons\ashita\zonemusic\`
- `plugins/ZMHelper.dll` to `<VanaCore>\plugins\ashita\ZMHelper.dll`

Add these lines to VanaCore's `scripts\boot.txt`, ZMHelper first:

```
/plugin load ZMHelper ashita
/addon load zonemusic ashita
```

ZMHelper 1.2 and later find the `addons\ashita\zonemusic` folder by itself. If you made an `addons\zonemusic` directory junction to test an older version, you can remove it. VanaCore reports Ashita plugins as not loaded to Lua, so `/zm doctor` confirms ZMHelper through its signal file instead.

Use the named addon ZIP for direct installation. The automatic GitHub source archives use the repository layout and are intended for source review.

## Optional audio and native sound overlays

The [optional ZoneMusic audio pack on Nexus Mods](https://www.nexusmods.com/finalfantasy11/mods/34) is separate from the addon. Download the addon itself from GitHub. You may instead supply your own audio using the filenames mapped in `zonemusic.lua`. Missing recordings cannot play.

Extract the sound pack into your Ashita folder. It adds `addons/zonemusic/sounds/` and `polplugins/DATs/zonemusicDATS/` and contains no addon code. Also extract the **ZoneMusic Sound Pack DAT Fix 2.0.6** update file from the same Nexus page over it. It corrects the song IDs in 39 cover files. Then add `zonemusicDATS` to your existing XIPivot overlay list without removing other entries. If you supply your own recordings, use those same folders. No recording or DAT rights are granted by this repository.

## Screenshots

Screenshots supplied by the author for this publication; recordings shown are installed separately.

![Zone browser and day, night and battle playback](docs/screenshots/zones.png)
![Boss themes](docs/screenshots/bosses.png)
![Cutscenes and menus](docs/screenshots/cutscenes.png)
![Japanese client: zone names in Japanese (2.0.5)](docs/screenshots/japanese-zones.png)
![Settings with the Text size control (2.0.5)](docs/screenshots/text-size.png)

[Expansion browser](docs/screenshots/expansions.png) · [Track preview](docs/screenshots/preview.png) · [Status settings](docs/screenshots/status.png) · [Japanese zone list](docs/screenshots/japanese-zone-list.png)

## How it works

ZoneMusic replaces the music you hear. It does not change anything the server sees, and it does not play the game for you.

- **Choosing a track.** The addon reads your zone, party and nearby entities from Ashita's memory manager (zone ID, engaged status, claim and boss names) to pick an idle, battle or boss theme. Then it plays an MP3/WAV from `sounds/` through the Windows MCI player (`winmm.dll`).
- **Keeping the native music quiet.** All of these are incoming, client-side changes that only affect what music you hear:
  - Incoming `0x00A` (zone-in): zeroes the five background-music slots in zones that have a cover track.
  - Incoming `0x05F` (music change): blocks the packet when the server resends a track that a cover already replaces (resident zone track, Mog House).
  - Injected incoming `0x05F`: silences or restores the game's own music slots when a cover starts or stops.
- **Handing music back for cutscenes.** It watches incoming `0x032`/`0x033`/`0x034` (event start), `0x052` (event release) and `0x00B` (zone-out) to pause its cover and let native cutscene music play. The required ZMHelper plugin reports client-side cutscene scores that never arrive as packets. Without it, those cutscenes play over the field music. See [helper/README.md](helper/README.md).
- **Chat text.** It reads incoming chat lines only to recognise the Shadow Lord phase change and fishing.
- **Files.** It writes its settings, reads the ZMHelper signal file, and reads/writes `voice_duck_signal.txt` to lower music while BeastVoice or SCVoice speak. `dir /b` is used only to list audio files in `sounds/`.
- **Commands.** `/zm` and `/zonemusic` open the GUI and change settings; those handlers block only the addon's own slash commands.

It sends no outgoing packets, queues no game commands, creates no macros, and adds no targeting, distance or enemy information to the screen. Music and DAT sound overlays load through XIPivot.

## Tenzen boss music

Tenzen's boss theme requires his engaged mission encounter in Sealion's Den. The same-named trust in your party cannot trigger it. The author confirmed this correction in live testing; automated regressions cover the trust both inside and outside the mission zone.

## Shadow Lord music

`sounds/shadow_battle.mp3` plays during phase one; `sounds/shadow_battle_2.mp3` plays during phase two. `day_165.mp3` remains the room's idle theme. Solo and party engagement use the same boss override.

The phase-one defeat message arms the phase transition. A replacement or newly engaged boss after the entity gap selects phase two; Implosion provides a fallback when loading during phase two. Re-engaging alone does not advance the phase. The current theme holds through a brief entity gap (up to 20 seconds). Battlefield clear ends the encounter; zoning and logout reset it.

Covered native battle streams no longer interrupt engagement. Missing music IDs after an in-zone reload are recovered from stored settings, preserving fresh packet values. Once the intro ends, its native score cannot take ownership again outside actual event windows during that visit. Genuine later cutscenes retain their music. The lock resets on zone entry/departure or logout.

If phase two is missing, phase one continues. With both new tracks absent, existing battle selection remains available.

## Verification and maintenance

The author confirmed the final encounter behavior in live testing on 2026-10-18, including the teleport-exit fix. Automated regressions exercise selection, phase changes, native packet/helper handovers, reload recovery and intro replay. Run `python tests/test_shadow_music.py` with a Lua interpreter available (or set `LUA` to its path). These checks do not replace live testing of every zone or cutscene.

Character configuration, runtime signals, debug captures and backups are excluded from releases. The existing `ZMHelper.dll` is accompanied by source in [helper/](helper/README.md). Binary-to-source correspondence has not been independently verified; see [COMPLIANCE.md](COMPLIANCE.md). See [CHANGELOG.md](CHANGELOG.md) for release changes and [MAINTENANCE.md](MAINTENANCE.md) for project state.

## Credits

- **Tsukasa** ([@Tsukasa-17](https://github.com/Tsukasa-17)) found why cutscene music didn't switch to the event track on VanaCore (CatsEyeXI), wrote the fix, and tested it in game. The ZMHelper `CreateFileW` hook and read-access fix and the cutscene music restore fix in 2.0.4 are his work.
- **Shomachan** reported the VanaCore issues that led to 2.0.3 ([issue #1](https://github.com/OpMoonRise2/ZoneMusic-/issues/1)).
- ZMHelper's hook layer follows XIPivot by Renee Koecher. Microsoft Detours is used under the MIT license. See [helper/README.md](helper/README.md).
