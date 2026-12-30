-- Raid Almanac: the calendar.
--
-- Every raid carries the time it was read from raid-helper, and of two copies of a raid the one read last wins. So it
-- doesn't matter who read which raids, or in what order they reach you.
--
-- event = { id, title, start, stop, close, leader, desc, signups = { { name, class, spec, role, status }, ... },
--           read   = when it was read from raid-helper
--           hash   = what its text comes to, to tell whether two copies of it are the same
--           source = the guild member it came from, nil when your own sync tool read it }
--
-- A raid that's missing was only cancelled when the whole list was read, which takes the server's key.
-- db.full = { at, from, to }: the last time that was done, by anybody, and the days it covered.

local _, ns = ...
local Now = ns.Now

local KEEP = 60 * 86400   -- how long past raids are kept
local SHARED = 7 * 86400 -- how long past raids are still compared with the guild's
local FORMAT = 1          -- of the file the sync tool writes

---------------------------------------------------------------------------
-- An event as one line of text: for sending, and for comparing. Fields are joined by ~, sign-ups by ; and their
-- fields by a comma. Those characters, and ^ which Sync.lua joins events with, are written as %XX inside a field.
---------------------------------------------------------------------------
local function Esc(v)
    return (tostring(v or ""):gsub("[%%~;,%^|%c]", function(c) return string.format("%%%02X", c:byte()) end))
