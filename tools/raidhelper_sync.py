"""Copies a Discord server's raid-helper.xyz calendar into WoW, for the Raid Almanac addon. Pure Python, no dependencies.

    py tools/raidhelper_sync.py setup          # asks for the calendar link, the API key and the AddOns folder
    py tools/raidhelper_sync.py                # fetches once
    py tools/raidhelper_sync.py --watch 10     # fetches every 10 minutes until you press Ctrl+C
    py tools/raidhelper_sync.py event <link>   # without an API key: adds one raid by its link, and fetches

Listing a server's events needs its API key, which only its admins can see. Reading one event whose id is known needs no
key, so without it the tool reads every raid it knows of:

  - the ones the addon knows, from guild members or from a link pasted in the game. It reads their ids from the addon's
    SavedVariables, which the game writes at every /reload and logout.
  - the ones added with "event", by their raid-helper link or the link of their Discord message.
  - the ones you've signed up for, with your personal API key (/usersettings apikey show in Discord).

It writes a small companion addon, RaidAlmanac_Data, next to RaidAlmanac. It never changes SavedVariables: the game
writes those from memory at every /reload and logout, so whatever was changed in them meanwhile is lost. An addon's
Lua files are only ever read, and are read again at every /reload.

The settings are kept in .raidalmanac.json in your home folder, outside the addon, so the API key can't end up in a
release. RAIDHELPER_API_KEY in the environment is used instead of the saved server key when it's set. The keys are only
sent to raid-helper.xyz. Discord user ids and sign-up notes aren't written to the game.

The fields read here are the ones documented at https://raid-helper.xyz/documentation/api (v4, December 2026).
"""
import argparse
import email.utils
import getpass
import hashlib
import json
import os
import re
import sys
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

API = "https://raid-helper.xyz/api/v4"
CONFIG = Path.home() / ".raidalmanac.json"
DATA_ADDON = "RaidAlmanac_Data"
FORMAT = 1
DAY = 86400
FOLLOW_MAX = 60   # raids read one by one because the addon knows them
TITLE_MAX, NAME_MAX, DESC_MAX = 80, 40, 300   # bytes; the whole calendar is also sent between guild members

TOC = """## Interface: 16001
## Title: Raid Almanac (data)
## Notes: The calendar Raid Almanac shows. Written by its sync tool: don't edit.
## Author: Jayrox
## Version: 1

Data.lua
"""


class SyncError(Exception):
    """Something the player can act on; shown without a traceback."""


class NoRedirect(urllib.request.HTTPRedirectHandler):
    # urllib would send the Authorization header along to wherever a redirect points
    def redirect_request(self, *args, **kwargs):
        return None


opener = urllib.request.build_opener(NoRedirect)
clock = {"ahead": 0}   # seconds raid-helper's clock is ahead of this computer's


def set_clock(date):
    """Guild members keep whichever copy was read last, so a computer whose clock is wrong mustn't stamp it."""
    try:
        ahead = email.utils.parsedate_to_datetime(date).timestamp() - time.time()
    except (TypeError, ValueError):
        return
    clock["ahead"] = round(ahead) if abs(ahead) > 5 else 0


def get_json(url, headers=None):
    request = urllib.request.Request(url, headers={
        "Accept": "application/json", "User-Agent": "raid-calendar-sync/1.0", **(headers or {})})
    try:
        with opener.open(request, timeout=30) as response:
            body = json.loads(response.read().decode("utf-8"))
            set_clock(response.headers.get("Date"))
    except urllib.error.HTTPError as e:
        if e.code in (401, 403):
            raise SyncError("raid-helper refused the API key. Discord shows the current one: /apikey (the server's, for "
                            "admins) or /usersettings apikey show (your own). Then run setup again.") from None
        if e.code == 429:
            raise SyncError("raid-helper says there were too many requests. Try again later.") from None
        raise SyncError(f"raid-helper answered with error {e.code}.") from None
    except (urllib.error.URLError, TimeoutError, OSError) as e:
        raise SyncError(f"Can't reach raid-helper: {getattr(e, 'reason', e)}") from None
    except ValueError:
        raise SyncError("raid-helper's answer wasn't JSON.") from None
    if isinstance(body, list):
        body = {"events": body}
    if not isinstance(body, dict):
        raise SyncError("raid-helper's answer had an unexpected shape.")
    if body.get("status") == "failed":
        raise SyncError(f"raid-helper refused the request: {body.get('reason') or 'no reason given'}")
    return body


