# Quest Map

An [AzerothCore](https://www.azerothcore.org/) (WotLK 3.3.5a) module that puts quest givers on the
world map, the way retail does.

The 3.3.5 client only knows the creatures the server has sent it, the ones within visibility range
(100 yards on a continent), so a quest giver's "!" turns up on the minimap only once you're nearly
there. With this module, a map addon asks the server which quest givers are on the zone map it
shows, and the server answers with the ones whose quests you can take right now.

- **The core's own rules.** A giver is listed for a quest when the core would show its "!": the
  quest isn't in your log or done, and you meet its level, class, race, skill, reputation,
  prerequisite quests, conditions and daily/weekly limits (`Player::CanSeeStartQuest` and
  `SatisfyQuestLevel`, as in `Player::GetQuestDialogStatus`).
- **Creatures and objects.** Quest-starting objects (wanted posters, books) count too.
- **What you can see.** Spawns from game events only while the event runs (holiday quests and
  their givers included); phasing on the map you stand in; hostile factions left out. A
  `creature_multispawn` spawn gets a pin for each of its creatures that gives quests.
- **mod-individual-progression.** Givers that IP's visibility scripts (`npc_ipp_*`, `gobject_ipp_*`)
  hide at your progression are left out, and so is Outland before TBC and Northrend before WotLK.
  Quests that IP gates by condition are covered by the conditions check.
- **Repeatable and trivial quests** are flagged, so the addon can draw a blue "!" or hide the grey
  low-level ones (`Quests.LowLevelHideDiff`).

> This is a fork of [buildthehomelab/wow-mod-quest-map](https://github.com/buildthehomelab/wow-mod-quest-map).
> It adds a Windows build fix, quest kind flags, Dalaran quest givers and the
> [QuestMap addon](#questmap-addon). See [Changes in this fork](#changes-in-this-fork).

The original author's map addon is [their DragonUI fork](https://github.com/buildthehomelab/wow-addon-DragonUI): its
world map draws the pins, lists the quests in the pin's tooltip and has "Show Quest Givers" and
"Show Trivial Quests" in its filter menu. Without this module DragonUI simply shows no quest givers.

## Install

```bash
cd azerothcore/modules
git clone https://github.com/NethanosGit/wow-mod-quest-map.git mod-quest-map
```

Clone it into `mod-quest-map` exactly: AzerothCore derives the loader symbol
(`Addmod_quest_mapScripts`) from the folder name. Re-run CMake, build, and copy
`conf/mod_quest_map.conf.dist` to `mod_quest_map.conf` next to `worldserver.conf`.

There is no SQL to apply. On the first start the module works out the zone of every quest giver
spawn without one from the map files and, with `QuestMap.SaveZoneData = 1`, saves it in
`creature.zoneId` / `gameobject.zoneId`, so that start takes a little longer.

## QuestMap addon

`Addons/QuestMap` is a **client addon**, not part of the server module. It goes in your game
client:

1. Download or clone this repository.
2. Copy the `Addons/QuestMap` folder into `WoW\Interface\AddOns`, so that you end up with
   `WoW\Interface\AddOns\QuestMap\QuestMap.toc`.
3. Restart the game and enable **QuestMap** in the AddOns list on the character screen.

The server needs this module for the addon to know which quest givers have a quest for you.

What it does:

- Quest giver icons on the minimap, with an icon for each kind of quest.
- The paths of moving quest givers on the world map and the minimap.
- With DragonUI (optional dependency): restyles the world map's quest giver and turn-in pins, draws
  Dalaran's quest givers, and adds service icons (trainers, vendors, mailboxes and more) with
  toggles in the map filter menu. The quest giver pins need a DragonUI version that shows this
  module's quest givers.
- Settings: `/qm` or Interface > AddOns > QuestMap.

### Rebuilding the addon's data

`Data.lua`, `Quests.lua` and `Places.lua` were generated from one server's world database. If yours
differs, rebuild them with Python 3 from `Addons/QuestMap/tools`, then copy the addon to the client
again:

```bash
python generate_data.py      # paths of moving quest givers
python generate_quests.py    # quest kinds
python generate_places.py    # trainers, vendors and other services
```

The scripts only read the database. Their defaults are a local Windows install: use `--help` to see
the options for the `mysql` client path, the database login and the DBC folder.

`make_class_icons.py` (needs Pillow) cuts the class icons from a JiberishIcons class sheet.

### Credits

The addon includes work from other projects, which belongs to its authors under their own terms
and is not covered by this repository's MIT license:

- Path geometry and drawing (`Draw.lua`) adapted from Questie-335, after Questie PR #8026 by
  Logonz. Questie is licensed under the GPL.
- Quest icons from DialogueUI and Questie (the monthly icon is a recoloured one).
- Class icons cut from JiberishIcons.
- Vendor item lists from Questie.
- Service icons based on World of Warcraft artwork, (c) Blizzard Entertainment.

## Changes in this fork

Based on upstream commit `3e37483`.

| Change | Where |
|---|---|
| Windows build fix: a variable named `near` clashed with a macro in the Windows headers, so it is now `duplicate`. | `src/QuestMap.cpp` |
| Quest kind flags added to the `Q` row: 4 daily, 8 weekly, 16 monthly, 32 event, 64 PvP, 128 object. | `src/QuestMap.cpp` |
| Quest givers in Dalaran, which showed on no map before: each floor is its own area, `504001` (city) and `504002` (Underbelly). | `src/QuestMap.cpp` |
| The QuestMap client addon. | `Addons/QuestMap` |

Flags 1 and 2 and the protocol version (1) are unchanged, so clients made for the original module
keep working.

## Config

| Option | Default | |
|---|---|---|
| `QuestMap.Enable` | 1 | Master switch. |
| `QuestMap.SaveZoneData` | 1 | Save worked-out spawn zones for later starts. |
| `QuestMap.MaxPinsPerGiver` | 3 | Pins one giver gets on one zone map at most. |
| `QuestMap.HideLockedContinents` | 1 | With IP: no givers on continents not open yet. |

## Protocol

Addon messages with the prefix `QMP`, whispered by the client to itself and answered the same way.
Fields are `:`-separated, rows `;`, values `,`; names escape `,;:|%` as `%XX`.

```
HELLO:<req>:<protocol>   -> HI:<req>:<version>:<flags>
A:<req>:<map area>       -> AR:<req>:<map area>:<givers>, AD:<req>:<rows>..., AE:<req>
    G,<n>,<x>,<y>,<name>                    a quest giver; x, y in 1/10000 of the map
    Q,<n>,<quest>,<level>,<flags>,<title>   one of giver n's quests; flags 1 repeatable, 2 trivial
                                            4 daily, 8 weekly, 16 monthly, 32 event, 64 PvP, 128 object
```

Dalaran has a map for each floor: ask for `504001` (the city) or `504002` (the Underbelly), the
area id * 1000 + `GetCurrentMapDungeonLevel()`. DragonUI doesn't ask for these.

`<map area>` is the WorldMapArea.dbc id, `GetCurrentMapAreaID() - 1` on the client. Continent
and world maps answer with no givers. Each character may ask about 1 map a second (bursts of 8);
past that the answer is `ERR:<req>:busy`.

## License

MIT, except for the third-party work listed under [Credits](#credits).
