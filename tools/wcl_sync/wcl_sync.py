#!/usr/bin/env python3
"""Gets the guild's raid data from Warcraft Logs and creates the text to import in the addon.

Usage: python3 tools/wcl_sync/wcl_sync.py [--wait] [--no-clipboard]

Needs a file called ".env", next to this one or in the root of the repository, with:
    WCL_CLIENT_ID=...
    WCL_CLIENT_SECRET=...

The result is copied to the clipboard and saved as guild_data.txt next to this file.
"""

import argparse
import base64
import json
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from collections import Counter
from pathlib import Path

import guild_data

GUILD_ID = 838123
SITE = "https://forever.warcraftlogs.com"
TOKEN_URL = "https://www.warcraftlogs.com/oauth/token"

HERE = Path(__file__).resolve().parent
ENV_FILES = [HERE / ".env", HERE.parents[1] / ".env"]
CACHE = HERE / ".cache"
OUTPUT = HERE / "guild_data.txt"

MAX_LEVEL = 60
# Onyxia, Hyjal Summit and Barrow Deeps
RAID_ZONES = range(3001, 3007)
# Half of the smallest raid, see guild_data.GUILD_SHARE
MIN_MEMBERS = 5
# Reports may still receive new fights for a while
FINISHED_AFTER = 24 * 3600
CHARACTERS_PER_QUERY = 10
RESUME_FOR = 6 * 3600
LIMIT_REACHED = "Reached the Warcraft Logs limit. Try again in an hour. Completed queries are saved for 6 hours."


class RateLimited(SystemExit):
    """A temporary quota error. Other API errors should not trigger an automatic retry."""


def read_env(paths):
    values = {}
    for path in paths:
        if path.is_file():
            for line in path.read_text(encoding="utf-8-sig").splitlines():
                key, separator, value = line.partition("=")
                if separator and not key.strip().startswith("#"):
                    values.setdefault(key.strip(), value.strip().strip("\"'"))
    missing = [key for key in ("WCL_CLIENT_ID", "WCL_CLIENT_SECRET") if not values.get(key)]
    if missing:
        sys.exit(f"Missing {' and '.join(missing)}. Add them to {paths[-1]}")
    return values["WCL_CLIENT_ID"], values["WCL_CLIENT_SECRET"]


def send_request(url, body, headers):
    request = urllib.request.Request(url, data=body, headers={"User-Agent": "wcl-sync/1.0", **headers})
    try:
        with urllib.request.urlopen(request, timeout=60) as response:
            return response.status, response.read()
    except urllib.error.HTTPError as error:
        return error.code, error.read()
    except urllib.error.URLError as error:
        sys.exit(f"Can't reach Warcraft Logs: {error.reason}")


class Api:
    def __init__(self, client_id, secret, send=send_request):
        self.send = send
        login = base64.b64encode(f"{client_id}:{secret}".encode()).decode()
        status, body = send(TOKEN_URL, b"grant_type=client_credentials", {"Authorization": f"Basic {login}"})
        if status != 200:
            sys.exit(f"Warcraft Logs rejected the credentials in .env (HTTP {status}).")
        self.token = json.loads(body)["access_token"]

    def query(self, query):
        status, body = self.send(
            f"{SITE}/api/v2/client",
            json.dumps({"query": query}).encode(),
            {"Authorization": f"Bearer {self.token}", "Content-Type": "application/json"},
        )
        if status == 429:
            raise RateLimited(LIMIT_REACHED)
        if status != 200:
            sys.exit(f"Warcraft Logs failed with HTTP {status}.")
        answer = json.loads(body)
        errors = "; ".join(sorted({error["message"] for error in answer.get("errors") or []}))
        if "points remaining" in errors.lower():
            raise RateLimited(LIMIT_REACHED)
        if errors:
            sys.exit(f"Warcraft Logs rejected the query: {errors}")
        return answer["data"]

    def retry_after(self):
        """Database and application points share a reset time. HTTP 429 may block this query too."""
        try:
            quota = self.query(
                "{rateLimitData{pointsResetIn databasePointsSpentThisHour databaseLimitPerHour}}"
            )["rateLimitData"]
        except RateLimited:
            return 3600
        print(f"Database points used: {quota['databasePointsSpentThisHour']}/{quota['databaseLimitPerHour']}.")
        return max(0, quota["pointsResetIn"]) + 5


