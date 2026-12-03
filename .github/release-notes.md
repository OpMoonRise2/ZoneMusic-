- **Chocobo music:** fixed the scratchy sound while mounted. The game's own mount song was playing on top of `chocobo.wav`. It's now blocked where ZoneMusic plays the music, and turning off **Play Chocobo Music** gives you the zone's music like it should.
- **Chocobo music across zones:** riding into a new zone, or renting a chocobo, no longer restarts the song from the beginning.
- **Show zones with no music:** new checkbox in the Zones tab lists every zone (#9). Empty slots show the file name to use, like `No file: day_102.mp3`.
- **Sound pack:** fixed song IDs in 39 cover `.bgw` files so songs no longer start partway through (#10). Get the updated pack from Nexus.

**Standard Ashita:** extract into your Ashita folder as before.
**VanaCore:** copy `addons/zonemusic/` to `<VanaCore>\addons\ashita\zonemusic\` and `plugins/ZMHelper.dll` to `<VanaCore>\plugins\ashita\`.

`ZMHelper.dll` is unchanged (1.3) and is built by GitHub Actions from the source in `helper/`.
