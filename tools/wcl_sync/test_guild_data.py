"""Tests for guild_data.py. Run with: python3 tools/wcl_sync/test_guild_data.py"""

import unittest

import guild_data as gd

HOUR, DAY = 3600, 24 * 3600
WEEK = 7 * DAY
# Wednesday 2026-12-16 20:00 UTC, i.e. just after a reset
RAID = 1797451200

ROSTER = {
    "Tanky Tank": {"class": "Warrior"},
    "Heals Alot": {"class": "Priest"},
    "Stabby Stab": {"class": "Rogue"},
    "Never Raided": {"class": "Mage"},
}


def aura(ability, name):
    return {"ability": ability, "name": name}


def info(source, fight=1, auras=(), weapon_enchant=None):
    gear = [{"id": 1} for _ in range(18)]
    if weapon_enchant:
        gear[gd.MAIN_HAND]["temporaryEnchant"] = weapon_enchant
    return {"sourceID": source, "fight": fight, "auras": list(auras), "gear": gear}


FLASK = aura(17628, "Supreme Power")
FOOD = aura(1249520, "Well Fed")


def report(code="A", zone=3002, start=RAID, players=None, encounter=3337, infos=(), fight_offset=0):
    players = players or [("Tanky Tank", "Protection"), ("Heals Alot", "Holy")]
    return {
        "code": code,
        "zone": zone,
        "start": start,
        "actors": {i: name for i, (name, _) in enumerate(players)},
        "fights": [{
            "id": 1, "encounterID": encounter, "startTime": fight_offset * 1000,
            "friendlyPlayers": list(range(len(players))),
            "friendlySpecs": [spec for _, spec in players],
        }],
        "infos": list(infos),
    }


class Consumables(unittest.TestCase):
    def test_flask_food_and_weapon_is_everything(self):
        self.assertEqual(gd.consumables(info(0, auras=[FLASK, FOOD], weapon_enchant=2627)), 1)

    def test_nothing(self):
        self.assertEqual(gd.consumables(info(0)), 0)

    def test_two_elixirs_replace_a_flask(self):
        elixirs = [aura(17538, "Elixir of the Mongoose"), aura(11405, "Greater Strength")]
        self.assertAlmostEqual(gd.consumables(info(0, auras=elixirs)), 1 / 3)
        self.assertEqual(gd.consumables(info(0, auras=elixirs[:1])), 0)

    def test_natural_flasks_count(self):
        self.assertAlmostEqual(gd.consumables(info(0, auras=[aura(1293741, "Flask of Natural Aggression")])), 1 / 3)

    def test_the_experience_part_of_food_is_not_food(self):
        self.assertEqual(gd.consumables(info(0, auras=[aura(1243969, "Well Fed XP Boost")])), 0)

    def test_scrolls_and_raid_buffs_are_not_elixirs(self):
        auras = [aura(12176, "Intellect"), aura(12177, "Spirit"), aura(21564, "Prayer of Fortitude (Rank 2)")]
        self.assertEqual(gd.consumables(info(0, auras=auras)), 0)

    def test_missing_gear(self):
        self.assertEqual(gd.consumables({"sourceID": 0, "auras": None, "gear": []}), 0)


