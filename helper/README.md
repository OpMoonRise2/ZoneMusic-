# ZMHelper — ZoneMusic engine-music sentinel

Ashita v4 plugin, version 1.4. The repair branch's root `ZMHelper.dll` is rebuilt from this source. Offline build and lifecycle tests do not establish live hook compatibility. See the remediation verification report before deployment.

## What it does

FFXI cutscene scores can be started by client-side event scripts with no network traffic, so no packet-based addon can see them. The client streams every music track from a `.bgw` file under `...\win\music\...`. ZMHelper watches those file opens and reports each music track to ZoneMusic through a one-line signal file:

```
<Ashita>\addons\zonemusic\engine_music.signal
format: "<counter> <music_id> <tickcount> <pid> <creation_high> <creation_low> <active>"
```

On VanaCore the file goes in `<VanaCore>\addons\ashita\zonemusic\` instead. At load, ZMHelper uses the first of these folders that exists: `addons\ashita\zonemusic`, `addons\vanacore\zonemusic`, `addons\zonemusic`. A ready line has music ID -1. Active is 1 only after hook attachment and process-identity acquisition succeed; normal release writes active 0. The two creation fields are the exact DWORD halves from GetProcessTimes. ZoneMusic compares PID and creation time with its own process before trusting presence. Legacy three-field readers retain the leading fields; legacy writers cannot establish persistent helper health merely by leaving a readable file.

ZoneMusic polls that file; a counter change means "the client just started track X", and ZoneMusic hands audio back to the game.

Thread handles used by Detours remain owned until transaction commit or abort, then close. Configure with `-DZMHELPER_BUILD_TESTS=ON` and run `ctest --test-dir build -C Release --output-on-failure` for isolated handle-ownership tests. These replace OS hook operations with stubs. Failure to detach safely during host DLL unloading remains a separate unresolved lifecycle risk; these tests do not demonstrate live unloading safety.

## What it hooks

On load it uses Microsoft Detours to attach observers to `fopen_s`, `_fsopen` and `fopen` in each loaded C runtime, and to kernel32 `CreateFileA` and `CreateFileW`. A repeat open of the same track is reported at most once per second. Every hook calls the original function first and returns its result unchanged. When the opened path is a `.bgw` file under a `music` folder, the hook writes the signal file. ZMHelper never alters paths, file contents or results, sends nothing to the server, reads no game memory and registers no commands. Unloading (`/unload zmhelper`) removes every hook.

Detours chains hooks, so ZMHelper and XIPivot are designed to hook the same functions side by side. Not every load order has been tested.

## Build

Requires Visual Studio with MSVC C++20 and CMake supporting your Visual Studio generator. Visual Studio 2026 with CMake 4.4.0-rc2 was used for the 2026-11-01 build check; Visual Studio 2022 is the historical build target. Build 32-bit; FFXI is a 32-bit client. The Ashita SDK headers ship with Ashita in `<Ashita>/plugins/sdk`.

```
cmake -B build -A Win32 -DASHITA_SDK_DIR="<Ashita>/plugins/sdk"
cmake --build build --config Release
```

GitHub Actions also builds it on every helper change (see `.github/workflows/build-zmhelper.yml`); the DLL is attached to each run and to tagged releases.

Output: `build/Release/ZMHelper.dll`. Copy it to `<Ashita>/plugins/` and load it with `/load zmhelper` (add that line to your boot script to keep it permanent).

## Credits and licenses

- **Tsukasa** ([@Tsukasa-17](https://github.com/Tsukasa-17)) found why cutscene music didn't hand off on VanaCore (CatsEyeXI), wrote the fix, and proved it in game. ZMHelper 1.3's `CreateFileW` hook and wider read-access check are his work.
- Microsoft Detours is vendored in `deps/detours` under the MIT license (`deps/detours/license.md`).
- The hook layer follows XIPivot by Renee Koecher, which established which file APIs FFXI's music streaming uses.
- The Ashita SDK headers are LGPL-3.0 and are not vendored; they come from your Ashita install.

For Visual Studio 2026, configure from this helper directory with `cmake -B build -G "Visual Studio 18 2026" -A Win32 -DASHITA_SDK_DIR="<Ashita>/plugins/sdk"`, then build as above. Use a CMake version that lists this generator. The required SDK is external and is not included in this repository or ZIP.
