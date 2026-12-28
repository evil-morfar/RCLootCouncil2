"""Tests for wcl_sync.py. Run with: python3 tools/wcl_sync/test_wcl_sync.py"""

import json
import tempfile
import unittest
from unittest.mock import patch
from pathlib import Path

import wcl_sync

DAY = 24 * 3600
NOW = 1798000000


class Env(unittest.TestCase):
    def read(self, text):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder, ".env")
            path.write_text(text, encoding="utf-8")
            return wcl_sync.read_env([Path(folder, "missing"), path])

    def test_reads_values(self):
        self.assertEqual(self.read('# hi\nWCL_CLIENT_ID = abc\r\nWCL_CLIENT_SECRET="d=f"\n'), ("abc", "d=f"))

    def test_explains_what_is_missing_without_showing_values(self):
        with self.assertRaises(SystemExit) as error:
            self.read("WCL_CLIENT_ID=abc\n")
        self.assertIn("WCL_CLIENT_SECRET", str(error.exception))
        self.assertNotIn("abc", str(error.exception))


class SelectReports(unittest.TestCase):
    def listed(self, code, zone=3002, start=NOW):
        return {"code": code, "startTime": start * 1000, "endTime": start * 1000, "zone": zone and {"id": zone}}

    def test_only_raids_with_enough_members(self):
        raid, pug = self.listed("RAID"), self.listed("PUG")
        dungeon, unknown = self.listed("DUNGEON", zone=3000), self.listed("UNKNOWN", zone=None)
        by_member = {i: [raid, dungeon, unknown] for i in range(5)}
        by_member[0].append(pug)
        self.assertEqual([r["code"] for r in wcl_sync.select_reports(by_member)], ["RAID"])

    def test_four_members_arent_a_guild_raid(self):
        self.assertEqual(wcl_sync.select_reports({i: [self.listed("A")] for i in range(4)}), [])


class FakeApi:
    """Answers queries for one raid with five members."""

    def __init__(self):
        self.queries = []

    def query(self, query):
        self.queries.append(query)
        if "members(" in query:
            return {"guildData": {"guild": {"name": "Test", "members": {"has_more_pages": False, "data": [
                {"id": i, "name": f"Player {i}", "classID": 11, "level": 60 if i < 5 else 20} for i in range(6)
            ]}}}}
        if "recentReports" in query:
            reports = {"data": [{
                "code": "RAID", "startTime": (NOW - 7 * DAY) * 1000, "endTime": (NOW - 7 * DAY) * 1000,
                "zone": {"id": 3002},
            }]}
            return {"characterData": {f"c{i}": {"recentReports": reports} for i in range(5)}}
        if "CombatantInfo" in query:
            return {"reportData": {"report": {"events": {"nextPageTimestamp": None, "data": [
                {"fight": 1, "sourceID": i, "auras": [{"ability": 17626, "name": "Flask of the Titans"}], "gear": []}
                for i in range(5)
            ]}}}}
        if "fights(" in query:
            return {"reportData": {"report": {
                "masterData": {"actors": [{"id": i, "name": f"Player {i}"} for i in range(5)]},
                "fights": [{"id": 1, "encounterID": 1, "startTime": 0, "friendlyPlayers": list(range(5)),
                            "friendlySpecs": ["Fury"] * 5}],
            }}}
        if "zoneRankings" in query:
            return {"characterData": {f"c{i}": {"z3002": {"medianPerformanceAverage": 50 + i}} for i in range(5)}}
        raise AssertionError(query)


