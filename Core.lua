-- Raid Almanac
-- Your guild's raid-helper.xyz calendar in the game.
--
-- An addon can't read the web, so tools/raidhelper_sync.py does, and leaves what it found in a companion addon,
-- RaidAlmanac_Data, for this one to read at login and /reload. Guild members who run Raid Almanac pass the newest
-- copy to each other, so only one person needs the tool.
--
-- The addon's files, loaded in this order (see the .toc):
--   Core.lua       shared state, the saved variables and helpers
--   Style.lua      the look of the windows
--   Data.lua       the calendar: importing it, comparing copies, who is going
--   Sync.lua       keeping the guild on the newest copy of every raid
--   Links.lua      raids added by their link, for the sync tool to read
--   Reminders.lua  the alerts before a raid starts
--   Match.lua      who is who, when the names don't tell: set by leaders and players, shared with the guild
--   Online.lua     which of the people who signed up are online
--   Window.lua     the month, and the chosen raid with its sign-ups
--   Picker.lua     the guild list to pick a sign-up's character from
--   Settings.lua   settings window, minimap button, slash commands and start-up
-- They share the table the game passes to each file (ns). A value that never changes is exported at the end of the
-- file that makes it and kept as a local by the files after it; one that changes (db) is always read as ns.db.

local _, ns = ...

local ADDON = "RaidAlmanac"
local ICON = "Interface\\Icons\\INV_Misc_PocketWatch_01"

local function Version()
    local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    local ok, v = pcall(function() return get and get(ADDON, "Version") end)
    return ok and v or "?"
end

local function print_(msg) print("|cff9d8cff[Raid Almanac]|r " .. tostring(msg)) end

-- messages nobody asked for: the "Show chat messages" setting silences them
local function Notice(msg) if ns.db and ns.db.chat then print_(msg) end end

-- some values the game hands addons can't be read in places (secret values): treat them as missing
local function Plain(v)
    if issecretvalue and issecretvalue(v) then return nil end
    return v
end

-- the first result of a client function that may be missing or refuse
local function Ask(fn, ...)
    if not fn then return nil end
    local ok, v = pcall(fn, ...)
    if ok then return Plain(v) end
end

-- the server's clock when there is one: a wrong clock on one computer mustn't make its copy look newest
local function Now() return Ask(GetServerTime) or time() end

local function After(seconds, fn) if C_Timer and C_Timer.After then C_Timer.After(seconds, fn) end end

-- text from outside, shown as it was written: a lone | would start one of the game's colour or link codes
local function Safe(text) return (tostring(text or ""):gsub("|", "||")) end

-- The name of the guild you're in, nil when you're in none (or the game doesn't know yet). Forever is one big realm, so
-- the name says which guild it is.
local function Guild()
    if not Ask(IsInGuild) then return nil end
    return Ask(GetGuildInfo, "player")
end

---------------------------------------------------------------------------
-- Characters' names. On Forever they have a first name and a surname, and no two in the region share both: UnitName
-- gives the two apart, the guild list "Moss Lantern", a chat link "Moss-Lantern". Names are compared by their Canon.
---------------------------------------------------------------------------
-- letters with accents, as the two bytes they're written with, to the plain letter
local PLAIN = {}
for letter, range in pairs({ a = "128-133", c = "135-135", e = "136-139", i = "140-143", n = "145-145", o = "146-150",
        u = "153-156", y = "157-157" }) do
    local from, to = range:match("(%d+)-(%d+)")
    for b = tonumber(from), tonumber(to) do
        PLAIN[string.char(195, b)] = letter          -- capitals
        PLAIN[string.char(195, b + 32)] = letter
    end
end
PLAIN["\195\152"], PLAIN["\195\184"], PLAIN["\195\191"] = "o", "o", "y"

-- lower case and without accents: "Im L\195\160mik" -> "im lamik"
local function Fold(text) return (text:gsub("\195[\128-\191]", PLAIN):lower()) end

-- the same for every way of writing a name: "Moss Lantern", "Moss-Lantern" -> "mosslantern"
local function Canon(text) return (Fold(text):gsub("[%s%p]", "")) end

-- a unit's name with its surname
local function FullName(unit)
    local ok, name, surname = pcall(UnitName, unit)
    name, surname = ok and Plain(name) or nil, ok and Plain(surname) or nil
    if name and surname and surname ~= "" and Ask(RegionalUniqueNamesEnabled) and not name:find(" ", 1, true) then
        return name .. " " .. surname
    end
    return name
end

-- your own name as the guild has it (Online.lua finds it in the guild list), until then as the game gives it
local function MyName() return ns.guildName or FullName("player") end

-- is this one of your characters? Those seen before surnames were known are saved by their first name.
local function IsMine(character)
    local c = Canon(character)
    for name in pairs(ns.db.chars) do if Canon(name) == c then return true end end
    return false
end

---------------------------------------------------------------------------
-- Saved variables: RaidAlmanacDB = { settings...,
--   server  = the Discord server the calendar belongs to
--   guild   = the only guild it's shared with
--   fetched = the newest time any of it was read from raid-helper, full = when the whole list was (see Data.lua)
--   toRead  = raids known only by their id so far, follow = the ids the sync tool should read (see Links.lua)
--   heard   = { [member] = { t = when their addon last said something, v = its version, n = messages } }
--   nudged  = { [id] = 1 or 2 }: which reminders to /reload were given for a raid in toRead
--   events  = { [id] = event }          see Data.lua
--   chars   = { [character name] = true }, me = another name you sign up under
--   matches = who is who, leaders = { n = ranks, t = when }    see Match.lua
--   alerts  = { minutes before a raid, ... }, alerted = { [id:start] = { start, m = the last one given } } }
---------------------------------------------------------------------------
local DEFAULTS = { chat = true, share = true, sound = true, monday = false }

local function InitDB()
    RaidAlmanacDB = RaidAlmanacDB or {}
    local db = RaidAlmanacDB
    for k, v in pairs(DEFAULTS) do if db[k] == nil then db[k] = v end end
    db.events = db.events or {}
    db.chars = db.chars or {}
    db.matches = db.matches or {}
    db.alerted = db.alerted or {}
    -- before there were several: a single reminder, which could be off
    db.alerts = db.alerts or (db.remind == 0 and {} or { 60, 30, 15 })
    db.remind, db.reminded = nil, nil
    db.fetched = db.fetched or 0
    db.toRead = db.toRead or {}   -- raids known only by their id so far: [id] = when it was added (see Links.lua)
    db.nudged = db.nudged or {}
    db.heard = db.heard or {}
    db.full = db.full or { at = 0, from = 0, to = 0 }
    for _, e in pairs(db.events) do e.read = e.read or e.changed or 0; e.changed = nil end   -- before raids had their own
    db.from, db.to, db.source = nil, nil, nil
    if db.guild then db.guild = db.guild:match("^[^%-]+") end   -- early versions saved "Name-Realm"
    ns.db = db
    local name = MyName()
    if name then db.chars[name] = true end
end

-- for the addon's other files
ns.ADDON, ns.ICON, ns.Version, ns.print_, ns.Notice = ADDON, ICON, Version, print_, Notice
ns.Fold, ns.Canon, ns.FullName, ns.MyName, ns.IsMine = Fold, Canon, FullName, MyName, IsMine
ns.Plain, ns.Ask, ns.Now, ns.After, ns.Safe, ns.Guild, ns.InitDB = Plain, Ask, Now, After, Safe, Guild, InitDB
