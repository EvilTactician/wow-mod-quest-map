#!/usr/bin/env python3
"""Builds QuestMap/Places.lua, where the trainers, vendors, mailboxes and other services are on
each zone map, from the AzerothCore world database (read only).

Run again after changing those spawns on the server:

    python generate_places.py
"""

import argparse
import struct
from pathlib import Path

from generate_data import lua_string, query, read_map_areas

# creature_template.npcflag
FLAGS = {"repair": 0x1000, "flight": 0x2000, "inn": 0x10000, "battlemaster": 0x100000,
         "auction": 0x200000, "stable": 0x400000, "banker": 0x20000}
# A transmogrifier is an NPC with a transmog script (mod-transmog's is npc_transmogrifier). Without
# one spawned, the addon leaves the option out; run this again after installing and spawning one.
TRANSMOG_SCRIPT = "transmog"
PROFESSIONS = {129: "firstaid", 164: "blacksmithing", 165: "leatherworking", 171: "alchemy",
               182: "herbalism", 185: "cooking", 186: "mining", 197: "tailoring", 202: "engineering",
               333: "enchanting", 356: "fishing", 393: "skinning", 755: "jewelcrafting", 773: "inscription"}
CLASSES = {1: "warrior", 2: "paladin", 3: "hunter", 4: "rogue", 5: "priest", 6: "deathknight",
           7: "shaman", 8: "mage", 9: "warlock", 11: "druid"}
# A vendor belongs to a category when it sells one of these items (Questie's lists).
VENDORS = {
    "reagents": (17031, 17032, 17020, 17030, 17029, 17028, 21177, 17033, 37201, 5565, 16583,
                 17034, 17026, 17035, 17021, 17038, 17036, 17037),
    "poisons": (2892,),
    "ammo": (11285, 3030, 19316, 2515, 2512, 11284, 19317, 2519, 2516, 3033, 28056, 28053, 28061, 28060),
    "trade": (14256, 12810, 13463, 8845, 8846, 4234, 3713, 8170, 14341, 4389, 3357, 2453, 13464,
              3355, 3356, 3358, 4371, 4304, 5060, 2319, 18256, 8925, 3857, 10940, 2321, 785, 4404,
              2692, 2605, 3372, 2320, 6217, 2449, 4399, 4364, 10938, 18567, 4382, 4289, 765, 3466,
              3371, 2447, 2880, 2928, 4361, 10647, 10648, 4291, 4357, 8924, 8343, 4363, 2678, 5173,
              4400, 2930, 4342, 2325, 4340, 6261, 8923, 2324, 2604, 6260, 4378, 10290, 17194, 4341),
}
# Capitals: a spawn on one of these maps isn't also listed on the zone around it.
CITIES = {1519, 1537, 1657, 1637, 1638, 1497, 3487, 3557, 3703, 4395}
MAILBOX = 19                      # gameobject_template.type
# Dalaran floats above Crystalsong Forest and has a map per floor: 1 the city, 2 the Underbelly.
DALARAN, DALARAN_MAP, DALARAN_HEIGHT, DALARAN_STREETS = 504, 571, 550, 628
GRAVEYARD_SIDES = {469: "A", 67: "H"}    # graveyard_zone.Faction; anything else serves both
ALLIANCE, HORDE = (1 | 2, 469), (1 | 4, 67)   # a player's faction groups and faction


def read_factions(path):
    """FactionTemplate.dbc id -> side: "A", "H", "N" (both may use it) or None (neither)."""
    data = Path(path).read_bytes()
    magic, rows, _, size, _ = struct.unpack_from("<4s4i", data)
    if magic != b"WDBC":
        raise SystemExit(f"{path} is not a DBC file")
    sides = {}
    for i in range(rows):
        row = struct.unpack_from("<14I", data, 20 + i * size)
        enemy_group, enemies = row[5], row[6:10]
        hostile = [bool(enemy_group & groups) or faction in enemies for groups, faction in (ALLIANCE, HORDE)]
        sides[row[0]] = {(False, False): "N", (False, True): "A", (True, False): "H"}.get(tuple(hostile))
    return sides