class GuildPulls(unittest.TestCase):
    def test_reads_players_specs_and_consumables(self):
        pulls = gd.guild_pulls([report(infos=[info(0, auras=[FLASK, FOOD], weapon_enchant=1)])], ROSTER)
        self.assertEqual(len(pulls), 1)
        self.assertEqual(pulls[0]["zone"], 3002)
        self.assertEqual(pulls[0]["start"], RAID)
        self.assertEqual(pulls[0]["players"]["Tanky Tank"], {"spec": "Protection", "consumables": 1})
        self.assertEqual(pulls[0]["players"]["Heals Alot"], {"spec": "Holy", "consumables": None})

    def test_missing_specs_do_not_drop_players(self):
        partial = report()
        partial["fights"][0]["friendlySpecs"] = ["Protection"]
        players = gd.guild_pulls([partial], ROSTER)[0]["players"]
        self.assertIsNone(players["Heals Alot"]["spec"])
        self.assertEqual(players["Tanky Tank"]["spec"], "Protection")

    def test_ignores_pugs(self):
        pug = [("Tanky Tank", "Protection"), ("Stranger A", "Holy"), ("Stranger B", "Fire")]
        self.assertEqual(gd.guild_pulls([report(players=pug)], ROSTER), [])

    def test_leaves_out_players_from_other_guilds(self):
        mixed = [("Tanky Tank", "Protection"), ("Heals Alot", "Holy"), ("Stranger", "Fire")]
        self.assertNotIn("Stranger", gd.guild_pulls([report(players=mixed)], ROSTER)[0]["players"])

    def test_same_raid_logged_twice_counts_once(self):
        reports = [report("A"), report("B", start=RAID - 100, fight_offset=110)]
        self.assertEqual(len(gd.guild_pulls(reports, ROSTER)), 1)

    def test_two_groups_at_the_same_time_are_both_counted(self):
        reports = [report("A"), report("B", players=[("Stabby Stab", "Combat")])]
        self.assertEqual(len(gd.guild_pulls(reports, ROSTER)), 2)

    def test_later_pull_of_the_same_boss_is_another_pull(self):
        self.assertEqual(len(gd.guild_pulls([report("A"), report("B", start=RAID + HOUR)], ROSTER)), 2)


class Lockout(unittest.TestCase):
    def test_resets_on_wednesday_morning(self):
        reset = 1797393600  # Wednesday 2026-12-16 04:00 UTC
        self.assertEqual(gd.lockout(reset), gd.lockout(reset + WEEK - 1))
        self.assertEqual(gd.lockout(reset - 1), gd.lockout(reset) - 1)


def pull(start, players, zone=3002):
    return {"zone": zone, "start": start, "encounter": 1, "players": {
        name: {"spec": spec, "consumables": value} for name, (spec, value) in players.items()}}