class Collect(unittest.TestCase):
    def test_from_api_to_import_string(self):
        with tempfile.TemporaryDirectory() as cache:
            text = wcl_sync.collect(FakeApi(), 1, Path(cache), NOW, log=lambda *_: None)
        lines = text.split("~")
        self.assertEqual(lines[0], f"NOFAME;1;{NOW};5")
        self.assertEqual(lines[1], f"Player 0;WARRIOR;Fury;DAMAGER;{NOW - 7 * DAY};100;50;33")
        self.assertEqual(lines[-1], "END")

    def test_only_asks_for_the_parses_of_raiders(self):
        """Each of them is expensive, and there's a limit per hour."""
        api = FakeApi()
        original = api.query

        def query(text):
            answer = original(text)
            if "CombatantInfo" not in text and "fights(" in text:
                answer["reportData"]["report"]["masterData"]["actors"][0]["name"] = "Somebody Else"
            return answer

        api.query = query
        with tempfile.TemporaryDirectory() as cache:
            wcl_sync.collect(api, 1, Path(cache), NOW, log=lambda *_: None)
        rankings = [q for q in api.queries if "zoneRankings" in q]
        self.assertEqual(len(rankings), 1)
        self.assertNotIn("id:0)", rankings[0])
        self.assertIn("id:1)", rankings[0])

    def test_only_exports_players_who_raided_and_skips_tank_rankings(self):
        api = FakeApi()
        original = api.query

        def query(text):
            answer = original(text)
            if "fights(" in text:
                fight = answer["reportData"]["report"]["fights"][0]
                fight["friendlySpecs"] = ["Protection", "Holy", "Fury", "Fury"]
                fight["friendlyPlayers"] = [0, 1, 2, 3]
            return answer

        api.query = query
        with tempfile.TemporaryDirectory() as cache:
            text = wcl_sync.collect(api, 1, Path(cache), NOW, log=lambda *_: None)
        self.assertIn(f"NOFAME;1;{NOW};4~", text)
        self.assertIn("Protection;TANK;", text)
        self.assertNotIn("Player 4;", text)
        ranking = next(q for q in api.queries if "zoneRankings" in q)
        self.assertNotIn("id:0)", ranking)
        self.assertIn("id:1){z3002:zoneRankings(zoneID:3002,metric:hps)", ranking)
        self.assertIn("id:2){z3002:zoneRankings(zoneID:3002,metric:dps)", ranking)

    def test_resumes_after_rate_limit_and_refreshes_after_success(self):
        first = FakeApi()

        def interrupted(text):
            if "zoneRankings" in text:
                raise SystemExit(wcl_sync.LIMIT_REACHED)
            return first.query(text)

        with tempfile.TemporaryDirectory() as folder:
            cache = Path(folder)
            api = FakeApi()
            with patch.object(api, "query", side_effect=interrupted):
                with self.assertRaisesRegex(SystemExit, "limit"):
                    wcl_sync.collect(api, 1, cache, NOW, log=lambda *_: None)
            resumed = FakeApi()
            result = wcl_sync.collect(resumed, 1, cache, NOW + 3600, log=lambda *_: None)
            self.assertIn("100;50;33", result)
            self.assertFalse(any("recentReports" in q or "fights(" in q for q in resumed.queries))
            self.assertTrue(any("zoneRankings" in q for q in resumed.queries))
            fresh = FakeApi()
            wcl_sync.collect(fresh, 1, cache, NOW + 3601, log=lambda *_: None)
            self.assertTrue(any("recentReports" in q for q in fresh.queries))

    def test_wait_retries_only_missing_queries_and_does_not_touch_the_clipboard(self):
        class LimitedApi(FakeApi):
            def query(self, query):
                if "zoneRankings" in query:
                    raise wcl_sync.RateLimited(wcl_sync.LIMIT_REACHED)
                return super().query(query)

            def retry_after(self):
                return 43

        resumed = FakeApi()
        with tempfile.TemporaryDirectory() as folder:
            output = Path(folder, "guild_data.txt")
            with patch.object(wcl_sync, "OUTPUT", output), patch.object(wcl_sync, "CACHE", Path(folder)), \
                    patch.object(wcl_sync, "read_env", return_value=("id", "secret")), \
                    patch.object(wcl_sync, "Api", side_effect=[LimitedApi(), resumed]), \
                    patch.object(wcl_sync.time, "sleep") as sleep, patch.object(wcl_sync.time, "time", return_value=NOW), \
                    patch.object(wcl_sync, "copy_to_clipboard") as copy, patch("builtins.print"):
                wcl_sync.main(wait=True, clipboard=False)
            sleep.assert_called_once_with(43)
            copy.assert_not_called()
            self.assertEqual(len(resumed.queries), 1)
            self.assertIn("zoneRankings", resumed.queries[0])
            self.assertIn("100;50;33", output.read_text())
            self.assertFalse(any(Path(folder).glob("pending-*.json")))

    def test_keeps_progress_if_saving_the_export_fails(self):
        with tempfile.TemporaryDirectory() as folder:
            with self.assertRaises(OSError):
                wcl_sync.collect(FakeApi(), 1, Path(folder), NOW, log=lambda *_: None, output=Path(folder))
            resumed = FakeApi()
            result = wcl_sync.collect(resumed, 1, Path(folder), NOW, log=lambda *_: None)
            self.assertIn("100;50;33", result)
            self.assertEqual(resumed.queries, [])

    def test_progress_expires_and_is_specific_to_the_guild(self):
        with tempfile.TemporaryDirectory() as folder:
            cache = Path(folder)
            api = FakeApi()
            for guild, now in [(1, NOW), (1, NOW + 1), (2, NOW + 1), (1, NOW + wcl_sync.RESUME_FOR)]:
                wcl_sync.PendingQueries(api, cache, guild, now).query("recentReports")
            self.assertEqual(api.queries, ["recentReports"] * 3)

    def test_no_pulls_do_not_replace_the_previous_export(self):
        with tempfile.TemporaryDirectory() as folder:
            output = Path(folder, "guild_data.txt")
            output.write_text("previous")
            with patch.object(wcl_sync, "OUTPUT", output), patch.object(wcl_sync, "CACHE", Path(folder)), \
                    patch.object(wcl_sync, "read_env", return_value=("id", "secret")), \
                    patch.object(wcl_sync, "Api", return_value=FakeApi()), \
                    patch.object(wcl_sync, "fetch_report_lists", return_value={}), \
                    patch.object(wcl_sync, "copy_to_clipboard") as copy, patch("builtins.print"):
                with self.assertRaisesRegex(SystemExit, "No guild pulls"):
                    wcl_sync.main()
            self.assertEqual(output.read_text(), "previous")
            copy.assert_not_called()

    def test_finished_reports_are_only_downloaded_once(self):
        api = FakeApi()
        with tempfile.TemporaryDirectory() as cache:
            wcl_sync.collect(api, 1, Path(cache), NOW, log=lambda *_: None)
            api.queries.clear()
            again = wcl_sync.collect(api, 1, Path(cache), NOW, log=lambda *_: None)
        self.assertFalse([q for q in api.queries if "fights(" in q or "CombatantInfo" in q])
        self.assertIn("Player 0;WARRIOR;Fury", again)

    def test_a_broken_cache_is_downloaded_again(self):
        with tempfile.TemporaryDirectory() as cache:
            Path(cache, "RAID.json").write_text("{", encoding="utf-8")
            self.assertIn("Fury", wcl_sync.collect(FakeApi(), 1, Path(cache), NOW, log=lambda *_: None))

    def test_a_report_still_being_uploaded_isnt_cached(self):
        with tempfile.TemporaryDirectory() as cache:
            wcl_sync.collect(FakeApi(), 1, Path(cache), NOW - 7 * DAY, log=lambda *_: None)
            self.assertEqual(list(Path(cache).iterdir()), [])