def fetch_list(server, key, start, end, api=API):
    """Every posted event between two times, sign-ups included."""
    events, page = [], 1
    while True:
        body = get_json(f"{api}/servers/{server}/events", {
            "Authorization": key, "Page": str(page), "IncludeSignUps": "true",
            "StartTimeFilter": str(start), "EndTimeFilter": str(end)})
        posted = body.get("postedEvents")
        if posted is None and (body.get("eventsTransmitted") == 0 or body.get("eventsOverall") == 0):
            posted = []
        if not isinstance(posted, list):
            # never mistake a changed answer for an empty calendar: that would clear everyone's
            raise SyncError("raid-helper's answer has no event list; nothing was changed.")
        events += posted
        if page >= int(body.get("pages") or 1):
            return events
        page += 1


def add_roles(events, cache, api=API, pause=0.5):
    """The list leaves out each sign-up's role, so ask for the event itself, but only when something in it changed."""
    fresh = {}
    for event in events:
        event_id = str(event.get("id"))
        if not event_id.isdigit():
            continue
        mark = hashlib.sha1(json.dumps(event, sort_keys=True).encode()).hexdigest()
        known = cache.get(event_id)
        if known and known["mark"] == mark:
            roles = known["roles"]
        else:
            try:
                full = get_json(f"{api}/events/{event_id}")   # needs no key
            except SyncError as e:
                print(f"  no roles for \"{event.get('title')}\": {e}")
                continue
            roles = {str(s.get("id")): s.get("roleName") for s in full.get("signUps") or []}
            time.sleep(pause)
        fresh[event_id] = {"mark": mark, "roles": roles}
        for s in event.get("signUps") or []:
            s["roleName"] = s.get("roleName") or roles.get(str(s.get("id")))
    cache.clear()
    cache.update(fresh)


def my_events(config, start, end, api=API):
    """The ids of the raids on this server you've signed up for. The answer has no one else's sign-ups in it."""
    body = get_json(f"{api}/users/{urllib.parse.quote(config['user_key'], safe='')}/events")
    # documented as an array, without saying whether it's wrapped like a server's list is
    found = body.get("events", body.get("postedEvents"))
    if not isinstance(found, list):
        raise SyncError("raid-helper's answer has no event list; nothing was changed.")
    return [str(e.get("id")) for e in found if str(e.get("serverId")) == config["server"]
            and str(e.get("id")).isdigit() and start <= number(e.get("startTime")) <= end]


def followed(config):
    """The raids the addon knows of, on this server. Their ids can come from any guild member, so they're only numbers here,
    and fetch_single drops the ones that turn out to be from another server."""
    ids = []
    game = Path(config["addons"]).parent.parent
    for path in sorted(game.glob("WTF/Account/*/SavedVariables/RaidAlmanac.lua")):
        try:
            text = path.read_text(encoding="utf-8", errors="replace")
        except OSError:
            continue   # the game may be writing it
        found = re.search(r'\["follow"\] = "(\d+);([\d,]*)"', text)
        if found and found.group(1) in ("0", config["server"]):
            ids += [i for i in found.group(2).split(",") if 15 <= len(i) <= 20 and i not in ids]
    return ids[:FOLLOW_MAX]


def fetch_single(ids, config, api=API, pause=0.5):
    """Raids one by one. One that's gone is skipped, so it doesn't stop the others."""
    events, reason = [], None
    for event_id in ids:
        try:
            event = get_json(f"{api}/events/{event_id}")
        except SyncError as e:
            reason = e
            print(f"  event {event_id}: {e}")
            continue
        if str(event.get("serverId")) == config["server"]:
            events.append(event)
        time.sleep(pause)
    if ids and not events:
        raise SyncError(f"None of the raids could be read. {reason or ''}".strip())
    return events


def add_event(link, api=API):
    """Remembers one raid by its link. Works without setup when WoW is in a usual place."""
    config = load_config() if CONFIG.exists() else {}
    # an event's id is that of its Discord message, the last number in both kinds of link
    numbers = re.findall(r"\d{15,20}", link)
    if not numbers:
        raise SyncError("That has no event id in it. Use the raid's raid-helper link, or Copy Message Link on its post in Discord.")
    event_id = numbers[-1]
    server = str(get_json(f"{api}/events/{event_id}").get("serverId") or "")
    if not server.isdigit():
        raise SyncError("raid-helper's answer doesn't say which Discord server that raid is on.")
    if config.get("server", server) != server:
        raise SyncError("That raid is on another Discord server than your calendar.")
    addons = config.get("addons") or find_addons()
    if not addons:
        raise SyncError("Can't find the AddOns folder. Run setup, and leave the API key empty.")
    ids = config.get("event_ids", [])
    config = {"days_back": 7, "days_ahead": 60, **config, "server": server, "addons": addons,
              "event_ids": ids if event_id in ids else ids + [event_id]}
    CONFIG.write_text(json.dumps(config, indent=2), encoding="utf-8")