class PendingQueries:
    """Keep completed character queries across interrupted runs, never across successful syncs."""

    def __init__(self, api, cache, guild_id, now):
        self.api = api
        self.path = cache / f"pending-{guild_id}.json"
        self.started = now
        self.answers = {}
        try:
            saved = json.loads(self.path.read_text(encoding="utf-8"))
            if 0 <= now - saved["started"] < RESUME_FOR and isinstance(saved["answers"], dict):
                self.started = saved["started"]
                self.answers = saved["answers"]
        except (FileNotFoundError, ValueError, TypeError, KeyError):
            pass

    def query(self, query):
        if query not in self.answers:
            self.answers[query] = self.api.query(query)
            self.path.parent.mkdir(parents=True, exist_ok=True)
            data = {"started": self.started, "answers": self.answers}
            write_atomic(self.path, json.dumps(data))
        return self.answers[query]

    def finish(self):
        self.path.unlink(missing_ok=True)


def write_atomic(path, text):
    """Leave the previous file intact if writing is interrupted."""
    tmp = tempfile.NamedTemporaryFile(dir=path.parent, delete=False)
    try:
        with tmp:
            tmp.write(text.encode("utf-8"))
        Path(tmp.name).replace(path)
    finally:
        Path(tmp.name).unlink(missing_ok=True)


def chunks(items, size):
    return [items[i:i + size] for i in range(0, len(items), size)]


def fetch_roster(api, guild_id):
    """Returns {name: {id, class}} for every max level character."""
    roster, page, more = {}, 1, True
    while more:
        members = api.query(
            f"{{guildData{{guild(id:{guild_id}){{members(limit:100,page:{page})"
            "{has_more_pages data{id name classID level}}}}}"
        )["guildData"]["guild"]["members"]
        for member in members["data"]:
            if member["level"] == MAX_LEVEL and member["classID"] in guild_data.CLASSES:
                roster[member["name"]] = {"id": member["id"], "class": guild_data.CLASSES[member["classID"]]}
        page, more = page + 1, members["has_more_pages"]
    return roster


def fetch_report_lists(api, roster):
    """Returns {character id: [reports]}. The guild doesn't own its reports, so they're found through its members."""
    lists = {}
    for ids in chunks(sorted(member["id"] for member in roster.values()), CHARACTERS_PER_QUERY):
        characters = api.query("{characterData{" + " ".join(
            f"c{i}:character(id:{i}){{recentReports(limit:100){{data{{code startTime endTime zone{{id}}}}}}}}"
            for i in ids
        ) + "}}")["characterData"]
        for i in ids:
            character = characters[f"c{i}"]
            lists[i] = character["recentReports"]["data"] if character else []
    return lists


def select_reports(lists):
    """Returns the raid reports with enough members in them to be a guild raid."""
    reports, members = {}, Counter()
    for listed in lists.values():
        for report in {r["code"]: r for r in listed}.values():
            if report["zone"] and report["zone"]["id"] in RAID_ZONES:
                reports[report["code"]] = report
                members[report["code"]] += 1
    return [report for code, report in sorted(reports.items()) if members[code] >= MIN_MEMBERS]


def fetch_report(api, listed):
    code = listed["code"]
    report = api.query(
        f'{{reportData{{report(code:"{code}"){{masterData{{actors(type:"Player"){{id name}}}}'
        "fights(killType:Encounters){id encounterID startTime friendlyPlayers friendlySpecs}}}}"
    )["reportData"]["report"]
    fights = report["fights"] or []
    present = {player for fight in fights for player in fight["friendlyPlayers"] or []}
    infos, start = [], 0
    while fights and start is not None:
        events = api.query(
            f'{{reportData{{report(code:"{code}"){{events(dataType:CombatantInfo,limit:10000,startTime:{start},'
            f"fightIDs:{[fight['id'] for fight in fights]}){{data nextPageTimestamp}}}}}}}}"
        )["reportData"]["report"]["events"]
        infos += [{key: event.get(key) for key in ("fight", "sourceID", "auras", "gear")} for event in events["data"]]
        start = events["nextPageTimestamp"]
    return {
        "code": code,
        "zone": listed["zone"]["id"],
        "start": listed["startTime"] / 1000,
        # Lists instead of a dictionary, as JSON would turn the ids into strings
        "actors": [[a["id"], a["name"]] for a in report["masterData"]["actors"] if a["id"] in present],
        "fights": fights,
        "infos": infos,
    }


