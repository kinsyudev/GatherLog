# GatherLog

Records what every gather gives you (farm crops, seedbeds, trees, ore, livestock, wild plants) and saves it to a
file per day for later processing.

**[See the data gathered so far](data/README.md).** The goal is to collect gathers as a community and turn them into an
open source of ArcheAge Classic gathering yields. To help, send your files: see
[Getting the data out](#getting-the-data-out).

## Install

**With the Classic Addon Manager:** search for *GatherLog* and install.

**By hand:**

1. Copy the `GatherLog` folder into `Documents/AAClassic/Addon/`. The folder name must stay exactly `GatherLog`,
   and the `.data` folder inside it must be kept: the game can't create folders.
2. Add the line `GatherLog` to `Addon/addons.txt`.
3. Restart the game (or `/reload`).

Open the window from the ESC menu: **Addon Options > GatherLog**. It shows today's gathers per kind and the items
they gave, the **Export...** button, and two switches, both off by default:

- **Chat messages:** a chat line for every gather, with the items, labor and proficiency level.
- **Raw event log:** every event the add-on sees, for troubleshooting.

## What counts as a gather

Everything that follows one finished cast, until the next cast finishes or 2 seconds pass with nothing new, is one
gather:

- the items you receive (`ADDED_ITEM`, item tasks 9 loot, 10 loot-all, 17 doodad-interaction, 33
  autoloot-doodad-item, 41/42 skill-effect-gain-item),
- the labor it cost (`LABORPOWER_CHANGED`),
- the proficiency used, the points it gave and the level after it (`ACTABILITY_EXPERT_CHANGED`; bonus proficiency
  from gear or buffs isn't visible to add-ons),
- the cast just before it (`SPELLCAST_START`), and the name of the object your mouse was last on when the cast began
  (`DRAW_DOODAD_TOOLTIP`, up to 15 s before).

`source` is what you gathered. The interact key ignores the mouse, so the hovered object isn't trusted on its own.
`source` is what the seed or sapling grows into when you harvest and replant in one go ("Cedar Tree"). Otherwise it comes
from the cast when the cast names it ("Collect Mineral Vein", with the rank from the hovered object), or from a
recently hovered object that shares a word with an item you got ("Narcissus Field" and Narcissus). For logs it is the tree you hovered, if you hovered only one kind. Otherwise it
is left empty. All stages of a plant get one name, so a "Mature Oat Bundle" is an "Oat Seed Bundle".
`hover` always holds the hovered name as it was, right or wrong.

A gather is saved only if it gave items **and** cost labor or gave proficiency, so monster loot is left out. The
exception is a thunderstruck tree, which you loot: it is saved with 0 labor.

`kind` is a best guess: a farmhouse's mineral vein is "house ore". Otherwise it comes from the source
("... Bundle" = bundle, "... Field" = seedbed) first, then the proficiency
(Farming = crop, Husbandry = livestock, Gathering = plant, Mining = ore, Logging = tree, Fishing = fish), then the cast
name, then what was replanted or what came out (logs = tree, ore = ore). An instant harvest has no cast. The raw fields are saved too, so you can reclassify later.

## Files

All in `GatherLog/.data/`:

| File | What |
|---|---|
| `yield_<Character>_YYYY-MM-DD.txt` | that day's gathers for that character (plus a `_backup` copy) |
| `raw_<Character>_YYYY-MM-DD.txt` | every watched event with its arguments, last 4,000 per day, only while the raw log is switched on (off by default) |
| `settings.txt` | the two switches |
| `index_<Character>.txt` | the list of days that have a yield file (an add-on can't list a folder) |

One record:

```lua
{ seq = 1, addon = "1.0.2", time = "22:40:00", epoch = "1797889200", kind = "crop", source = "Potato",
  cast = "Harvesting", castMs = 2000, labor = 5,
  proficiency = { { id = 6, name = "Farming", gain = 25, total = 123456 } },
  tasks = { loot = true }, zone = 24, x = "12345.7", y = "6789.0", z = "150.5",
  items = { { id = "8023", name = "Potato", n = 3, grade = 1, task = 9 }, ... } }
```

Item ids, the timestamp and coordinates are strings because this client's Lua numbers are 4-byte floats.

## Getting the data out

**Sending your data to someone:** send them the `yield_<Character>_<date>.txt` files from `.data` (not the
`_backup` or `raw_` files). Each holds a whole day, with your character's name inside, so files from different
players never clash.

No extra software needed:

- **In game:** GatherLog window > **Export...**. Pick *Today* or *All days*, and *CSV* (one row per item, for
  Google Sheets or Excel) or *JSON lines* (one gather per line). Click the text box, press Ctrl+A then Ctrl+C,
  and paste. A long export is split into parts (*Part 1 of 3*, with Prev/Next); each CSV part starts with the
  header row, so paste them one after another.
- **In a browser:** open `converter/index.html` from the add-on's folder and drop the `yield_*.txt` files from
  `.data` onto it. It shows the totals and gives the same CSV / JSON lines with a Copy button. The files are read in
  the browser and never uploaded.

Add-ons can only save files in the Lua-table format above: the game's add-on sandbox has no other file access
and no clipboard, which is why the export goes through a copy box.

## Privacy

GatherLog only writes to its own `.data` folder and sends nothing anywhere. The yield files hold your character's
name and the position of each gather, so keep that in mind before you share them. The addon manager keeps `.data` when
it updates the add-on. If you update by hand, keep it yourself.

## Limits

- Tested in game on crop bundles, seedbeds, compost and a farmhouse mineral vein so far. The labels for other kinds of gathering (`kind`, `source`) may need
  adjusting; the items, labor and proficiency don't depend on them.
- Bonus proficiency from gear or buffs isn't available to add-ons. A gather that gives no proficiency points is saved
  without a proficiency level.

## Licence

MIT, see [LICENSE.txt](LICENSE.txt). `util/flatui.lua` is from RegradeSniffer (MIT, see
[LICENSE-flatui.txt](LICENSE-flatui.txt)).
