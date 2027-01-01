"""Smoke tests for Raid Almanac. Not part of the release package (see .pkgmeta).

Runs the sync tool against a stand-in for raid-helper on this computer, then the addon's Lua against stubbed WoW APIs:
several simulated guild members, each with their own globals, sharing one guild channel and one clock. Needs Python
with the `lupa` package:

    pip install lupa
    py tests/smoke.py
"""
import contextlib
import copy
import http.server
import io
import json
import os
import sys
import tempfile
import threading
import time
from pathlib import Path

import lupa.lua51 as lupa   # the Lua version WoW runs: catches its limits, like 60 upvalues a function

ROOT = Path(__file__).resolve().parent.parent
os.chdir(ROOT)   # the addon files are read from the repo root
sys.path.insert(0, str(ROOT / "tools"))
import raidhelper_sync as tool   # noqa: E402

failures = 0


def check(name, ok):
    global failures
    print(("ok    " if ok else "FAIL  ") + name)
    failures += not ok


# ------------------------------------------------------------------ the sync tool
SERVER, KEY = "123456789012345678", "test-key"
NOW = int(time.time()) // 86400 * 86400 + 43200   # midday, so "in two hours" is the same day in most time zones


def signup(n, name, cls, spec, role, status="primary"):
    return {"id": n, "name": name, "userId": "99", "className": cls, "specName": spec, "status": status,
            "note": "secret note", "entryTime": NOW - 1000 + n, "_role": role}


EVENTS = [
    {"id": "1001", "title": "Molten <:fire:123> **Core** \U0001F525", "startTime": NOW + 7200, "endTime": NOW + 18000,
     "closeTime": NOW + 3600, "leaderName": "Ann", "description": "Bring pots;\nbe ~early~, 100% ^_^ \"now\" \\ |cffff0000red",
     "signUps": [signup(1, "Ann", "Tank", "Protection", "Tanks"), signup(2, "Bob / Bobadin", "Paladin", "Holy1", "Healers"),
                 signup(3, "Zoë", "Mage", "Frost", "Ranged"), signup(4, "Dee", "Tentative", "Fury", None),
                 signup(5, "Eve", "Rogue", "Combat", "Melee", "queued"), signup(6, "Fay", "Absence", "Arms", None)]},
    {"id": "1002", "title": "Onyxia", "startTime": NOW + 3 * 86400, "endTime": NOW + 3 * 86400 + 3600, "closeTime": 0,
     "leaderName": "Bob", "description": "", "signUps": [signup(i, f"Player{i}", "Hunter", "Marksmanship", "Ranged") for i in range(10, 50)]},
    {"id": "1003", "title": "Zul'Gurub", "startTime": NOW + 3 * 86400 + 7200, "endTime": 0, "closeTime": 0,
     "leaderName": "", "description": "", "signUps": []},
]
# shaped like a real WoW Forever event read on its own: roles in the class field, one role for all damage dealers
LINKED = {"id": "123456789012345001", "serverId": SERVER, "title": "BARROW DEEPS", "startTime": NOW + 86400,
          "endTime": NOW + 90000, "closingTime": NOW + 80000, "leaderName": "Ann", "description": "", "signUps": [
              signup(1, "Lamik\u0e47\u0e47", "Melee", "Enhancement", "Dps"), signup(2, "Moss", "Ranged", "Balance", "Dps"),
              signup(3, "Ann", "Tank", "Protection1", "Tanks"), signup(4, "Vee", "Healer", "Restoration1", "Healers")]}
state = {"events": EVENTS, "single": 0, "headers": None, "broken": False}


