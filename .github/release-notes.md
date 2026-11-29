VanaCore (CatsEyeXI) cutscene music now hands off to the event track. Thanks to **Tsukasa** for finding the cause, writing the fix, and testing it.

- **ZMHelper 1.3** also hooks `CreateFileW` and accepts `FILE_READ_DATA` opens, which is how VanaCore opens cutscene music.
- Cutscenes with their own track keep it instead of being overwritten by the zone's resident music.

**Standard Ashita:** extract into your Ashita folder as before.
**VanaCore:** copy `addons/zonemusic/` to `<VanaCore>\addons\ashita\zonemusic\` and `plugins/ZMHelper.dll` to `<VanaCore>\plugins\ashita\`.

`ZMHelper.dll` was built by GitHub Actions from the source in `helper/`. See CHANGELOG.md for details.