class Summarise(unittest.TestCase):
    now = RAID + 3 * WEEK

    def rows(self, pulls, parses=None, now=None):
        return {row["name"]: row for row in gd.summarise(ROSTER, pulls, parses or {}, now or self.now)}

    def test_attendance_is_per_raid_and_lockout(self):
        both, one = {"Tanky Tank": ("Protection", 1), "Heals Alot": ("Holy", 1)}, {"Tanky Tank": ("Protection", 1)}
        rows = self.rows([pull(RAID, both), pull(RAID + HOUR, one), pull(RAID + WEEK, one)])
        self.assertEqual(rows["Tanky Tank"]["attendance"], 100)
        self.assertEqual(rows["Heals Alot"]["attendance"], 50)

    def test_raids_before_the_first_one_dont_count(self):
        rows = self.rows([
            pull(RAID, {"Tanky Tank": ("Protection", 1)}),
            pull(RAID + WEEK, {"Tanky Tank": ("Protection", 1), "Heals Alot": ("Holy", 1)}),
        ])
        self.assertEqual(rows["Heals Alot"]["attendance"], 100)
        self.assertEqual(rows["Heals Alot"]["first_seen"], RAID + WEEK)

    def test_absence_in_the_current_lockout_doesnt_count_yet(self):
        rows = self.rows([
            pull(RAID, {"Tanky Tank": ("Protection", 1), "Heals Alot": ("Holy", 1)}),
            pull(RAID + WEEK, {"Tanky Tank": ("Protection", 1)}),
        ], now=RAID + WEEK + DAY)
        self.assertEqual(rows["Heals Alot"]["attendance"], 100)

    def test_old_raids_only_count_for_time_in_guild(self):
        now = RAID + (gd.WINDOW_LOCKOUTS + 5) * WEEK
        recent = now - WEEK
        rows = self.rows([
            pull(RAID, {"Tanky Tank": ("Protection", 0), "Heals Alot": ("Holy", 0)}),
            pull(recent, {"Tanky Tank": ("Protection", 1)}),
        ], now=now)
        self.assertEqual(rows["Tanky Tank"]["first_seen"], RAID)
        self.assertEqual(rows["Tanky Tank"]["consumables"], 100)
        self.assertEqual(rows["Heals Alot"]["attendance"], 0)
        self.assertIsNone(rows["Heals Alot"]["consumables"])

    def test_consumables_average_skips_pulls_without_data(self):
        rows = self.rows([
            pull(RAID, {"Tanky Tank": ("Protection", 1)}),
            pull(RAID + HOUR, {"Tanky Tank": ("Protection", 0)}),
            pull(RAID + 2 * HOUR, {"Tanky Tank": ("Protection", None)}),
        ])
        self.assertEqual(rows["Tanky Tank"]["consumables"], 50)

    def test_spec_and_role_are_the_most_played(self):
        rows = self.rows([
            pull(RAID, {"Heals Alot": ("Shadow", 1)}),
            pull(RAID + HOUR, {"Heals Alot": ("Holy", 1)}),
            pull(RAID + 2 * HOUR, {"Heals Alot": ("Holy", 1)}),
        ])
        self.assertEqual((rows["Heals Alot"]["spec"], rows["Heals Alot"]["role"]), ("Holy", "HEALER"))

    def test_unknown_specs_do_not_outvote_recorded_specs(self):
        rows = self.rows([
            pull(RAID, {"Heals Alot": (None, 1)}),
            pull(RAID + HOUR, {"Heals Alot": (None, 1)}),
            pull(RAID + 2 * HOUR, {"Heals Alot": ("Holy", 1)}),
        ])
        self.assertEqual(rows["Heals Alot"]["role"], "HEALER")
        self.assertEqual(rows["Heals Alot"]["attendance"], 100)

    def test_roster_member_without_raids(self):
        row = self.rows([pull(RAID, {"Tanky Tank": ("Protection", 1)})])["Never Raided"]
        self.assertEqual(row["first_seen"], self.now)
        self.assertIsNone(row["attendance"])
        self.assertIsNone(row["parse"])

    def test_parse(self):
        rows = self.rows([], {"Stabby Stab": 87.6})
        self.assertEqual(rows["Stabby Stab"]["parse"], 88)


class MedianParse(unittest.TestCase):
    def test_averages_the_raids_with_kills(self):
        self.assertEqual(gd.average_parse([
            {"medianPerformanceAverage": 80}, {"medianPerformanceAverage": 60},
            {"medianPerformanceAverage": None}, {"error": "Invalid zone"}, None]), 70)

    def test_nothing(self):
        self.assertIsNone(gd.average_parse([]))


class ImportString(unittest.TestCase):
    rows = [
        {"name": "Señor Anderson", "class": "Shaman", "spec": "Enhancement", "role": "DAMAGER",
         "first_seen": RAID, "attendance": 90, "parse": 75, "consumables": 33},
        {"name": "Never Raided", "class": "Mage", "spec": None, "role": None,
         "first_seen": RAID + DAY, "attendance": None, "parse": None, "consumables": None},
    ]

    def test_format(self):
        self.assertEqual(gd.to_import_string(self.rows, RAID + 2 * DAY), "~".join([
            f"NOFAME;1;{RAID + 2 * DAY};2",
            f"Never Raided;MAGE;;;{RAID + DAY};;;",
            f"Señor Anderson;SHAMAN;Enhancement;DAMAGER;{RAID};90;75;33",
            "END",
        ]))

    def test_rejects_separators_in_names(self):
        with self.assertRaises(ValueError):
            gd.to_import_string([dict(self.rows[0], name="A;B")], RAID)


if __name__ == "__main__":
    unittest.main()