class Api(unittest.TestCase):
    def api(self, *answers):
        answers = list(answers)
        self.requests = []

        def send(url, body, headers):
            self.requests.append((url, body, headers))
            return answers.pop(0)

        return wcl_sync.Api("id", "secret", send=send)

    def test_logs_in_and_returns_data(self):
        api = self.api((200, b'{"access_token": "tok"}'), (200, b'{"data": {"a": 1}}'))
        self.assertEqual(api.query("{a}"), {"a": 1})
        self.assertEqual(self.requests[1][2]["Authorization"], "Bearer tok")
        self.assertEqual(json.loads(self.requests[1][1]), {"query": "{a}"})

    def test_wrong_credentials(self):
        with self.assertRaisesRegex(SystemExit, "credentials"):
            self.api((401, b"{}"))

    def test_rate_limit(self):
        api = self.api((200, b'{"access_token": "tok"}'), (429, b""))
        with self.assertRaisesRegex(SystemExit, "hour"):
            api.query("{a}")

    def test_limit_reported_as_a_query_error(self):
        error = b'{"errors": [{"message": "no database points remaining"}]}'
        api = self.api((200, b'{"access_token": "tok"}'), (200, error))
        with self.assertRaisesRegex(SystemExit, "hour"):
            api.query("{a}")

    def test_waits_for_the_actual_reset_with_a_small_margin(self):
        quota = {"pointsResetIn": 80, "databasePointsSpentThisHour": 250, "databaseLimitPerHour": 250}
        api = self.api((200, b'{"access_token": "tok"}'), (200, json.dumps({"data": {"rateLimitData": quota}})))
        with patch("builtins.print"):
            self.assertEqual(api.retry_after(), 85)

    def test_waits_an_hour_when_even_the_quota_query_is_blocked(self):
        api = self.api((200, b'{"access_token": "tok"}'), (429, b""))
        self.assertEqual(api.retry_after(), 3600)

    def test_query_errors_arent_hidden(self):
        api = self.api((200, b'{"access_token": "tok"}'), (200, b'{"errors": [{"message": "Bad field"}]}'))
        with self.assertRaisesRegex(SystemExit, "Bad field"):
            api.query("{a}")


if __name__ == "__main__":
    unittest.main()
