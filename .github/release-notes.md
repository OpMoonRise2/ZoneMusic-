VanaCore (CatsEyeXI) support. Fixes #1.

- **ZMHelper 1.2** finds VanaCore's `addons\ashita\zonemusic\` folder, so cutscene scores hand off correctly and Home Point menus no longer pause the music.
- `/zm doctor` now sees ZMHelper on VanaCore.
- No directory junction needed anymore. If you made one, you can delete `addons\zonemusic`.

**Standard Ashita:** extract into your Ashita folder as before.
**VanaCore:** copy `addons/zonemusic/` to `<VanaCore>\addons\ashita\zonemusic\` and `plugins/ZMHelper.dll` to `<VanaCore>\plugins\ashita\`. Add `/plugin load ZMHelper ashita` and `/addon load zonemusic ashita` to `scripts\boot.txt`.

`ZMHelper.dll` in this release was built by GitHub Actions from the source in `helper/`. See CHANGELOG.md for details.