def clean(text, limit):
    """Discord text made fit for the game's fonts: no markup, custom emotes or emoji, one line, at most limit bytes."""
    text = str(text or "")
    text = re.sub(r"<a?:(\w+):\d+>", "", text)                  # custom emotes
    text = re.sub(r"<(?:@[!&]?|#|t:)[^>]*>", "", text)          # mentions and timestamps
    text = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", text)        # links
    text = re.sub(r"\*\*|__|~~|`", "", text)
    text = "".join(c for c in text if ord(c) < 0x2190 or 0x2E80 <= ord(c) < 0xD800 or 0xF900 <= ord(c) < 0xFE00)
    # accents that don't combine into one letter (stacked marks in names) aren't in the game's fonts either
    text = "".join(c for c in unicodedata.normalize("NFC", text) if not unicodedata.combining(c)
                   and unicodedata.category(c) != "Mn")
    text = re.sub(r"[\x00-\x1f\x7f\s\u200b-\u200f]+", " ", text).strip()
    return text.encode("utf-8")[:limit].decode("utf-8", "ignore").strip()


def number(value):
    try:
        return int(value)
    except (TypeError, ValueError):
        return 0


def convert(event):
    signups = sorted(event.get("signUps") or [], key=lambda s: (number(s.get("entryTime")), number(s.get("id"))))
    return {
        "id": str(event["id"]),
        "title": clean(event.get("title"), TITLE_MAX) or "Raid",
        "start": number(event.get("startTime")),
        "stop": number(event.get("endTime")),
        "close": number(event.get("closeTime") or event.get("closingTime")),   # the list's name, a single event's
        "leader": clean(event.get("leaderName"), NAME_MAX),
        "desc": clean(event.get("description"), DESC_MAX),
        "signups": [{
            "name": clean(s.get("name"), NAME_MAX) or "?",
            "class": clean(s.get("className"), NAME_MAX),
            "spec": clean(s.get("specName"), NAME_MAX),
            "role": clean(s.get("roleName"), NAME_MAX),
            "status": clean(s.get("status"), NAME_MAX),
        } for s in signups],
    }


def lua(value, indent=""):
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, int):
        return str(value)
    if isinstance(value, str):
        out = value.replace("\\", "\\\\").replace('"', '\\"')
        return '"' + re.sub(r"[\x00-\x1f\x7f]", lambda m: f"\\{ord(m.group()):03d}", out) + '"'
    if isinstance(value, dict):
        return "{ " + ", ".join(f'["{k}"] = {lua(v, indent)}' for k, v in value.items()) + " }"
    inner = indent + "  "
    return "{" + "".join(f"\n{inner}{lua(v, inner)}," for v in value) + ("\n" + indent if value else "") + "}"


def render(server, events, start, end, fetched, partial=False):
    data = [convert(e) for e in events if str(e.get("id", "")).isdigit() and start <= number(e.get("startTime")) <= end]
    data.sort(key=lambda e: (e["start"], e["id"]))
    text = ("-- Written by Raid Almanac's tools/raidhelper_sync.py. Do not edit: run the tool again.\n"
            "RaidAlmanacImport = {\n"
            f"  format = {FORMAT}, server = {lua(str(server))}, fetched = {fetched}, from = {start}, to = {end},\n"
            f"  partial = {lua(partial)},\n"
            f"  events = {lua(data, '  ')},\n}}\n")
    return text, data


def write(addons, text):
    """Returns True when the companion addon is new, which the game only notices when it starts."""
    folder = Path(addons) / DATA_ADDON
    new = not folder.is_dir()
    folder.mkdir(exist_ok=True)
    for name, content in ((f"{DATA_ADDON}.toc", TOC), ("Data.lua", text)):
        part = folder / (name + ".part")
        part.write_text(content, encoding="utf-8", newline="\n")
        os.replace(part, folder / name)   # in one step: a /reload never sees half a file
    return new