def read_floors(path, wanted_map):
    """DungeonMap.dbc floors on a map: floor -> (map, left, right, top, bottom)."""
    data = Path(path).read_bytes()
    magic, rows, _, size, _ = struct.unpack_from("<4s4i", data)
    if magic != b"WDBC":
        raise SystemExit(f"{path} is not a DBC file")
    floors = {}
    for i in range(rows):
        _, map_id, floor, min_y, max_y, min_x, max_x, _ = struct.unpack_from("<3i4fi", data, 20 + i * size)
        if map_id == wanted_map:
            # World y runs right to left across a map, world x top to bottom.
            floors[floor] = (map_id, max_y, min_y, max_x, min_x)
    return floors


def categories(args):
    """creature entry -> set of categories."""
    found = {}

    def add(entry, category):
        found.setdefault(int(entry), set()).add(category)

    for entry, sub, script in query(args, "SELECT entry, IFNULL(subname, ''), ScriptName FROM creature_template"):
        if TRANSMOG_SCRIPT in script.lower():
            add(entry, "transmog")
        if sub == "Weapon Master":
            add(entry, "weapon")
        elif sub == "Barber":
            add(entry, "barber")
        elif sub == "Portal Trainer" or (sub.startswith("Portal:") and sub.endswith("Trainer")):
            add(entry, "portal")

    for entry, kind, requirement in query(args,
            "SELECT d.CreatureId, t.Type, t.Requirement FROM creature_default_trainer d "
            "JOIN trainer t ON t.Id = d.TrainerId WHERE t.Type = 0"):
        if int(requirement) in CLASSES:
            add(entry, "class_" + CLASSES[int(requirement)])

    for entry, skill in query(args,
            "SELECT DISTINCT d.CreatureId, s.ReqSkillLine FROM creature_default_trainer d "
            "JOIN trainer t ON t.Id = d.TrainerId JOIN trainer_spell s ON s.TrainerId = t.Id WHERE t.Type = 2"):
        if int(skill) in PROFESSIONS:
            add(entry, "prof_" + PROFESSIONS[int(skill)])

    # A negative item in npc_vendor includes another vendor's list.
    sells = {}
    for entry, item in query(args, "SELECT entry, item FROM npc_vendor"):
        sells.setdefault(int(entry), set()).add(int(item))

    def items(entry, seen):
        result = set()
        for item in sells.get(entry, ()):
            if item >= 0:
                result.add(item)
            elif -item not in seen:
                result |= items(-item, seen | {-item})
        return result

    for entry in sells:
        stock = items(entry, {entry})
        for category, wanted in VENDORS.items():
            if stock.intersection(wanted):
                add(entry, category)
    return found


