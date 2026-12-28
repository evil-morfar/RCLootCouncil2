"""Turns Warcraft Logs data into the numbers shown in the addon.

Nothing in here uses the network, see wcl_sync.py for that. All times are UNIX
timestamps in seconds, unless they come directly from a Warcraft Logs fight.
"""

from collections import Counter, defaultdict

# Ids in the `classID` field of Warcraft Logs characters
CLASSES = {
    2: "Druid", 3: "Hunter", 4: "Mage", 6: "Paladin", 7: "Priest",
    8: "Rogue", 9: "Shaman", 10: "Warlock", 11: "Warrior",
}
TANK_SPECS = {"Protection", "Guardian"}
HEALER_SPECS = {"Restoration", "Holy", "Discipline"}

# A pull belongs to the guild when at least this share of the players does
GUILD_SHARE = 0.5
# Attendance and consumables only look at this many weekly lockouts
WINDOW_LOCKOUTS = 8

WEEK = 7 * 24 * 3600
# Raids reset on Wednesdays at 04:00 UTC in Europe
RESET = 1797393600
# Players log the same pull with slightly different clocks
SAME_PULL_SECONDS = 60

# Position of the main hand in the gear list of Warcraft Logs
MAIN_HAND = 15

# Names of buffs rarely match the item, so ids are needed for some of them
FLASKS = {17624, 17626, 17627, 17628, 17629}
ELIXIRS = {
    3593,   # Elixir of Fortitude (Health II)
    7844,   # Elixir of Fire Power
    11334,  # Elixir of Greater Agility
    11348,  # Elixir of Greater Defense
    11371,  # Gift of Arthas
    11396,  # Elixir of Greater Intellect
    11405,  # Elixir of Greater Strength
    11474,  # Elixir of Shadow Power
    21920,  # Elixir of Frost Power
    26276,  # Elixir of Greater Firepower
}
ELIXIR_WORDS = ("Elixir", "Juju", "Firewater")
FOOD = "Well Fed"


def consumables(info):
    """Share of the expected consumables a player had when the boss was pulled, 0-1.

    Expected are a flask or two elixirs, a food buff, and an oil, stone or poison on the weapon.
    """
    auras = [(aura.get("ability"), aura.get("name") or "") for aura in info.get("auras") or []]
    flask = any(spell in FLASKS or name.startswith("Flask of") for spell, name in auras)
    elixirs = {spell for spell, name in auras if spell in ELIXIRS or any(word in name for word in ELIXIR_WORDS)}
    food = any(name == FOOD for _, name in auras)
    gear = info.get("gear") or []
    weapon = len(gear) > MAIN_HAND and bool(gear[MAIN_HAND].get("temporaryEnchant"))
    return ((flask or len(elixirs) >= 2) + food + weapon) / 3


def role_of(spec):
    if not spec:
        return None
    if spec in TANK_SPECS:
        return "TANK"
    return "HEALER" if spec in HEALER_SPECS else "DAMAGER"


def lockout(timestamp):
    """Number of the weekly raid lockout, only useful for comparisons."""
    return int((timestamp - RESET) // WEEK)


def guild_pulls(reports, roster):
    """Returns every boss pull made by the guild, without pugs and duplicated logs."""
    pulls = []
    for report in sorted(reports, key=lambda r: (r["start"], r["code"])):
        infos = {(info["fight"], info["sourceID"]): info for info in report["infos"]}
        for fight in report["fights"]:
            ids = fight.get("friendlyPlayers") or []
            specs = fight.get("friendlySpecs") or []
            players = {}
            for index, player in enumerate(ids):
                spec = specs[index] if index < len(specs) else None
                name = report["actors"].get(player)
                if name in roster:
                    info = infos.get((fight["id"], player))
                    players[name] = {"spec": spec, "consumables": consumables(info) if info else None}
            if not ids or len(players) / len(ids) < GUILD_SHARE:
                continue
            pull = {
                "zone": report["zone"],
                "encounter": fight["encounterID"],
                "start": report["start"] + fight["startTime"] / 1000,
                "players": players,
            }
            if not any(_same_pull(pull, other) for other in pulls):
                pulls.append(pull)
    return pulls


def _same_pull(a, b):
    shared = len(a["players"].keys() & b["players"].keys())
    return (
        a["encounter"] == b["encounter"]
        and abs(a["start"] - b["start"]) < SAME_PULL_SECONDS
        and shared * 2 >= min(len(a["players"]), len(b["players"]))
    )


def average_parse(rankings):
    """Average of the median parses in each raid."""
    values = [
        ranking["medianPerformanceAverage"] for ranking in rankings
        if ranking and ranking.get("medianPerformanceAverage") is not None
    ]
    return sum(values) / len(values) if values else None


def summarise(roster, pulls, parses, now):
    """Returns the data of each roster member, with None for everything that's unknown."""
    first_seen, specs, checks = {}, defaultdict(Counter), defaultdict(list)
    raids = defaultdict(set)  # (lockout, zone) -> players
    for pull in pulls:
        recent = lockout(now) - lockout(pull["start"]) <= WINDOW_LOCKOUTS
        for name, player in pull["players"].items():
            first_seen[name] = min(first_seen.get(name, now), pull["start"])
            if player["spec"]:
                specs[name][player["spec"]] += 1
            if recent:
                raids[lockout(pull["start"]), pull["zone"]].add(name)
                if player["consumables"] is not None:
                    checks[name].append(player["consumables"])

    rows = []
    for name, member in roster.items():
        joined = lockout(first_seen[name]) if name in first_seen else None
        # There's still time to join the raids of the current lockout, so only count those attended
        possible = [
            name in players for (week, _), players in raids.items()
            if joined is not None and week >= joined and (week < lockout(now) or name in players)
        ]
        spec = specs[name].most_common(1)[0][0] if name in specs else None
        rows.append({
            "name": name,
            "class": member["class"],
            "spec": spec,
            "role": role_of(spec),
            "first_seen": int(first_seen.get(name, now)),
            "attendance": _percent(possible),
            "parse": None if parses.get(name) is None else round(parses[name]),
            "consumables": _percent(checks.get(name)),
        })
    return rows


def _percent(values):
    return round(100 * sum(values) / len(values)) if values else None


def to_import_string(rows, now):
    """Creates the text to paste into the addon. The format is read by Classes/Data/GuildData.lua"""
    lines = [f"NOFAME;1;{int(now)};{len(rows)}"]
    for row in sorted(rows, key=lambda r: r["name"]):
        fields = [
            row["name"], row["class"].upper(), row["spec"], row["role"],
            row["first_seen"], row["attendance"], row["parse"], row["consumables"],
        ]
        fields = ["" if field is None else str(field) for field in fields]
        if any(set(field) & set(";~\n") for field in fields):
            raise ValueError(f"Invalid character in {fields}")
        lines.append(";".join(fields))
    # A single line, as the game may change line breaks when pasting
    return "~".join(lines + ["END"])