def load_report(api, listed, cache, now):
    """Finished reports never change, so they're only downloaded once."""
    path = cache / f"{listed['code']}.json"
    report = None
    if path.is_file():
        try:
            report = json.loads(path.read_text(encoding="utf-8"))
        except ValueError:
            pass  # Interrupted while writing it, so get it again
    if not report:
        report = fetch_report(api, listed)
        if now - listed["endTime"] / 1000 > FINISHED_AFTER:
            cache.mkdir(parents=True, exist_ok=True)
            write_atomic(path, json.dumps(report))
    report["actors"] = dict(report["actors"])
    return report


def fetch_parses(api, roster, roles, zones):
    parses = {}
    for names in chunks(sorted(roles), CHARACTERS_PER_QUERY):
        characters = api.query("{characterData{" + " ".join(
            f"c{roster[name]['id']}:character(id:{roster[name]['id']}){{" + " ".join(
                f"z{zone}:zoneRankings(zoneID:{zone},metric:{'hps' if roles[name] == 'HEALER' else 'dps'})"
                for zone in zones
            ) + "}" for name in names
        ) + "}}")["characterData"]
        for name in names:
            rankings = characters[f"c{roster[name]['id']}"]
            if rankings:
                parses[name] = guild_data.average_parse(rankings.values())
    return parses


def collect(api, guild_id, cache, now, log=print, output=None):
    """Returns the text to import."""
    pending = PendingQueries(api, cache, guild_id, now)
    if pending.answers:
        log("Resuming the interrupted sync.")
    roster = fetch_roster(pending, guild_id)
    log(f"{len(roster)} members at level {MAX_LEVEL}")
    listed = select_reports(fetch_report_lists(pending, roster))
    log(f"Checking {len(listed)} raid reports")
    reports = [load_report(api, report, cache, now) for report in listed]
    pulls = guild_data.guild_pulls(reports, roster)
    log(f"{len(pulls)} guild pulls in {len(reports)} reports")
    if not pulls:
        pending.finish()
        sys.exit("No guild pulls found. Check the guild and raid zones. No export was made.")

    # Never invent a first raid date for members who haven't raided with us.
    seen = {name for pull in pulls for name in pull["players"]}
    raiders = {name: roster[name] for name in sorted(seen)}
    rows = guild_data.summarise(raiders, pulls, {}, now)
    roles = {r["name"]: r["role"] for r in rows if r["role"] in ("HEALER", "DAMAGER")}
    log(f"{len(raiders)} raiders. Getting rankings for {len(roles)} healers and damage dealers.")
    parses = fetch_parses(pending, raiders, roles, sorted({pull["zone"] for pull in pulls}))
    rows = guild_data.summarise(raiders, pulls, parses, now)
    log(f"Rankings checked: {len(roles)}. With a recorded parse: {sum(r['parse'] is not None for r in rows)}.")
    text = guild_data.to_import_string(rows, now)
    if output is not None:
        write_atomic(output, text)
    pending.finish()
    return text


def copy_to_clipboard(text):
    command, encoding = {
        "win32": (["clip"], "utf-16"), "darwin": (["pbcopy"], "utf-8"),
    }.get(sys.platform, (["xclip", "-selection", "clipboard"], "utf-8"))
    try:
        subprocess.run(command, input=text.encode(encoding), check=True)
        return True
    except (OSError, subprocess.CalledProcessError):
        return False


def main(wait=False, clipboard=True):
    while True:
        api = Api(*read_env(ENV_FILES))
        try:
            text = collect(api, GUILD_ID, CACHE, int(time.time()), output=OUTPUT)
            break
        except RateLimited:
            delay = api.retry_after()
            retry_at = time.strftime("%H:%M:%S", time.localtime(time.time() + delay))
            if not wait:
                sys.exit(f"Reached the Warcraft Logs limit. Run again at {retry_at} to resume.")
            print(f"Waiting for Warcraft Logs. Resuming at {retry_at} (local time).", flush=True)
            time.sleep(delay)

    print(f"Saved to {OUTPUT}")
    if not clipboard:
        return
    if copy_to_clipboard(text):
        print("Copied to the clipboard. Paste it in the game with /rc guild")
    else:
        print("Couldn't use the clipboard. Copy the contents of the file and paste them in the game with /rc guild")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Export guild raid data from Warcraft Logs for /rc guild.")
    parser.add_argument("--wait", action="store_true", help="Resume automatically when the hourly quota resets.")
    parser.add_argument("--no-clipboard", action="store_true", help="Only save the file, leaving the clipboard alone.")
    args = parser.parse_args()
    main(wait=args.wait, clipboard=not args.no_clipboard)