end
local function Unesc(s)
    return (s:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end

-- strsplit without its limit on how many parts fit in one call
local function Split(text, sep)
    local out, from = {}, 1
    while true do
        local at = text:find(sep, from, true)
        out[#out + 1] = text:sub(from, at and at - 1)
        if not at then return out end
        from = at + 1
    end
end

local function Pack(e)
    local people = {}
    for i, s in ipairs(e.signups) do
        people[i] = table.concat({ Esc(s.name), Esc(s.class), Esc(s.spec), Esc(s.role), Esc(s.status) }, ",")
    end
    return table.concat({ Esc(e.id), Esc(e.title), string.format("%d", e.start), string.format("%d", e.stop),
        string.format("%d", e.close), Esc(e.leader), Esc(e.desc), table.concat(people, ";") }, "~")
end

local function Whole(v)
    v = tonumber(v)
    return v and v >= 0 and v < 2147483648 and math.floor(v) or nil
end

-- nil when the text isn't an event
local function Unpack(text)
    local f = Split(text, "~")
    local start = Whole(f[3])
    if #f ~= 8 or not f[1]:match("^%d+$") or not start then return nil end
    local e = { id = f[1], title = Unesc(f[2]), start = start, stop = Whole(f[4]) or 0, close = Whole(f[5]) or 0,
        leader = Unesc(f[6]), desc = Unesc(f[7]), signups = {} }
    if f[8] ~= "" then
        for i, person in ipairs(Split(f[8], ";")) do
            local p = Split(person, ",")
            e.signups[i] = { name = Unesc(p[1] or "?"), class = Unesc(p[2] or ""), spec = Unesc(p[3] or ""),
                role = Unesc(p[4] or ""), status = Unesc(p[5] or "") }
        end
    end
    return e
end

local function Hash(text)
    local h = 5381
    for i = 1, #text do h = (h * 33 + text:byte(i)) % 2147483648 end
    return string.format("%08x", h)
end

---------------------------------------------------------------------------
-- Keeping the newest of every raid
---------------------------------------------------------------------------
-- is the first of two copies the newer? Two people can read in the same second: then any fixed choice will do, as long as
-- everybody makes the same one.
local function Newer(read, hash, thanRead, thanHash)
    if read ~= thanRead then return read > thanRead end
    return hash > thanHash
end

-- takes a raid in, unless what we have is as new or it has been cancelled since. Returns true when it was taken.
local function Put(e, read, source)
    local db = ns.db
    local own, full = db.events[e.id], db.full
    e.read, e.source, e.hash = read, source, Hash(Pack(e))
    if own and not Newer(read, e.hash, own.read, own.hash) then return false end
    if not own and read < full.at and e.start >= full.from and e.start <= full.to then return false end
    db.events[e.id] = e
    db.fetched = math.max(db.fetched, read)
    return true
end

-- The whole list was read at that time: whatever is missing from it was cancelled, unless it was read later still.
local function DropMissing(listed, at, from, to)
    for id, e in pairs(ns.db.events) do
        if not listed[id] and e.read < at and e.start >= from and e.start <= to then ns.db.events[id] = nil end
    end
end

local function SetFull(at, from, to)
    if at <= ns.db.full.at then return end
    ns.db.full = { at = at, from = from, to = to }
    ns.db.fetched = math.max(ns.db.fetched, at)
end

local function DropOld()
    local limit = Now() - KEEP
    for id, e in pairs(ns.db.events) do if e.start < limit then ns.db.events[id] = nil end end
end

-- What the sync tool left in RaidAlmanac_Data. A file that's older than what the guild sent does no harm.
local function Import()
    local new, db = RaidAlmanacImport, ns.db
    if type(new) ~= "table" then return end
    if new.format ~= FORMAT then
        ns.print_("The calendar file is from another version of the sync tool. Update both, then run the tool again.")
        return
    end
    if new.server ~= db.server then   -- another calendar: ask again who it's for
        db.server, db.events, db.fetched, db.full = new.server, {}, 0, { at = 0, from = 0, to = 0 }
        db.guild, db.matches, db.leaders = nil, {}, nil
    end
    local listed = {}
    for _, raw in ipairs(new.events) do
        local e = Unpack(Pack(raw))   -- the shape a guild member's copy has
        if e then listed[e.id] = true; Put(e, new.fetched) end
    end
    if not new.partial then
        DropMissing(listed, new.fetched, new.from, new.to)
        SetFull(new.fetched, new.from, new.to)
    end
    DropOld()
end

-- the raids members compare: older ones are only history. Sorted, so that the same raids always come to the same text.
local function Current()
    local out, cut = {}, Now() - SHARED
    for _, e in pairs(ns.db.events) do if e.start >= cut then out[#out + 1] = e end end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out, cut
end

---------------------------------------------------------------------------
-- Reading it
---------------------------------------------------------------------------
local function ByStart(a, b) if a.start ~= b.start then return a.start < b.start end return a.id < b.id end

-- "2026-12-29" for a time, in your own time zone
local function DayKey(t) return date("%Y-%m-%d", t) end

-- { [day key] = { events, earliest first } }
local function ByDay()
    local days = {}
    for _, e in pairs(ns.db.events) do
        local k = DayKey(e.start)
        days[k] = days[k] or {}
        table.insert(days[k], e)
    end
    for _, list in pairs(days) do table.sort(list, ByStart) end
    return days
end

-- the raids that haven't started, soonest first
local function Upcoming()
    local out, now = {}, Now()
    for _, e in pairs(ns.db.events) do if e.start > now then out[#out + 1] = e end end
    table.sort(out, ByStart)
    return out
end

-- raid-helper puts answers that aren't a class in the class field. The list, and that only "primary" sign-ups are
-- attending, are from its own website's script (December 2026).
local ANSWERS = { Late = "Late", Tentative = "Tentative", Bench = "Bench", Absence = "Absent", Declined = "Absent" }
local ORDER = { "Tanks", "Healers", "Melee", "Ranged" }   -- the usual roles first, others after them by name
local LAST = { Late = 1, Tentative = 2, Bench = 3, Absent = 4 }

-- which heading a sign-up goes under, and whether they're coming
local function Group(s)
    if ANSWERS[s.class] then return ANSWERS[s.class], false end
    if s.status ~= "" and s.status ~= "primary" then return "Bench", false end
    -- some templates have one role for all damage dealers, and say Melee or Ranged in the class field
    if s.class == "Melee" or s.class == "Ranged" then return s.class, true end
    return s.role ~= "" and s.role or s.class ~= "" and s.class or "Signed up", true
end

-- { { name, going, people }, ... } in the order shown, and how many are coming
local function Roster(e)
    local groups, byName, going = {}, {}, 0
    for _, s in ipairs(e.signups) do
        local name, coming = Group(s)
        if coming then going = going + 1 end
        local g = byName[name]
        if not g then
            g = { name = name, going = coming, people = {} }
            byName[name] = g
            groups[#groups + 1] = g
        end
        table.insert(g.people, s)
    end
    local rank = {}
    for i, name in ipairs(ORDER) do rank[name] = i end
    local function Rank(g) return g.going and (rank[g.name] or 10) or 20 + LAST[g.name] end
    table.sort(groups, function(a, b)
        local x, y = Rank(a), Rank(b)
        if x ~= y then return x < y end
        return a.name < b.name
    end)
    return groups, going
end

-- Your own sign-up. raid-helper knows Discord names, which often hold more than the character ("Torva (tor)"), so any
-- whole word that's one of your characters' first names counts, or the name given with /almanac me.
local function Mine(e)
    local db = ns.db
    for _, s in ipairs(e.signups) do if db.me and s.name:lower() == db.me:lower() then return s end end
    for _, s in ipairs(e.signups) do
        local character = ns.MatchFor(s.name)
        if character and ns.IsMine(character) then return s end
    end
    for _, s in ipairs(e.signups) do
        if not ns.MatchFor(s.name) then   -- else it's been matched to somebody who isn't you
            if ns.IsMine(s.name) then return s end
            for word in ns.Fold(s.name):gmatch("[^%s%p]+") do
                for char in pairs(db.chars) do if word == ns.Fold(char):match("^%S+") then return s end end
            end
        end
    end
end

-- "coming", "Late", "Tentative" ... or nil when you haven't signed up
local function MyAnswer(e)
    local s = Mine(e)
    if not s then return nil end
    local name, coming = Group(s)
    return coming and "coming" or name, coming
end

-- for the addon's other files
ns.Esc, ns.Unesc, ns.Split, ns.Pack, ns.Unpack, ns.Hash, ns.Newer = Esc, Unesc, Split, Pack, Unpack, Hash, Newer
ns.Put, ns.DropMissing, ns.SetFull, ns.Import, ns.Current = Put, DropMissing, SetFull, Import, Current
ns.DayKey, ns.ByDay, ns.Upcoming, ns.Roster, ns.MyAnswer = DayKey, ByDay, Upcoming, Roster, MyAnswer