def main():
    here = Path(__file__).resolve().parent
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--mysql", default=r"C:\Program Files\MySQL\MySQL Server 8.4\bin\mysql.exe")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", default="3306")
    parser.add_argument("--user", default="acore")
    parser.add_argument("--password", default="acore")
    parser.add_argument("--database", default="acore_world")
    parser.add_argument("--dbc", default=r"D:\Games\AzerothCore\Build\bin\RelWithDebInfo\Data\dbc")
    parser.add_argument("--out", default=str(here.parent / "Places.lua"))
    args = parser.parse_args()

    areas = [a for a in read_map_areas(Path(args.dbc) / "WorldMapArea.dbc") if a[6]]
    sides = read_factions(Path(args.dbc) / "FactionTemplate.dbc")
    # The only floors on Northrend's own map are Dalaran's.
    floors = read_floors(Path(args.dbc) / "DungeonMap.dbc", DALARAN_MAP)
    if sorted(floors) != [1, 2]:
        raise SystemExit("DungeonMap.dbc doesn't have Dalaran's two floors")
    found = categories(args)

    places = {}  # area -> set of (category, x, y, side, name, subname)

    def place(category, map_id, wx, wy, wz, side, name, sub):
        if map_id == DALARAN_MAP and wz > DALARAN_HEIGHT:
            floor = 1 if wz >= DALARAN_STREETS else 2
            _, left, right, top, bottom = floors[floor]
            x, y = (wy - left) / (right - left), (wx - top) / (bottom - top)
            if 0 <= x <= 1 and 0 <= y <= 1:
                key = DALARAN * 1000 + floor
                places.setdefault(key, set()).add((category, round(x * 10000), round(y * 10000), side, name, sub))
                return
        hits = []
        for area_id, area_map, left, right, top, bottom, zone in areas:
            if area_map != map_id:
                continue
            x, y = (wy - left) / (right - left), (wx - top) / (bottom - top)
            if 0 <= x <= 1 and 0 <= y <= 1:
                hits.append((area_id, zone, round(x * 10000), round(y * 10000)))
        cities = [h for h in hits if h[1] in CITIES]
        for area_id, _, x, y in cities or hits:
            places.setdefault(area_id, set()).add((category, x, y, side, name, sub))

    # Spawns only a game event brings out are left out.
    for entry, map_id, wx, wy, wz, flags, faction, name, sub in query(args,
            "SELECT c.id, c.map, c.position_x, c.position_y, c.position_z, "
            "IF(c.npcflag <> 0, c.npcflag, t.npcflag), t.faction, t.name, IFNULL(t.subname, '') "
            "FROM creature c JOIN creature_template t ON t.entry = c.id "
            "WHERE (c.phaseMask & 1) AND c.guid NOT IN "
            "(SELECT guid FROM game_event_creature WHERE eventEntry > 0)"):
        kinds = set(found.get(int(entry), ()))
        kinds.update(category for category, bit in FLAGS.items() if int(flags) & bit)
        side = sides.get(int(faction))
        if side and not name.startswith("[DND]"):
            for category in kinds:
                place(category, int(map_id), float(wx), float(wy), float(wz), side, name, sub)

    for map_id, wx, wy, wz, faction, name in query(args,
            "SELECT g.map, g.position_x, g.position_y, g.position_z, IFNULL(a.faction, 0), t.name "
            "FROM gameobject g JOIN gameobject_template t ON t.entry = g.id "
            "LEFT JOIN gameobject_template_addon a ON a.entry = g.id "
            f"WHERE t.type = {MAILBOX} AND (g.phaseMask & 1) AND g.guid NOT IN "
            "(SELECT guid FROM game_event_gameobject WHERE eventEntry > 0)"):
        side = sides.get(int(faction)) if int(faction) else "N"
        if side:
            place("mailbox", int(map_id), float(wx), float(wy), float(wz), side, name, "")

    graveyards = {}
    for number, map_id, wx, wy, wz, faction in query(args,
            "SELECT g.ID, g.Map, g.x, g.y, g.z, z.Faction FROM game_graveyard g "
            "JOIN graveyard_zone z ON z.ID = g.ID"):
        spot = graveyards.setdefault(number, (int(map_id), float(wx), float(wy), float(wz), set()))
        spot[4].add(GRAVEYARD_SIDES.get(int(faction), "N"))
    for map_id, wx, wy, wz, served in graveyards.values():
        side = served.pop() if len(served) == 1 else "N"
        place("graveyard", map_id, wx, wy, wz, side, "Graveyard", "")

    lines = ["-- Generated by tools/generate_places.py from the server's world database. Don't edit.",
             '-- [WorldMapArea id] = { { category, x, y in 1/10000, "A"/"H"/"N", name, title }, ... }',
             "-- Floored maps are keyed id * 1000 + floor, with their own bounds in QuestMapFloors:",
             "-- [id] = { [floor] = { map, world y left, y right, world x top, x bottom } }",
             "QuestMapFloors = {",
             f"[{DALARAN}]={{"]
    lines += [f"[{floor}]={{{m},{l:.3f},{r:.3f},{t:.3f},{b:.3f}}},"
              for floor, (m, l, r, t, b) in sorted(floors.items())]
    lines += ["},", "}", "QuestMapPlaces = {"]
    counts = {}
    for area_id in sorted(places):
        lines.append(f"[{area_id}]={{")
        for category, x, y, side, name, sub in sorted(places[area_id]):
            counts[category] = counts.get(category, 0) + 1
            lines.append(f'{{"{category}",{x},{y},"{side}",{lua_string(name)},{lua_string(sub)}}},')
        lines.append("},")
    lines.append("}")
    Path(args.out).write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")
    print(f"{sum(counts.values())} places on {len(places)} zone maps -> {args.out}")
    print(dict(sorted(counts.items())))


if __name__ == "__main__":
    main()