def sync(config, cache, api=API, now=None, pause=0.5):
    real, now = now is None, int(now or time.time())
    start, end = now - config.get("days_back", 7) * DAY, now + config.get("days_ahead", 60) * DAY
    key = os.environ.get("RAIDHELPER_API_KEY") or config.get("api_key")
    if key:
        events = fetch_list(config["server"], key, start, end, api)
        add_roles(events, cache, api, pause)
    else:
        ids = my_events(config, start, end, api) if config.get("user_key") else []
        for i in config.get("event_ids", []) + followed(config):
            if i not in ids:
                ids.append(i)
        if not ids and not config.get("user_key"):
            raise SyncError("No raids to read yet. Paste a raid's link in the game with /almanac add <link> and type /reload, "
                            "or run: py tools/raidhelper_sync.py event <link>")
        events = fetch_single(ids, config, api, pause)
    text, data = render(config["server"], events, start, end, now + (clock["ahead"] if real else 0), partial=not key)
    if not Path(config["addons"]).is_dir():
        raise SyncError(f"There's no folder {config['addons']}. Run setup again.")
    new = write(config["addons"], text)
    print(f"{time.strftime('%H:%M')}  {len(data)} events, {sum(len(e['signups']) for e in data)} sign-ups. "
          + ("Restart WoW to load them (only needed this first time)." if new else "Type /reload in the game to load them."))


def server_id(text):
    found = re.search(r"\d{15,20}", text)
    return found and found.group()


def find_addons():
    return next((str(p) for p in (Path(root) / r"World of Warcraft\_forever_\Interface\AddOns" for root in (
        r"C:\Program Files (x86)", r"C:\Program Files", "C:\\", "D:\\", r"C:\Games", r"D:\Games")) if p.is_dir()), None)


def setup():
    old = load_config() if CONFIG.exists() else {}

    def ask(question, default=None):
        return input(f"{question}{f' [{default}]' if default else ''}: ").strip().strip('"') or default or ""

    server = server_id(ask("Your calendar's link, or the Discord server id", old.get("server")))
    if not server:
        raise SyncError("That has no server id in it. The link looks like https://raid-helper.xyz/calendar/123456789012345678")

    def ask_key(question, saved):
        return getpass.getpass(f"{question} [{'keep the saved one' if saved else 'none'}]: ").strip() or saved or ""

    print("Keys aren't shown as you type or paste. Press Enter to skip one you don't have.")
    print("The server's key gives the whole calendar. An admin sees it with /apikey in Discord.")
    key = ask_key("Server API key", old.get("api_key"))
    user_key = ""
    if not key:
        print("Your personal key gives the raids you've signed up for: /usersettings apikey show in Discord.")
        user_key = ask_key("Personal API key", old.get("user_key"))
    addons = ask(r"The AddOns folder (World of Warcraft\_forever_\Interface\AddOns)", old.get("addons") or find_addons())
    if not Path(addons).is_dir():
        raise SyncError(f"There's no folder {addons or '(nothing given)'}.")
    config = {"days_back": 7, "days_ahead": 60, **old, "server": server, "addons": addons,
              "api_key": key, "user_key": user_key or old.get("user_key", "")}
    CONFIG.write_text(json.dumps(config, indent=2), encoding="utf-8")
    print(f"Saved in {CONFIG}. That file holds your API keys: don't share it.")


def load_config():
    try:
        return json.loads(CONFIG.read_text(encoding="utf-8"))
    except FileNotFoundError:
        raise SyncError("Not set up yet. Run: py tools/raidhelper_sync.py setup") from None
    except ValueError:
        raise SyncError(f"{CONFIG} can't be read. Delete it and run setup again.") from None


def main():
    parser = argparse.ArgumentParser(description="Copies your raid-helper.xyz calendar into WoW for Raid Almanac.")
    parser.add_argument("command", nargs="?", choices=["setup", "sync", "event"], default="sync")
    parser.add_argument("link", nargs="?", help="with event: the raid's raid-helper link, or its Discord message link")
    parser.add_argument("--watch", type=float, metavar="MINUTES", help="fetch again every so many minutes (at least 5)")
    args = parser.parse_args()
    try:
        if args.command == "setup":
            setup()
            return 0
        if args.command == "event":
            add_event(args.link or "")
        config, cache = load_config(), {}
        while True:
            try:
                sync(config, cache)
            except (SyncError, OSError) as e:
                if not args.watch:
                    raise SyncError(str(e)) from None
                print(f"{time.strftime('%H:%M')}  {e}")
            if not args.watch:
                return 0
            time.sleep(max(5, args.watch) * 60)
    except SyncError as e:
        print(e, file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        return 0


if __name__ == "__main__":
    sys.exit(main())