class RaidHelper(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        code, body = 200, {}
        if self.path == f"/servers/{SERVER}/events":
            state["headers"] = dict(self.headers)
            page = int(self.headers["Page"])
            if self.headers["Authorization"] != KEY:
                code, body = 401, {"status": "failed", "reason": "no"}
            elif state["broken"]:
                body = {"something": "else"}
            else:   # one event a page, and no roles in the list, as documented
                events = copy.deepcopy(state["events"][page - 1:page])
                for s in (s for e in events for s in e["signUps"]):
                    del s["_role"]
                body = {"pages": len(state["events"]), "currentPage": page, "postedEvents": events}
        elif self.path == "/users/my%2Fkey/events":
            body = [{"id": "1001", "serverId": SERVER, "startTime": NOW + 7200, "signUps": []},
                    {"id": "1002", "serverId": "999999999999999999", "startTime": NOW + 7200, "signUps": []},
                    {"id": "1003", "serverId": SERVER, "startTime": NOW - 90 * 86400, "signUps": []}]
            body = {"postedEvents": body} if state["wrapped"] else body
        elif self.path.startswith("/users/"):
            code = 401
        elif self.path == "/moved":
            code = 302
        else:
            state["single"] += 1
            state["single_auth"] = self.headers["Authorization"]
            e = next((copy.deepcopy(e) for e in state["events"] + [LINKED] if self.path.endswith("/" + e["id"])),
                     {"reason": "unknown event", "status": "failed", "signUps": []})
            e.setdefault("serverId", SERVER)
            for s in e["signUps"]:
                s["roleName"] = s.pop("_role")
            body = e
        self.send_response(code)
        if code == 302:
            self.send_header("Location", "/elsewhere")
        self.end_headers()
        self.wfile.write(json.dumps(body).encode())


web = http.server.ThreadingHTTPServer(("127.0.0.1", 0), RaidHelper)
threading.Thread(target=web.serve_forever, daemon=True).start()
API = f"http://127.0.0.1:{web.server_port}"
os.environ.pop("RAIDHELPER_API_KEY", None)


def run_tool(folder, cache, now, key=KEY):
    config = {"server": SERVER, "api_key": key, "addons": folder}
    with contextlib.redirect_stdout(io.StringIO()):
        tool.sync(config, cache, API, now, pause=0)
    return (Path(folder) / "RaidAlmanac_Data" / "Data.lua").read_text(encoding="utf-8")


def refused(fn):
    try:
        fn()
    except tool.SyncError:
        return True
    return False


with tempfile.TemporaryDirectory() as folder:
    cache = {}
    first = run_tool(folder, cache, NOW)
    check("tool reads every page", all(f'"{e["id"]}"' in first for e in EVENTS))
    check("tool sends the documented filters", state["headers"].get("Includesignups", state["headers"].get("IncludeSignUps")) == "true")
    check("tool sends the key only where it's needed", state["single_auth"] is None)
    check("tool writes the companion addon's .toc", (Path(folder) / "RaidAlmanac_Data/RaidAlmanac_Data.toc").is_file())
    check("tool keeps the key, user ids and notes out of the game", not any(x in first for x in (KEY, '"99"', "secret note")))
    asked = state["single"]
    run_tool(folder, cache, NOW + 1)
    check("tool asks again only for events that changed", asked == 3 and state["single"] == 3)
    state["broken"] = True
    before = (Path(folder) / "RaidAlmanac_Data/Data.lua").read_text(encoding="utf-8")
    check("tool refuses an answer without an event list", refused(lambda: run_tool(folder, cache, NOW + 2)))
    state["broken"] = False
    check("tool reports a refused key", refused(lambda: run_tool(folder, cache, NOW + 2, "wrong")))
    check("a failed run leaves the calendar alone", before == (Path(folder) / "RaidAlmanac_Data/Data.lua").read_text(encoding="utf-8"))
    check("tool doesn't follow redirects with the key", refused(lambda: tool.get_json(API + "/moved", {"Authorization": KEY})))
    # an hour later: one sign-up more, one raid cancelled
    later = copy.deepcopy(EVENTS)
    later[0]["signUps"].append(signup(7, "Gus", "Druid", "Restoration", "Healers"))
    state["events"] = [later[0], later[1]]
    second = run_tool(folder, cache, NOW + 3600)
    # then only a sign-up more again
    later[0]["signUps"].append(signup(8, "Hal", "Warrior", "Fury", "Melee"))
    third = run_tool(folder, cache, NOW + 5400)
    # without a key: raids by their links
    tool.CONFIG = Path(folder) / "config.json"
    tool.find_addons = lambda: folder
    state["single_auth"] = "none asked"
    tool.add_event("https://raid-helper.xyz/event/123456789012345001", API)
    tool.add_event(f"https://discord.com/channels/{SERVER}/223456789012345678/123456789012345001", API)
    config = tool.load_config()
    check("tool remembers a raid by its link, once", config["event_ids"] == ["123456789012345001"] and config["server"] == SERVER)
    with contextlib.redirect_stdout(io.StringIO()):
        config["event_ids"].append("123456789012345999")   # one that's gone
        tool.sync(config, {}, API, NOW + 5500, pause=0)
    partial = (Path(folder) / "RaidAlmanac_Data/Data.lua").read_text(encoding="utf-8")
    check("tool reads raids without a key", '"123456789012345001"' in partial and "partial = true" in partial
          and state["single_auth"] is None)
    check("a single event's closing time is read", f'["close"] = {NOW + 80000}' in partial)
    check("stacked marks are gone from names", '"Lamik"' in partial and '"Zoë"' in first)
    # with a personal key: the raids signed up for, on this server, plus the ones added by link
    for wrapped in (False, True):
        state["wrapped"] = wrapped
        with contextlib.redirect_stdout(io.StringIO()) as said:
            tool.sync({"server": SERVER, "addons": folder, "user_key": "my/key", "event_ids": ["123456789012345001"]}, {}, API, NOW + 5600, pause=0)
        mine = (Path(folder) / "RaidAlmanac_Data/Data.lua").read_text(encoding="utf-8")
        check(f"personal key finds your raids ({'wrapped' if wrapped else 'plain'} list)", '"1001"' in mine and "Zoë" in mine
              and '"123456789012345001"' in mine and '"1002"' not in mine and "partial = true" in mine)
        check("personal key stays out of the game and the messages", "my/key" not in mine + said.getvalue())
    # without any key: what the addon knows, from its saved variables
    game = Path(folder) / "_forever_"
    addons, saved = game / "Interface/AddOns", game / "WTF/Account/ME/SavedVariables"
    addons.mkdir(parents=True), saved.mkdir(parents=True)
    keyless = {"server": SERVER, "addons": str(addons)}
    check("tool without anything to read says so", refused(lambda: tool.sync(keyless, {}, API, NOW, pause=0)))
    text = '\nRaidAlmanacDB = {\n\t["share"] = true,\n\t["follow"] = "%s;123456789012345001,12,123456789012345001",\n}\n'
    (saved / "RaidAlmanac.lua").write_text(text % SERVER, encoding="utf-8")
    with contextlib.redirect_stdout(io.StringIO()):
        tool.sync(keyless, {}, API, NOW, pause=0)
    check("tool reads the raids the addon knows, without a key", '"BARROW DEEPS"' in (addons / "RaidAlmanac_Data/Data.lua").read_text(encoding="utf-8"))
    check("tool leaves the saved variables alone", (saved / "RaidAlmanac.lua").read_text(encoding="utf-8") == text % SERVER)
    (saved / "RaidAlmanac.lua").write_text(text % "999999999999999999", encoding="utf-8")
    check("tool ignores another server's raids", tool.followed(keyless) == [])
    (saved / "RaidAlmanac.lua").write_text(text % SERVER, encoding="utf-8")
    # this computer's clock an hour ahead: the raids get raid-helper's time
    class Ahead:
        sleep = staticmethod(time.sleep)
        strftime = staticmethod(time.strftime)
        time = staticmethod(lambda: time.time() + 3600)
    tool.time = Ahead
    with contextlib.redirect_stdout(io.StringIO()):
        tool.sync(keyless, {}, API, pause=0)
    tool.time = time
    stamp = int((addons / "RaidAlmanac_Data/Data.lua").read_text(encoding="utf-8").split("fetched = ")[1].split(",")[0])
    check("tool goes by raid-helper's clock", abs(stamp - time.time()) < 60)
    check("a refused personal key is reported", refused(lambda: tool.sync(
        {"server": SERVER, "addons": folder, "user_key": "bad"}, {}, API, NOW, pause=0)))
    check("a raid on another server is refused", refused(lambda: (tool.CONFIG.write_text(json.dumps(
        {**config, "server": "999999999999999999"})), tool.add_event("123456789012345001", API))))
web.shutdown()
check("tool finds the server id in a link", tool.server_id("https://raid-helper.xyz/calendar/123456789012345678") == SERVER)

# ------------------------------------------------------------------ the addon
l = lupa.LuaRuntime()
g = l.globals()
g.NOW, g.FIRST, g.SECOND, g.THIRD, g.PARTIAL, g.pycheck = NOW, first, second, third, partial, check
l.execute(r'''
local realprint = print
function check(name, ok) pycheck(name, ok and true or false) end

-- one clock for everybody, and what's waiting on it
local clock, timers = 0, {}
function run(seconds)
  local stop = clock + seconds
  while true do
    local best
    for i, t in ipairs(timers) do if t.at <= stop and (not best or t.at < timers[best].at) then best = i end end
    if not best then break end
    local t = table.remove(timers, best)
    clock = math.max(clock, t.at)
    t.fn()
  end
  clock = stop
end

local function stub()
  return setmetatable({}, { __index = function(t, k)
    if k == "IsShown" then return function(self) return rawget(self, "_shown") ~= false end end
    if k == "GetText" then return function(self) return rawget(self, "_text") or "" end end
    if k == "SetText" then return function(self, v) rawset(self, "_text", tostring(v)) end end
    if k == "GetStringHeight" or k == "GetStringWidth" or k == "GetWidth" then return function() return 12 end end
    return function(self) return self end
  end })
end

local clients = {}
bus = { sent = 0, bytes = 0, longest = 0, kinds = {}, log = {} }

-- a player: their own globals, saved variables and copy of the addon. import is the sync tool's file, if they have one
function Client(name, guild, import, saved)
  local c = { name = name, lines = {}, frames = {}, popups = {}, combat = false, online = true }
  local env = setmetatable({}, { __index = _G })
  c.env = env
  env._G = env
  env.strtrim = function(t) return (t:gsub("^%s+", ""):gsub("%s+$", "")) end
  env.print = function(...) c.lines[#c.lines + 1] = table.concat({ ... }, " ") end
  env.CreateFrame = function(kind, fname)
    local f = stub()
    f.SetScript = function(self, ev, fn) local s = rawget(self, "_s") or {}; rawset(self, "_s", s); s[ev] = fn end
    f.GetScript = function(self, ev) local s = rawget(self, "_s"); return s and s[ev] end
    f.RegisterEvent = function(self, ev) local e = rawget(self, "_ev") or {}; rawset(self, "_ev", e); e[ev] = true end
    f.Show = function(self) rawset(self, "_shown", true) end
    f.Hide = function(self) rawset(self, "_shown", false) end
    f.SetShown = function(self, v) rawset(self, "_shown", v and true or false) end
    f.CreateTexture = function() local t = stub(); t.SetShown = f.SetShown; return t end
    f.CreateFontString = function() return stub() end
    f.GetName = function() return fname end
    f.GetPoint = function() return "CENTER", nil, "CENTER", 0, 0 end
    if fname then env[fname] = f end
    c.frames[#c.frames + 1] = f
    return f
  end
  env.UIParent, env.GameTooltip, env.Minimap = stub(), stub(), stub()
  env.BackdropTemplateMixin, env.UISpecialFrames, env.SlashCmdList = true, {}, {}
  env.RAID_CLASS_COLORS = { MAGE = { r = 0.25, g = 0.78, b = 0.92 } }
  env.GetTime = function() return clock end
  env.time = function(t) if t then return os.time(t) end return NOW + math.floor(clock) end
  env.GetServerTime = function() return NOW + math.floor(clock) end
  env.date = os.date
  env.C_Timer = { After = function(s, fn) timers[#timers + 1] = { at = clock + s, fn = function() if c.online then fn() end end } end }
  env.C_AddOns = { GetAddOnMetadata = function() return c.version or "0.1.0" end }
  env.C_ChatInfo = {
    RegisterAddonMessagePrefix = function() return 0 end,
    InChatMessagingLockdown = function() return false end,
    SendAddonMessage = function(prefix, text, channel)
      -- the game's limit: about ten at once, then one a second
      c.budget = math.min(10, (c.budget or 10) + (clock - (c.last or 0))); c.last = clock
      if c.budget < 1 then return 3 end
      c.budget = c.budget - 1
      bus.sent, bus.bytes, bus.longest = bus.sent + 1, bus.bytes + #text, math.max(bus.longest, #text)
      local kind = text:sub(1, 1)
      bus.kinds[kind] = (bus.kinds[kind] or 0) + 1
      if bus.drop and bus.drop(text) then return 0 end
      for _, o in ipairs(clients) do
        if o.online and o.guild == c.guild then o.fire("CHAT_MSG_ADDON", prefix, text, channel, c.sender or c.name .. "-TestRealm") end
      end
      return 0
    end }
  env.StaticPopup_Show = function(which, arg) c.popups[#c.popups + 1] = which .. ":" .. tostring(arg) end
  env.StaticPopupDialogs = {}
  env.InCombatLockdown = function() return c.combat end
  env.issecretvalue = function() return false end
  env.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
  env.UnitName = function(unit)
    local i = tonumber(tostring(unit):match("^raid(%d+)$"))
    if i then return c.group[i] end
    return name, c.surname
  end
  env.GetRealmName = function() return "Test Realm" end
  env.GetNormalizedRealmName = function() return "TestRealm" end
  env.IsInGuild = function() return c.guild ~= nil end
  env.GetGuildInfo = function() return c.guild, "Member", c.rank or 3 end
  -- the guild list as C_Club gives it: { name, presence, note }
  env.C_Club = {
    GetGuildClubId = function() return c.guild and 1 or nil end,
    GetClubMembers = function() local t = {} for i in ipairs(c.members or {}) do t[i] = i end return t end,
    GetMemberInfo = function(_, i) local m = c.members[i]; return { name = m[1], presence = m[2], isSelf = m[1] == c.guildAs, memberNote = m[3], discordInfo = m[4], classID = m[5], level = 60, guildRankOrder = m[6] } end }
  env.C_CreatureInfo = { GetClassInfo = function(id) return { classFile = ({ [8] = "MAGE", [1] = "WARRIOR" })[id] } end }
  env.GetNumGroupMembers = function() return #(c.group or {}) end
  env.IsInRaid = function() return true end
  env.UnitIsConnected = function() return true end
  env.PlaySound = function() c.sounds = (c.sounds or 0) + 1 end
  env.RaidAlmanacDB = saved
  c.guild = guild
  c.fire = function(event, ...)
    for _, f in ipairs({ unpack(c.frames) }) do
      local s, e = rawget(f, "_s"), rawget(f, "_ev")
      if s and s.OnEvent and e and e[event] then s.OnEvent(f, event, ...) end
    end
  end
  c.saw = function(text) for _, ln in ipairs(c.lines) do if ln:find(text, 1, true) then return true end end return false end
  c.cmd = function(text) env.SlashCmdList["RAIDALMANAC"](text) end
  local function Load(chunk, ...) setfenv(chunk, env); chunk(...) end
  if import then Load(assert(loadstring(import))) end
  c.ns = {}
  -- the game's own globals, to see that none is replaced: that would make the game distrust its own code
  c.before = {}
  for k, v in pairs(env) do c.before[k] = v end
  for line in io.lines("RaidAlmanac.toc") do
    local file = line:gsub("\r", ""):match("^([%w_/\\]+%.lua)%s*$")
    if file then Load(assert(loadfile((file:gsub("\\", "/")))), "RaidAlmanac", c.ns) end
  end
  clients[#clients + 1] = c
  c.fire("ADDON_LOADED", "RaidAlmanac")
  c.fire("PLAYER_LOGIN")
  return c
end
function logout(c) c.online = false; return c.env.RaidAlmanacDB end
local function same(a, b)
  local x, y = a.ns.Current(), b.ns.Current()
  if #x ~= #y or a.ns.db.fetched ~= b.ns.db.fetched then return false end
  for i = 1, #x do if x[i].hash ~= y[i].hash or a.ns.Pack(x[i]) ~= b.ns.Pack(y[i]) then return false end end
  return true
end

---------------------------------------------------------------- importing and reading
local ann = Client("Ann", "Testers", FIRST)
local e = ann.ns.db.events["1001"]
check("import: every event", ann.ns.db.fetched == NOW and #ann.ns.Current() == 3)
check("import: markup and emoji are gone", e.title == "Molten Core")
check("import: awkward text survives", e.desc == 'Bring pots; be ~early~, 100% ^_^ "now" \\ |cffff0000red')
check("import: accents survive", e.signups[3].name == "Zo\195\171")
check("an event packs and unpacks to itself", ann.ns.Pack(ann.ns.Unpack(ann.ns.Pack(e))) == ann.ns.Pack(e))
check("text that isn't an event is refused", ann.ns.Unpack("hello") == nil and ann.ns.Unpack("1~a~x~1~1~a~b~") == nil)
local groups, going = ann.ns.Roster(e)
local names = {}
for _, gr in ipairs(groups) do names[#names + 1] = gr.name end
check("roster: groups in order", table.concat(names, ",") == "Tanks,Healers,Ranged,Tentative,Bench,Absent")
check("roster: only real sign-ups count", going == 3)
check("upcoming is soonest first", ann.ns.Upcoming()[1].id == "1001")
check("login says what's next", ann.saw("Next: Molten Core in 2 hours") and ann.saw("you're signed up"))

---------------------------------------------------------------- sharing needs a yes
run(30)
local asks = ann.env.RaidAlmanacShare
check("asks before sharing your own copy", asks and asks:IsShown() and asks.text:GetText():find("<Testers>", 1, true) and bus.sent == 0)
asks.yes:GetScript("OnClick")(asks.yes)
check("and asks once", not asks:IsShown())
check("the calendar is bound to the guild", ann.ns.db.guild == "Testers")

---------------------------------------------------------------- the guild gets it
local bob, cat = Client("Bobadin", "Testers"), Client("Cat", "Testers")
local eve = Client("Eve", "Others")
run(150)
check("sync: two members with nothing get it all", same(ann, bob) and same(ann, cat))
check("sync: one answer served them both", bus.kinds.W <= 4)
check("sync: no message is over the game's limit", bus.longest <= 255)
check("sync: says who it came from", bob.ns.db.events["1001"].source == "Ann-TestRealm" and bob.saw("Got the guild's raid calendar"))
check("sync: another guild gets nothing", eve.ns.db.server == nil)
check("your name inside a Discord name counts", bob.ns.MyAnswer(bob.ns.db.events["1001"]) == "coming")
check("not signed up is nil", cat.ns.MyAnswer(cat.ns.db.events["1001"]) == nil)
cat.cmd("me Dee")
check("/almanac me", cat.ns.MyAnswer(cat.ns.db.events["1001"]) == "Tentative")

---------------------------------------------------------------- a newer copy
run(3600 - clock)
local saved = logout(ann)
local full = bus.kinds.E
ann = Client("Ann", "Testers", SECOND, saved)
check("newer import: cancelled raid is gone", ann.ns.db.events["1003"] == nil)
check("newer import: an untouched raid counts as read again", ann.ns.db.events["1002"].read == NOW + 3600)
bus.kinds = {}
run(120)
check("update: everyone has the newer copy", same(ann, bob) and same(ann, cat) and bob.ns.db.events["1003"] == nil)
check("update: only the change was sent", bus.kinds.E < full / 2)

---------------------------------------------------------------- a member relays, and lost messages
run(5380 - clock)
cat.lines = {}
check("alerts: one at an hour before, and no other yet", cat.sounds == 1)
for _ = 1, 45 do if cat.sounds == 1 then run(1) end end
check("alerts: half an hour before, on the screen and not in chat", not cat.saw("Molten Core") and cat.sounds == 2
  and cat.env.RaidAlmanacAlert:IsShown() and cat.env.RaidAlmanacAlert.title:GetText() == "Molten Core in 30 minutes")
run(5425 - clock)
saved = logout(ann)
ann = Client("Ann", "Testers", THIRD, saved)
local lost = 0
bus.drop = function(text) if text:sub(1, 1) == "E" and lost < 1 then lost = lost + 1; return true end end
run(200)
bus.drop = nil
check("a lost message is asked for again", lost == 1 and same(ann, bob) and same(ann, cat))
logout(ann)
local dan = Client("Dan", "Testers")
run(200)
check("a member passes on what they were given", same(bob, dan))
bob.combat, cat.combat, dan.combat = true, true, true
local n = bus.sent
bob.cmd("sync"); run(20)
check("nothing is sent in combat", bus.sent == n)
bob.combat, cat.combat, dan.combat = false, false, false
run(20)
check("it's sent afterwards", bus.sent > n)

---------------------------------------------------------------- what isn't accepted
local function Say(text) dan.fire("CHAT_MSG_ADDON", "RaidAlmanac", text, "GUILD", "Mallory-TestRealm") end
local copy = dan.ns.db.fetched
local S = "123456789012345678"
local future, soon = string.format("%d", NOW + 9e6), string.format("%d", copy + 1)
local before = dan.ns.Digest()
Say("I;2;" .. S .. ";ab;1;1;" .. future .. ",0,2000000000,0^")
Say("I;2;" .. S .. ";ac;1;1;0,0,0,0^1001:" .. future .. ":ffffffff")
Say("E;2;" .. S .. ";1001;" .. future .. ";1;1;1001~Fake~1~1~1~a~b~")
check("a copy from the future is refused", dan.ns.Digest() == before)
Say("I;2;999999999999999999;ab;1;1;" .. soon .. ",0,2000000000,0^")
Say("E;2;999999999999999999;1001;" .. soon .. ";1;1;1001~Fake~1~1~1~a~b~")
check("another server's calendar is refused", dan.ns.Digest() == before)
for _, junk in ipairs({ "", "x", "E;2;" .. S .. ";1001", "E;2;" .. S .. ";1001;" .. soon .. ";9;1;x", "E;2;" .. S .. ";1001;" .. soon .. ";1;1;^^^^",
  "E;2;" .. S .. ";1001;" .. soon .. ";1;1;1002~Fake~1~1~1~a~b~", "I;2;" .. S .. ";ab;1;1;^^^", "I;2;" .. S .. ";ab;1;1;1,2,3,4^x:y",
  "W;2;" .. S .. ";1", "H;2;;;", "H;2;" .. S .. ";1;", "A;2;" .. S .. ";0;x", "D;1;" .. S .. ";5;0;1;1;x" }) do Say(junk) end
check("junk is ignored", dan.ns.db.fetched == copy and #dan.ns.Current() == 2)
local other = Client("Alt", "Others", nil, logout(dan))
n = bus.sent
run(60); other.cmd("sync")
check("a character in another guild doesn't share it", bus.sent == n and other.saw("not to your guild"))
bob.cmd("share off"); n = bus.sent; bob.cmd("sync")
check("/almanac share off", bus.sent == n)

---------------------------------------------------------------- reminders (the raid starts at 7200)
-- dan's client is gone; somebody who comes on 20 minutes before gets one alert, not two
run(6000 - clock)
local tardy = Client("Eve", "Testers", THIRD)
run(60)
check("alerts: logging in late gives one", tardy.sounds == 1)
check("alerts: the screen clears", not cat.env.RaidAlmanacAlert:IsShown())
local quiet = Client("Nobody", "Elsewhere", THIRD); quiet.lines = {}
run(60)
check("alerts: nothing for a raid you haven't signed up for", not quiet.sounds and not quiet.env.RaidAlmanacAlert)
run(6600 - clock)
local absent = Client("Fay", "Elsewhere", THIRD); absent.lines = {}
run(60)
check("alerts: nothing for a raid you'll miss", not absent.sounds and #absent.lines == 0)
logout(tardy); logout(quiet); logout(absent)
check("alerts: three in all", cat.sounds == 3)
cat.ns.db.sound, cat.ns.db.alerted = false, {}; cat.ns.CheckReminders()
check("alerts: without the sound", cat.sounds == 3 and cat.env.RaidAlmanacAlert:IsShown())
cat.ns.db.sound = true
cat.cmd("remind 45 10 45"); check("/almanac remind takes any times", table.concat(cat.ns.db.alerts, " ") == "45 10")
cat.ns.SwitchAlert(60, true); cat.ns.SwitchAlert(45, false)
check("alerts: switched one by one", table.concat(cat.ns.db.alerts, " ") == "60 10" and cat.ns.HasAlert(60))
cat.cmd("remind off"); cat.ns.db.alerted = {}; cat.ns.CheckReminders()
check("/almanac remind off", #cat.ns.db.alerts == 0 and cat.sounds == 3)
cat.cmd("remind soon"); check("/almanac remind refuses nonsense", #cat.ns.db.alerts == 0)
cat.cmd("alert")

---------------------------------------------------------------- the window, settings and commands
cat.cmd("show")
local win, month, day = cat.ns.Shown()
check("window opens on the next raid", win:IsShown() and day == os.date("%Y-%m-%d", NOW + 7200) and win.name:GetText() == "Molten Core")
check("window lists the sign-ups", win.rows[1].left:GetText() == "Tanks" and win.rows[2].left:GetText() == "Ann")
do
  local function Is(on, n, r, g) local a, b = cat.ns.CountColor(on, n); return a == r and b == g end
  check("list: counts are green for all, red for none, yellow between", Is(3, 3, 0.4, 0.87) and Is(0, 2, 1, 0.35) and Is(2, 3, 1, 0.96))
  local kept, got = cat.ns.db.events, {}
  cat.ns.db.events = { a = { id = "a", title = "A", desc = "", leader = "", start = NOW + 7200, stop = 0, close = 0, read = 0, hash = "", signups = {
    { name = "Nobody1", class = "Tank", spec = "Arms", role = "Tanks", status = "primary" },
    { name = "Nobody2", class = "Absence", spec = "", role = "", status = "primary" } } } }
  for _, row in ipairs(win.rows) do row.right.SetTextColor = function(_, r) got[row.left:GetText()] = r end end
  cat.ns.Refresh()
  check("list: a group with nobody on is red, but not the absent", got.Tanks == 1 and got.Absent == cat.ns.LABEL[1])
  for _, row in ipairs(win.rows) do row.right.SetTextColor = nil end
  cat.ns.db.events = kept; cat.ns.Refresh()
end
do  -- a name's tooltip
  local tip, row = {}, win.rows[2]
  local kept, can, presence = row.signup, cat.ns.CanPick, cat.ns.Presence
  cat.env.GameTooltip.AddLine = function(_, text) tip[#tip + 1] = text end
  local function Tip(name, character, leader)
    tip, row.signup = {}, { name = name, class = "", spec = "" }
    cat.ns.CanPick = function() return leader end
    cat.ns.Presence = function() return { status = "offline", character = character, how = "the name" } end
    row:GetScript("OnEnter")(row)
    return table.concat(tip, "/")
  end
  check("tooltip: a leader sees the character, and that it can be changed", Tip("GRIMOLD", "Grimold Boom", true) == "GRIMOLD/Offline/Grimold Boom/Click to change character")
  check("tooltip: no hint for others", Tip("GRIMOLD", "Grimold Boom", false) == "GRIMOLD/Offline/Grimold Boom")
  check("tooltip: the same name isn't said twice", Tip("Moss Lantern", "Moss Lantern", false) == "Moss Lantern/Offline")
  row.signup, cat.ns.CanPick, cat.ns.Presence, cat.env.GameTooltip.AddLine = kept, can, presence, nil
end
do  -- the list's layout, with a full raid: 5 groups of 8
  local people = {}
  for i = 1, 40 do people[i] = { name = "P" .. i, class = "Tank", spec = "Arms", role = "Group " .. math.ceil(i / 8), status = "primary" } end
  local kept, bare = cat.ns.db.events, true
  cat.ns.db.events = { full = { id = "full", title = "Full", desc = "Full ", leader = "", start = NOW + 7200, stop = 0, close = 0, read = 0, hash = "", signups = people } }
  local ys, height, saw, apart = {}, 0, {}, true
  for i, row in ipairs(win.rows) do
    row.SetPoint = function(_, _, _, y) ys[i] = -y end
  end
  win.list.SetHeight = function(_, h) height = h end
  local wheel = win.list:GetScript("OnMouseWheel")
  for step = 0, 20 do
    if step > 0 then wheel(win.list, -1) else cat.ns.Refresh() end
    for i, row in ipairs(win.rows) do
      if row:IsShown() then
        saw[row.left:GetText()] = true
        apart = apart and ys[i] + 17 <= height and (i == 1 or ys[i] - ys[i - 1] == (row.signup and 17 or 26))
      end
    end
  end
  local all = true
  for i = 1, 40 do all = all and saw["P" .. i] end
  check("list: groups stand apart, and nothing runs past the end", apart and height > 300)
  check("list: scrolling reaches everybody, and stops there", all and win.more:GetText() == "" and win.rows[15]:IsShown())
  check("list: a description that's only the title isn't shown", win.desc:GetText() == "")
  for _, row in ipairs(win.rows) do row.SetPoint = nil end
  win.list.SetHeight = nil
  cat.ns.db.events = kept; wheel(win.list, 1); for _ = 1, 20 do wheel(win.list, 1) end
end
check("specs lose raid-helper's numbers", (function() for _, r in ipairs(win.rows) do if r.right:GetText() == "Holy" then return true end end end)())
-- every month for two years, both week starts: the first of the month is under its weekday
local good = true
for _, monday in ipairs({ false, true }) do
  cat.ns.db.monday = monday
  month.year, month.month = 2026, 1
  for m = 0, 23 do
    month.year, month.month = 2026 + math.floor(m / 12), m % 12 + 1
    cat.ns.Refresh()
    local want = os.date("*t", os.time({ year = month.year, month = month.month, day = 1, hour = 12 }))
    local col = (want.wday - (monday and 2 or 1)) % 7 + 1
    local seen = {}
    for i, cell in ipairs(win.cells) do good = good and not seen[cell.key]; seen[cell.key] = true end
    good = good and win.cells[col].key == string.format("%04d-%02d-01", month.year, month.month)
  end
end
check("the month grid is right for two years", good)
for _, cell in ipairs(win.cells) do cell:GetScript("OnEnter")(cell); cell:GetScript("OnClick")(cell) end
check("an empty day says so", win.name:GetText():find("No raid", 1, true))
cat.cmd("config"); cat.cmd("config")
for _, w in ipairs({ "next", "remind 45", "chat", "chat", "sound", "monday", "lock", "minimap", "debug", "guild", "help" }) do cat.cmd(w) end
check("/almanac remind", cat.ns.HasAlert(45))
check("help prints", cat.saw("/almanac [show"))
saved = logout(cat)
cat = Client("Cat", "Testers", PARTIAL, saved)
local barrow = cat.ns.db.events["123456789012345001"]
check("a raid read by its link joins the calendar", barrow and cat.ns.db.events["1001"] and cat.ns.db.events["1002"])
names = {}
for _, gr in ipairs((cat.ns.Roster(barrow))) do names[#names + 1] = gr.name end
check("damage dealers are split into melee and ranged", table.concat(names, ",") == "Tanks,Healers,Melee,Ranged")
---------------------------------------------------------------- who's online
cat.rank = 0   -- the guild master
local function On(name) local p = cat.ns.Presence({ name = name }); return p.status, p.character end
cat.members = { { "Torva-TestRealm", 1 }, { "Isa", 3 }, { "Bankalt", 4, "Grimold alt" }, { "Grimoldner", 1 }, { "Orlin", 2 },
  { "Mosslantern", 1 }, { "Tankard", 1, "broken shieldwall" }, { "Zug", 1, "", { globalName = "Fiddler" } }, { "Main", 1 } }
cat.group = { "Vessa" }
cat.fire("GUILD_ROSTER_UPDATE", true)
check("online: a word of the Discord name", On("Torva (tor)") == "online")
check("online: offline is offline", On("Isa") == "offline")
check("online: an alt by its guild note", On("GRIMOLD") == "online" and select(2, On("GRIMOLD")) == "Bankalt")
check("online: the phone app isn't in the game", On("Orlin") == "offline")
check("online: a name with a space", select(2, On("Moss Lantern")) == "Mosslantern")
check("online: part of a word isn't a match", On("Broken Shield") == "unknown" and On("Bar") == "unknown")
check("online: the game's own Discord name", select(2, On("Fiddler")) == "Zug")
check("online: somebody in your group from outside the guild", On("Vessa") == "group")
check("online: you are", On("Cat") == "online")
cat.cmd("link Drovak = Main")
check("online: linked by hand", On("Drovak") == "online" and On("drovak") == "online")
cat.cmd("link Drovak ="); check("online: and undone", On("Drovak") == "unknown")
cat.env.C_ChatInfo.InChatMessagingLockdown = function() return true end
cat.members = {}
cat.fire("CLUB_MEMBER_PRESENCE_UPDATED")
check("online: the last list is kept while the game hides it", On("Torva") == "online")
cat.env.C_ChatInfo.InChatMessagingLockdown = function() return false end
cat.members = { { "Lamik", 1 }, { "Moss", 1 }, { "Ann", 3 } }; cat.group = nil
cat.ns.AskRoster()
check("online: counted for a raid", cat.ns.CountOnline(barrow) == 2)
cat.cmd("show"); win = cat.ns.Shown()
local dots = 0
for _, r in ipairs(win.rows) do
  if rawget(r.dot, "_shown") then dots = dots + 1 end
  r:GetScript("OnEnter")(r); r:GetScript("OnClick")(r)
end
check("online: dots in the window, and names can be clicked", dots > 0 and cat.ns.PickerShown():IsShown())
-- a Discord name that's nothing like the character: mudpie, signed up as a Fire mage
cat.members = { { "Aaron", 1, "", nil, 1 }, { "Zappy", 3, "", nil, 8 }, { "Frostina", 1, "my brother", nil, 8 }, { "Cat", 1, "", nil, 1 } }
for i = 1, 40 do cat.members[#cat.members + 1] = { "Filler" .. string.char(64 + i % 26 + 1) .. i, 3, "", nil, 1 } end
cat.ns.AskRoster()
local mudpie = { name = "mudpie", class = "Tentative", spec = "Fire", role = "", status = "primary" }
check("picker: unknown before", cat.ns.Presence(mudpie).status == "unknown")
cat.ns.OpenPicker(mudpie)
local pick, list = cat.ns.PickerShown()
check("picker: their class first, online before offline", list[1].name == "Frostina" and list[2].name == "Zappy" and list[3].name == "Aaron")
check("picker: the whole guild is there", #list == 44)
local function Search(text) pick.search:SetText(text); pick.search:GetScript("OnTextChanged")(pick.search); list = select(2, cat.ns.PickerShown()) end
Search("BROTHER"); check("picker: finds by guild note", list[1].name == "Frostina")
Search("zap"); check("picker: finds by name", list[1].name == "Zappy" and list[2].typed)
pick.search:GetScript("OnEnterPressed")(pick.search)
check("picker: Enter takes the only one found", cat.ns.Presence(mudpie).character == "Zappy")
cat.ns.Link("mudpie", nil); cat.ns.OpenPicker(mudpie)
Search("Stranger"); check("picker: somebody outside the guild", #list == 1 and list[1].typed)
Search("frostina"); pick.rows[1]:GetScript("OnClick")(pick.rows[1])
check("picker: a click matches them", cat.ns.Presence(mudpie).status == "online" and cat.ns.Presence(mudpie).character == "Frostina" and not pick:IsShown())
cat.ns.OpenPicker(mudpie); pick.clear:GetScript("OnClick")(pick.clear)
check("picker: and it can be undone", cat.ns.Presence(mudpie).status == "unknown")
cat.members = {}; cat.ns.AskRoster(); cat.ns.OpenPicker(mudpie)
cat.lines = {}; cat.cmd("online")
check("/almanac online", cat.saw("Molten Core") or cat.saw("BARROW DEEPS"))
cat.env.RaidAlmanacMinimapButton:GetScript("OnEnter")(cat.env.RaidAlmanacMinimapButton)
---------------------------------------------------------------- shared matches: leaders for anybody, players for themselves
local roster = { { "Boss-TestRealm", 1, "", nil, 1, 1 }, { "Officer-TestRealm", 1, "", nil, 1, 2 }, { "Tebby-TestRealm", 1, "", nil, 8, 4 },
  { "Tebalt-TestRealm", 3, "", nil, 1, 4 }, { "Grunt-TestRealm", 1, "", nil, 1, 4 }, { "Late-TestRealm", 1, "", nil, 1, 4 },
  { "Officer-OtherRealm", 1, "", nil, 1, 4 } }
local function Member(name, rank, saved) local c = Client(name, "Rankers", nil, saved); c.members, c.rank = roster, rank - 1; return c end
local function Is(c, name) return (c.ns.MatchFor(name)) end
local boss, officer, tebby, grunt = Member("Boss", 1), Member("Officer", 2), Member("Tebby", 4), Member("Grunt", 4)
run(60)
check("matches: ranks decide who's a leader", boss.ns.IsLeader() and officer.ns.IsLeader() and not grunt.ns.IsLeader())
grunt.cmd("link mudpie = Tebby"); run(10)
check("matches: a member can't match somebody else", Is(grunt, "mudpie") == nil and Is(boss, "mudpie") == nil and grunt.saw("Only leaders"))
tebby.cmd("me mudpie"); run(10)
check("matches: a player's own word reaches everybody", Is(grunt, "Mudpie") == "Tebby" and Is(boss, "mudpie") == "Tebby")
check("matches: and shows them online", grunt.ns.Presence(mudpie).status == "online")
grunt.cmd("me mudpie"); run(10)
check("matches: the newest claim counts until a leader speaks", Is(boss, "mudpie") == "Grunt")
officer.cmd("link mudpie = Tebby"); run(10)
check("matches: a leader's word goes first", Is(grunt, "mudpie") == "Tebby" and Is(boss, "mudpie") == "Tebby" and select(3, boss.ns.MatchFor("mudpie")) == "L")
grunt.lines = {}; grunt.cmd("me mudpie"); run(10)
check("matches: a player can't undo it", Is(boss, "mudpie") == "Tebby" and grunt.saw("A leader has matched"))
officer.cmd("link mudpie ="); run(10)
check("matches: a leader can clear it for everybody", Is(boss, "mudpie") == nil and Is(grunt, "mudpie") == nil)
officer.cmd("link mudpie = Tebby"); officer.cmd("link Drovak = Boss"); run(10)

local function Forge(who, text) for _, c in ipairs({ boss, officer, tebby }) do c.fire("CHAT_MSG_ADDON", "RaidAlmanac", text, "GUILD", who) end end
local at = tostring(NOW + 20000)
Forge("Grunt-TestRealm", "N;2;0;0;L," .. at .. ",Boss,mudpie,Grunt")
check("forged: a member speaking as a leader", Is(boss, "mudpie") == "Tebby")
Forge("Grunt-TestRealm", "N;2;0;0;S," .. at .. ",Tebby,drovak,Tebby")
Forge("Grunt-TestRealm", "N;2;0;0;S," .. at .. ",Grunt,isa,Tebby")
check("forged: a member speaking for another", boss.ns.db.matches.isa == nil and not boss.ns.db.matches.drovak.S)
Forge("Officer-OtherRealm", "N;2;0;0;L," .. at .. ",Officer,mudpie,Grunt")
check("forged: a namesake of a leader from another realm", Is(boss, "mudpie") == "Tebby")
Forge("Grunt-TestRealm", "G;2;0;0;" .. at .. ";10")
check("forged: a member making everybody a leader", boss.ns.LeaderRanks() == 2)
Forge("Stranger-TestRealm", "N;2;0;0;L," .. at .. ",Boss,mudpie,Grunt"); run(5)
check("forged: somebody who isn't in the guild list", Is(boss, "mudpie") == "Tebby")
Forge("Officer-TestRealm", "N;2;0;0;L," .. (NOW + 9e6) .. ",Officer,mudpie,Grunt")
check("forged: from the future", Is(boss, "mudpie") == "Tebby")
Forge("Officer-TestRealm", "N;2;0;0;"); Forge("Officer-TestRealm", "N;2;0;0;L,x^,,,,^^"); Forge("Officer-TestRealm", "G;2;0;0;x")
for i = 1, 20 do grunt.cmd("me name" .. i) end
run(60)
local n = 0
for _, m in pairs(boss.ns.db.matches) do if m.S and m.S.by == "Grunt" then n = n + 1 end end
check("matches: one player can't fill the list", n <= 5)

for i = 1, 30 do officer.ns.Link("Somebody " .. i, "Char" .. i) end
run(60)
local late = Member("Late", 4)
run(90)
check("matches: somebody who logs in later gets them", Is(late, "mudpie") == "Tebby" and Is(late, "somebody 30") == "Char30")
check("matches: no message is over the game's limit", bus.longest <= 255)
logout(late); bus.kinds = {}
late = Member("Late", 4, late.env.RaidAlmanacDB); run(90)
check("matches: not sent again to who has them", (bus.kinds.N or 0) == 0)
officer.cmd("leaders 4"); check("leaders: only the guild master changes it", officer.ns.LeaderRanks() == 2 and officer.saw("Only the guild master"))
boss.cmd("leaders 1"); run(10)
check("leaders: and everybody follows", not officer.ns.IsLeader() and grunt.ns.LeaderRanks() == 1)
officer.cmd("link isa = Boss"); check("leaders: who no longer is one can't match", Is(officer, "isa") == nil)
boss.cmd("leaders 2"); run(10)
-- testing: anybody can match anybody, for their own eyes
n = bus.sent
grunt.cmd("testing"); grunt.cmd("link Fiddler = Tebalt"); grunt.cmd("link mudpie = Boss")
grunt.ns.OpenPicker(mudpie); local _, everyone = grunt.ns.PickerShown()
check("testing: a member can match others, over a leader's word", Is(grunt, "fiddler") == "Tebalt" and Is(grunt, "mudpie") == "Boss" and #everyone > 1)
run(30)
check("testing: nothing is sent", bus.sent == n and Is(boss, "fiddler") == nil and Is(boss, "mudpie") == "Tebby")
grunt.ns.Link("mudpie", nil)
check("testing: taking it away brings the shared one back", Is(grunt, "mudpie") == "Tebby")
bus.kinds = {}
grunt = Member("Grunt", 4, logout(grunt)); run(90)
check("testing: kept over a login, and still not sent", Is(grunt, "fiddler") == "Tebalt" and Is(boss, "fiddler") == nil)
grunt.cmd("testing"); check("testing: hidden when off", Is(grunt, "fiddler") == nil)
grunt.cmd("link Fiddler = Boss"); check("testing: and the rule is back", Is(grunt, "fiddler") == nil)
-- the picker, for somebody who isn't a leader
grunt.ns.OpenPicker(mudpie); local _, own = grunt.ns.PickerShown()
check("picker: a member only sees themselves", #own == 1 and own[1].name == "Grunt")
local small = grunt.ns.PickerShown()
grunt.ns.OpenPicker({ name = "Halfmoon", class = "Healer", spec = "Holy", role = "Healers", status = "primary" })
small.others:GetScript("OnClick")(small.others); _, own = grunt.ns.PickerShown()
check("picker: one click shows a member the whole guild", grunt.ns.db.testing and #own > 1 and not small.others:IsShown())
small.rows[1]:GetScript("OnClick")(small.rows[1])
check("picker: and picks for them alone", Is(grunt, "Halfmoon") and Is(boss, "Halfmoon") == nil)
grunt.cmd("testing")
-- a player's word follows them to the character they're on
boss.cmd("link mudpie ="); run(10); tebby.cmd("me mudpie"); run(10)
local alt = Member("Tebalt", 4, logout(tebby)); run(60)
check("matches: your word follows you to your alt", Is(boss, "mudpie") == "Tebalt")
---------------------------------------------------------------- Forever's names: a first name and a surname
local people = { { "Torva Stone", 1, "", nil, 1, 4 }, { "Moss Lantern", 1, "", nil, 11, 4 }, { "Broken Shield", 1, "Leather/Engineer", nil, 11, 4 },
  { "Im L\195\160mik", 1, "", nil, 11, 4 }, { "Stormhorn Plainsrun", 1, "Herb/Alc", nil, 11, 4 }, { "Druid Finn", 3, "Mage Finn Alt", nil, 11, 4 },
  { "Sugar Petals", 1, "", nil, 11, 4 }, { "Piip Greymane", 3, "Pip", nil, 11, 4 }, { "Bram Oxley", 1, "", nil, 1, 4 },
  { "Quiet Candle", 1, "Grimold ALT", nil, 5, 4 }, { "Grimold Boom", 3, "", nil, 1, 1 }, { "Dan Mage", 1, "", nil, 8, 4 }, { "Dan Hunter", 3, "", nil, 3, 4 },
  { "Torva Other", 1, "", nil, 1, 4 } }
local function Named(first, last, sender, rank)
  local c = Client(first, "Surnames")
  c.surname, c.guildAs, c.sender, c.rank, c.members = last, first .. " " .. last, sender, rank - 1, people
  c.env.RegionalUniqueNamesEnabled = function() return true end
  c.env.C_CreatureInfo.GetClassInfo = function(id) return { classFile = ({ "WARRIOR", nil, "HUNTER", nil, "PRIEST", nil, nil, "MAGE", nil, nil, "DRUID" })[id] } end
  return c
end
local torva = Named("Torva", "Stone", "Torva Stone", 4)
local grimold = Named("Grimold", "Boom", "Grimold-Boom", 1)
local moss = Named("Moss", "Lantern", "Moss-TestRealm", 4)
run(60)
local function Who(name, spec) local p = torva.ns.Presence({ name = name, class = "Ranged", spec = spec or "Fire" }); return p.character, p.status end
check("names: exactly the same", Who("Moss Lantern") == "Moss Lantern" and Who("Broken Shield") == "Broken Shield")
check("names: a first name", Who("Stormhorn") == "Stormhorn Plainsrun" and Who("Bram") == "Bram Oxley")
check("names: a surname, whatever the accents", Who("Lamik") == "Im L\195\160mik")
check("names: main or alt, whichever is on", Who("GRIMOLD") == "Quiet Candle" and select(2, Who("GRIMOLD")) == "online")
check("names: an alt by a note of two words", Who("Mage Finn") == "Druid Finn")
check("names: the first name of a longer one", Who("piip mindburner") == "Piip Greymane")
check("names: the same surname isn't a match", Who("Water Petals") == nil)
check("names: two of a first name, told apart by class", Who("Dan Someone", "Beastmastery") == "Dan Hunter" and Who("Dan") == "Dan Mage" and Who("Dan", "Holy") == nil)
torva.ns.db.events = { ["5"] = { id = "5", title = "Deeps", start = NOW + math.floor(clock) + 7200, stop = 0, close = 0, leader = "", desc = "", read = 0, hash = "",
  signups = { { name = "GRIMOLD", class = "Tank", spec = "Protection", role = "Tanks", status = "primary" }, { name = "Torva (tor)", class = "Tank", spec = "Protection1", role = "Tanks", status = "primary" } } } }
check("names: you're found by your first name", torva.ns.MyAnswer(torva.ns.db.events["5"]) == "coming")
torva.cmd("testing"); torva.cmd("link Torva (tor) = Torva Stone")
check("names: and by your whole one, picked from the list", torva.ns.MyAnswer(torva.ns.db.events["5"]) == "coming")
check("names: picking yourself is your own word, not a test", select(3, torva.ns.MatchFor("Torva (tor)")) == "S")
check("names: you're in the list once", (function() local n = 0 for _, m in ipairs(torva.ns.Members()) do if m.name:find("^Torva") then n = n + 1 end end return n end)() == 2)
torva.cmd("testing"); torva.ns.OpenPicker({ name = "x", class = "", spec = "" })
check("names: the picker knows which is you", #select(2, torva.ns.PickerShown()) == 1 and select(2, torva.ns.PickerShown())[1].name == "Torva Stone")
run(10)
check("names: your word reaches the others, with the surname", Is(grimold, "Torva (tor)") == "Torva Stone")
grimold.cmd("link Isa = Bram Oxley"); run(10)
check("names: a leader known by \"First-Surname\"", Is(torva, "isa") == "Bram Oxley" and Is(moss, "isa") == "Bram Oxley")
torva.ns.db.events = {}
moss.cmd("me mossie"); run(10)
check("names: a sender with only a first name, when it's the only one", Is(grimold, "mossie") == "Moss Lantern")
grimold.fire("CHAT_MSG_ADDON", "RaidAlmanac", "N;2;0;0;S," .. (NOW + 9000) .. ",Torva,isa2,Torva", "GUILD", "Torva-TestRealm")
check("names: but not when two have it", grimold.ns.db.matches.isa2 == nil)
-- and a calendar still gets across, whatever way the game writes the senders
for _, c in ipairs({ torva, grimold, moss }) do c.ns.db.server = nil; c.ns.db.events = {}; c.ns.db.fetched = 0; c.ns.db.guild = nil end
local giver = Client("Druid", "Surnames", THIRD); giver.surname, giver.guildAs, giver.sender, giver.members = "Finn", "Druid Finn", "Druid-Finn", people
giver.env.RegionalUniqueNamesEnabled = function() return true end
giver.ns.db.guild = "Surnames"
run(150)
check("names: the calendar reaches everybody", same(giver, torva) and same(giver, grimold) and same(giver, moss))
-- what early versions saved for the guild, with a realm or just the dash
for _, was in ipairs({ "RED LANTERN-", "RED LANTERN-Some Realm", "RED LANTERN" }) do
  local club = Client("Clubber", "RED LANTERN", nil, { guild = was, server = "1", matches = { x = { L = { c = "Y", t = 1, by = "Z" } } } })
  club.cmd("guild")
  check("guild: saved as \"" .. was .. "\"", club.saw("shared with <RED LANTERN>.") and Is(club, "x") == "Y")
  logout(club)
end
---------------------------------------------------------------- newest wins, raid by raid
local SERVER = "123456789012345678"
local T0 = NOW + math.floor(clock)
-- what the sync tool would have written: raids = { [id] = title }
local function File(at, raids, whole)
  local out = {}
  for id, title in pairs(raids) do
    out[#out + 1] = string.format('{ ["id"] = "%s", ["title"] = "%s", ["start"] = %d, ["stop"] = 0, ["close"] = 0, ["leader"] = "", ["desc"] = "", ["signups"] = {} }', id, title, T0 + 5 * 86400)
  end
  return string.format('RaidAlmanacImport = { format = 1, server = "%s", fetched = %d, from = %d, to = %d, partial = %s, events = { %s } }',
    SERVER, at, T0 - 7 * 86400, T0 + 60 * 86400, tostring(not whole), table.concat(out, ","))
end
local function Has(c, id) local x = c.ns.db.events[id]; return x and x.title end
local function Bound(guild) return { guild = guild, server = SERVER, chat = true } end

-- two members without the server's key, each reading other raids: the later reader must not undo the other's
local pat = Client("Pat", "Pair", File(T0 - 100, { ["2001"] = "One new", ["2002"] = "Two" }), Bound("Pair"))
local quinn = Client("Quinn", "Pair", File(T0 - 50, { ["2003"] = "Three" }), Bound("Pair"))
quinn.ns.Put({ id = "2001", title = "One old", start = T0 + 5 * 86400, stop = 0, close = 0, leader = "", desc = "", signups = {} }, T0 - 5000)
run(150)
check("raids: both keep every raid, each in its newest copy", same(pat, quinn) and #pat.ns.Current() == 3 and Has(quinn, "2001") == "One new")
-- an old file of your own doesn't undo what the guild knows
quinn = Client("Quinn", "Pair", File(T0 - 9000, { ["2001"] = "One ancient" }, true), logout(quinn))
check("raids: an old file changes nothing", Has(quinn, "2001") == "One new" and #quinn.ns.Current() == 3)
-- the whole list, read later: what isn't in it was cancelled
local rae = Client("Rae", "Pair", File(T0 + 10, { ["2001"] = "One newest", ["2003"] = "Three" }, true), Bound("Pair"))
run(200)
check("raids: a cancelled one goes for everybody", same(rae, pat) and same(rae, quinn) and Has(pat, "2002") == nil and Has(pat, "2001") == "One newest")
pat = Client("Pat", "Pair", File(T0 - 100, { ["2002"] = "Two" }), logout(pat))
check("raids: and an older file doesn't bring it back", Has(pat, "2002") == nil)
bus.kinds = {}
run(4000)
check("raids: once everybody agrees it's quiet", (bus.kinds.I or 0) == 0 and (bus.kinds.E or 0) == 0 and (bus.kinds.H or 0) <= 30)   -- hellos of every guild here
logout(pat); logout(quinn); logout(rae)

-- an old copy of a cancelled raid, arriving while the whole list is still coming in
local uma = Client("Uma", "Race", nil, Bound("Race"))
local function Tell(text) uma.fire("CHAT_MSG_ADDON", "RaidAlmanac", text, "GUILD", "Vic-TestRealm") end
local function Raid(id) return id .. "~Raid~" .. (T0 + 5 * 86400) .. "~0~0~~~" end
Tell(string.format("I;2;%s;ab;1;1;%d,%d,%d,%d^2009:%d:%s", SERVER, T0 - 10, T0 - 86400, T0 + 60 * 86400, T0 - 86400, T0 - 10, uma.ns.Hash(Raid("2009"))))
Tell("E;2;" .. SERVER .. ";2008;" .. (T0 - 500) .. ";1;1;" .. Raid("2008"))
Tell("E;2;" .. SERVER .. ";2009;" .. (T0 - 10) .. ";1;1;" .. Raid("2009"))
check("raids: a cancelled one can't slip in while catching up", Has(uma, "2009") and not Has(uma, "2008") and uma.ns.db.full.at == T0 - 10)
logout(uma)

-- made-up guilds, with a third of the messages between them lost at first
math.randomseed(7)
local bad, longest = 0, 0
for trial = 1, 12 do
  T0 = NOW + math.floor(clock)
  local guild, team, best, whole = "Made up " .. trial, {}, {}, { at = 0, raids = {} }
  for m = 1, 5 do
    local at, raids, all = T0 - math.random(1, 5000), {}, math.random(4) == 1
    for id = 3001, 3008 do
      if math.random(2) == 1 then
        raids[tostring(id)] = "Raid read by " .. m
        if not best[tostring(id)] or at > best[tostring(id)].at then best[tostring(id)] = { at = at, title = "Raid read by " .. m } end
      end
    end
    if all and at > whole.at then whole = { at = at, raids = raids } end
    team[m] = Client("M" .. m, guild, File(at, raids, all), Bound(guild))
  end
  bus.drop = function() return math.random(3) == 1 end
  run(120)
  bus.drop = nil
  run(5400)
  for _, c in ipairs(team) do
    for id = 3001, 3008 do
      local b = best[tostring(id)]
      if b and b.at < whole.at and not whole.raids[tostring(id)] then b = nil end
      if Has(c, tostring(id)) ~= (b and b.title) then bad = bad + 1 end
    end
    if c.ns.Digest() ~= team[1].ns.Digest() then bad = bad + 1 end
  end
  for _, c in ipairs(team) do logout(c) end
end
check("raids: twelve made-up guilds all end up on the newest", bad == 0)
check("raids: no message is over the game's limit", bus.longest <= 255)

---------------------------------------------------------------- versions
T0 = NOW + math.floor(clock)
local old = Client("Olga", "Versions", File(T0, { ["2001"] = "One" }), Bound("Versions"))
local new = Client("Nils", "Versions", nil, Bound("Versions")); new.version = "0.10.0"
run(150)
check("versions: whoever is behind is told, once", old.saw("Nils-TestRealm has version 0.10.0. Yours is 0.1.0.") and not new.saw("has version"))
old.lines = {}; old.cmd("debug"); check("versions: in /almanac debug", old.saw("0.10.0 is out"))
old.cmd("show"); check("versions: on the calendar", old.ns.Shown().update:GetText() == "Version 0.10.0 is out")
old.lines = {}
old.fire("CHAT_MSG_ADDON", "RaidAlmanac", "H;3;" .. SERVER .. ";0.11.0;ab;whatever", "GUILD", "Later-TestRealm")
check("versions: a new protocol asks to update", old.saw("too old to share"))
old.lines = {}
for _, v in ipairs({ "99999.0.0", "1", "0.0.9", "x" }) do old.fire("CHAT_MSG_ADDON", "RaidAlmanac", "H;2;" .. SERVER .. ";" .. v .. ";ab", "GUILD", "Odd-TestRealm") end
check("versions: odd ones are ignored", #old.lines == 0)

---------------------------------------------------------------- how old it is
local function AgeLine(ago, start)
  local x = old.ns.db.events["2001"]
  x.start, x.read = NOW + math.floor(clock) + start, NOW + math.floor(clock) - ago
  old.ns.ToggleWindow(true)
  return old.ns.Shown().age:GetText()
end
check("age: old for a raid tonight, with what to do", AgeLine(4 * 3600, 3600):find("4 hours ago, by your sync tool. Run the tool, then Reload.", 1, true))
check("age: fine for one next week", not AgeLine(4 * 3600, 7 * 86400):find("Run the tool"))
logout(old); logout(new)

---------------------------------------------------------------- raids by their link
local LINK = "https://raid-helper.xyz/event/1234567890123456789"
local ida, ivo = Client("Ida", "Links"), Client("Ivo", "Links")
run(30)
ida.cmd("add https://raid-helper.xyz/calendar/123456789012345678"); check("links: a calendar isn't a raid", ida.saw("isn't a raid's link"))
ida.cmd("add " .. LINK); run(5)
check("links: the id reaches the guild", ivo.ns.db.toRead["1234567890123456789"] and ida.saw("Added."))
logout(ida)
local tess = Client("Tess", "Links"); run(100)
check("links: and members who log in later", tess.ns.db.toRead["1234567890123456789"])
tess.fire("PLAYER_LOGOUT")
check("links: saved for the tool", tess.ns.db.follow == "0;1234567890123456789")
FOLLOW = tess.ns.db.follow
tess = Client("Tess", "Links", File(NOW + math.floor(clock), { ["1234567890123456789"] = "By link" }), logout(tess))
run(1); tess.cmd("guild"); run(150)
check("links: once read, everybody has the raid and nobody waits for it", Has(ivo, "1234567890123456789") == "By link" and (function()
  ivo.ns.SaveFollow(); return ivo.ns.db.toRead["1234567890123456789"] == nil and ivo.ns.db.follow == SERVER .. ";1234567890123456789" end)())
local many = {}
for i = 1, 90 do many[i] = string.format("%d", 100000000 + i) .. "000000000" end
ivo.ns.ReceiveLinks(table.concat(many, ","))
local count = 0; for _ in pairs(ivo.ns.db.toRead) do count = count + 1 end
check("links: rubbish can't fill the list", count == 30)
ivo.cmd("add"); local box = ivo.env.RaidAlmanacAdd.box
box:SetText("nothing"); box:GetScript("OnEnterPressed")(box)
check("links: the window says what's wrong", ivo.env.RaidAlmanacAdd.say:GetText():find("isn't a raid's link", 1, true))
logout(ivo); logout(tess)

---------------------------------------------------------------- the one with the tool is told to reload
local RAID = "1234567890123456780"
local function Alerted(c, text) local b = c.env.RaidAlmanacAlert; return b and b:IsShown() and b.title:GetText() == text end
local NEW, READY = "A guild member added a raid", "A raid is waiting to be loaded"
local base = File(NOW + math.floor(clock), { ["2001"] = "One" })
local abe, bea, cid = Client("Abe", "Relay", base, Bound("Relay")), Client("Bea", "Relay"), Client("Cid", "Relay")
run(150)
local kept = logout(abe)
cid.cmd("add https://raid-helper.xyz/event/" .. RAID); run(3600); logout(cid); run(600)
check("reload: no word of it to those without the tool", not bea.saw("/reload") and not cid.saw("/reload"))
abe = Client("Abe", "Relay", base, kept); abe.env.IsInInstance = function() return true, "raid" end
run(300)
check("reload: not in a raid", abe.ns.db.toRead[RAID] and not abe.saw(NEW))
abe.env.IsInInstance = nil; abe.combat = true; run(60)
check("reload: not in a fight", not abe.saw(NEW))
abe.combat = false; run(21)
check("reload: told once a member's raid came in, by one who relayed it", Alerted(abe, NEW) and abe.saw("Type /reload so your sync tool can read it"))
abe.lines = {}; run(3000)
check("reload: and only once", not abe.saw(NEW) and not abe.saw(READY))
abe.fire("PLAYER_LOGOUT")
check("reload: the tool can see the id then", abe.ns.db.follow:find(RAID, 1, true))
abe = Client("Abe", "Relay", base, logout(abe)); run(600)
check("reload: the tool gets its ten minutes", not abe.saw(READY) and not abe.saw(NEW))
run(81)
check("reload: then a second reminder", abe.saw(READY))
abe = Client("Abe", "Relay", base, logout(abe)); run(1500)
check("reload: which isn't repeated when the tool isn't running", not abe.saw(READY) and not abe.saw(NEW))
abe = Client("Abe", "Relay", File(NOW + math.floor(clock), { ["2001"] = "One", [RAID] = "Relayed" }), logout(abe)); run(1500)
check("reload: the raid reaches the member who passed it on", Has(bea, RAID) == "Relayed")
check("reload: nothing more to say", not abe.saw(READY) and not abe.saw(NEW) and next(abe.ns.db.nudged) == nil)
abe.cmd("add https://raid-helper.xyz/event/1234567890123456781"); run(60)
check("reload: adding one yourself says it right away, not twice", abe.saw("Added. Type /reload") and not abe.saw(NEW))

---------------------------------------------------------------- who has been heard from
abe.lines = {}; abe.cmd("heard")
check("heard: who, when and their version", abe.saw("Heard from 2 guild members:") and abe.saw("Cid-TestRealm: ") and abe.saw("Bea-TestRealm: ") and abe.saw("version 0.1.0, ") and not abe.saw("Abe-"))
local count = abe.ns.db.heard["Bea-TestRealm"].n
abe.fire("CHAT_MSG_ADDON", "SomeAddon", "H;2;0;0.1.0;ab", "GUILD", "Odd-TestRealm")
abe.fire("CHAT_MSG_ADDON", "RaidAlmanac", "A;2;0;0;5", "GUILD", "Bea-TestRealm")
abe.fire("CHAT_MSG_ADDON", "RaidAlmanac", "H;9;0;0.0.9;ab", "GUILD", "Old-TestRealm")
abe.lines = {}; abe.cmd("heard")
check("heard: counts every message, other versions too, and no other addon's", abe.ns.db.heard["Bea-TestRealm"].n == count + 1
  and abe.saw("Old-TestRealm: just now") and abe.saw("version 0.0.9, 1 message") and not abe.saw("Odd-"))
abe = Client("Abe", "Relay", nil, logout(abe)); abe.cmd("heard")
check("heard: kept after a /reload", abe.saw("Bea-TestRealm: "))
abe.ns.db.heard["Bea-TestRealm"].t = 0; abe.lines = {}; abe.cmd("heard")
check("heard: forgotten after a month", not abe.saw("Bea-"))
local lone = Client("Lone", "Alone"); lone.cmd("heard")
check("heard: nobody yet", lone.saw("Nobody else's")); logout(lone)
logout(abe); logout(bea)
local fresh = Client("New", nil)
fresh.cmd("show"); fresh.cmd("next"); fresh.cmd("sync"); run(30)
local replaced, added = {}, {}
for _, c in ipairs(clients) do
  for k, v in pairs(c.env) do
    if c.before[k] == nil then if not k:find("^RaidAlmanac") and not k:find("^SLASH_RAIDALMANAC") then added[#added + 1] = k end
    -- what the tests themselves change is on these
    elseif c.before[k] ~= v and k ~= "RaidAlmanacDB" and k ~= "RegionalUniqueNamesEnabled" then replaced[#replaced + 1] = k end
  end
end
check("no global of the game is replaced, and none made but our own", #replaced == 0
  and (#added == 0 or (table.concat(added, " "):gsub("RegionalUniqueNamesEnabled ?", "")) == ""))
local popups = 0
for _, c in ipairs(clients) do popups = popups + #c.popups; for _ in pairs(c.env.StaticPopupDialogs) do popups = popups + 1 end end
check("the game's popups aren't touched", popups == 0)
check("works with no guild and no calendar", fresh.saw("No raids coming up") and fresh.saw("not in a guild"))
''')
print("all passed" if not failures else f"{failures} failed")
sys.exit(1 if failures else 0)
