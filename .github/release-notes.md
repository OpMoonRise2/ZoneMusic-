Window fixes requested by **Shomachan**.

- **Zone names on Japanese clients:** the Zones list showed garbled names like `?e???K????`. Japanese clients now see real Japanese names (テリガン岬) in a Japanese font from Windows. If none can be loaded, English names are shown instead. `/zm names auto | english | japanese` to choose.
- **Text size:** Settings tab > **Text size** (− / +, 80% to 200%), or `/zm textsize 140`. The whole window scales with it. Saved for each character.

**Standard Ashita:** extract into your Ashita folder as before.
**VanaCore:** copy `addons/zonemusic/` to `<VanaCore>\addons\ashita\zonemusic\` and `plugins/ZMHelper.dll` to `<VanaCore>\plugins\ashita\`.

`ZMHelper.dll` is unchanged from 2.0.4 (1.3) and is built by GitHub Actions from the source in `helper/`.
