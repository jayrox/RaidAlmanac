-- Raid Almanac: which of the people who signed up are online.
--
-- The guild list says who's online, but by character, and raid-helper knows Discord names. A sign-up is matched to
-- guild and group members in this order, stopping at the first that finds anybody:
--   1. the character a leader, or the player, said it is (see Match.lua)
--   2. the Discord name the game itself has for a member, when they linked their account
--   3. a character with that name, first name or surname ("GRIMOLD", "Torva (tor)", "Lamik" for Im Làmik), and
--      members whose public note has the whole name in it ("Grimold alt"): whichever of them is online
--   4. a character with the same first name, when there's only one
-- Nobody found is shown as unknown, not as offline.
--
-- The guild list comes from C_Club, as in the game's own guild window. In fights and other places where the game hides
-- chat it hides these names too: the last list read is kept until it can be read again.

local _, ns = ...
local Ask, Plain, After, Fold, Canon = ns.Ask, ns.Plain, ns.After, ns.Fold, ns.Canon

local ONLINE = { [1] = true, [4] = true, [5] = true }   -- Enum.ClubMemberPresence: Online, Away, Busy (2 is the phone app)

local guild, dirty = {}, true   -- { { name, note, discord, online }, ... }
local members, state            -- guild and group together, and what's been worked out from them
local byName, byFirst, byWord   -- members by their whole name, their first name, and either of their names

local function Lower(v)
    v = Plain(v)
    return type(v) == "string" and v ~= "" and v:lower() or nil
end
local function Note(v) v = Lower(v); return v and Fold(v) end

-- "Bob-SomeRealm" -> "Bob"
local function Short(name)
    name = Plain(name)
    return type(name) == "string" and name:match("^[^%-]+") or nil
end

-- "MAGE" for the game's class number
local function ClassFile(id)
    id = Plain(id)
    if not id then return nil end
    local info = C_CreatureInfo and Ask(C_CreatureInfo.GetClassInfo, id)
    if type(info) == "table" and info.classFile then return info.classFile end
    local ok, _, file = pcall(function() return GetClassInfo(id) end)
    return ok and file or nil
end

local function ReadClub()
    local club = C_Club and Ask(C_Club.GetGuildClubId)
    local ids = club and Ask(C_Club.GetClubMembers, club)
    if type(ids) ~= "table" then return nil end
    local out = {}
    for _, id in ipairs(ids) do
        local info = Ask(C_Club.GetMemberInfo, club, id)
        local name = type(info) == "table" and Short(info.name)
        if name then
            local d = Plain(info.discordInfo)
            if info.isSelf then ns.guildName = name; ns.db.chars[name] = true end
            out[#out + 1] = { name = name, note = Note(info.memberNote), noteText = Plain(info.memberNote),
                class = ClassFile(info.classID),
                rank = Plain(info.guildRankOrder), realm = Plain(info.name):match("%-(.+)$"), level = Plain(info.level), online = ONLINE[Plain(info.presence) or 0] or false,
                discord = type(d) == "table" and Lower(d.globalName) or nil }
        end
    end
    return #out > 0 and out or nil
end

-- the older functions, should C_Club not answer
local function ReadRoster()
    local n = Ask(GetNumGuildMembers)
    if not n or not GetGuildRosterInfo then return nil end
    local out = {}
    for i = 1, n do
        local ok, name, _, rank, level, _, _, note, _, online, _, class = pcall(GetGuildRosterInfo, i)
        local realm = ok and type(Plain(name)) == "string" and name:match("%-(.+)$") or nil
        name = ok and Short(name)
        if name then out[#out + 1] = { name = name, note = Note(note), noteText = Plain(note), class = Plain(class),
            rank = Plain(rank) and rank + 1, realm = realm,
            level = Plain(level), online = Plain(online) and true or false } end
    end
    return #out > 0 and out or nil
end

local function ReadGroup(add)
    local n = Ask(GetNumGroupMembers) or 0
    if n == 0 then return end
    local unit = Ask(IsInRaid) and "raid" or "party"
    for i = 1, n do
        local name = Short(ns.FullName(unit .. i))
        if name then add({ name = name, group = true, online = Ask(UnitIsConnected, unit .. i) ~= false }) end
    end
end

local function Read()
    dirty = false
    if not Ask(IsInGuild) then guild = {}
    elseif Ask(C_ChatInfo and C_ChatInfo.InChatMessagingLockdown) ~= true then guild = ReadClub() or ReadRoster() or guild end
    members, byName, byFirst, byWord, state = {}, {}, {}, {}, {}
    local function Add(m)
        local key = Canon(m.name)
        local was = byName[key]
        if was then   -- in the guild and in your group: the group knows best
            was.group, was.online = m.group or was.group, m.group and m.online or was.online
        else
            byName[key] = m
            members[#members + 1] = m
            local first, last = Fold(m.name):match("^(%S+)%s*(.*)$")
            local function Index(t, word)
                t[word] = t[word] or {}
                table.insert(t[word], m)
            end
            Index(byFirst, first)
            Index(byWord, Canon(first))
            if last ~= "" and Canon(last) ~= Canon(first) then Index(byWord, Canon(last)) end
        end
    end
    for _, m in ipairs(guild) do
        local copy = {}   -- the group's word on who's online mustn't stay in the guild's list
        for k, v in pairs(m) do copy[k] = v end
        Add(copy)
    end
    ReadGroup(Add)
    local me = ns.MyName()
    if me then
        Add({ name = me, online = true })
        byName[Canon(me)].online = true
    end
end

-- the text as a whole phrase in a note, not as part of a longer word
local function InNote(note, phrase)
    local from = 1
    while true do
        local a, b = note:find(phrase, from, true)
        if not a then return false end
        if not note:sub(a - 1, a - 1):find("%w") and not note:sub(b + 1, b + 1):find("%w") then return true end
        from = a + 1
    end
end

-- Several members can share a first name or a surname. It has to be clear which is meant: the only one, or the only one
-- of the class that was signed up as.
local function Clear(list, class)
    if #list < 2 then return list end
    local same = {}
    for _, m in ipairs(list) do if class and m.class == class then same[#same + 1] = m end end
    return #same == 1 and same or {}
end

-- everybody a sign-up could be: { member, how }, ...
local function Find(signup)
    local link, by, kind = ns.MatchFor(signup.name)
    if link then
        return { { byName[Canon(link)] or { name = link, online = false },
            kind == "T" and "your test match" or kind == "S" and "their own word" or ns.Safe(by) .. "'s word" } }
    end
    local found, seen = {}, {}
    local function Add(list, how)
        for _, m in ipairs(list) do
            if not seen[m] then seen[m] = true; found[#found + 1] = { m, how } end
        end
    end
    local class = signup.class and ns.ClassOf(signup)
    local lower, name = signup.name:lower(), Fold(signup.name)

    local discord = {}
    for _, m in ipairs(members) do if m.discord == lower then discord[#discord + 1] = m end end
    Add(discord, "their Discord account")
    if #found > 0 then return found end

    -- the name as a whole, or a part of it set apart by brackets, a slash and the like: "Torva (tor)", "Bob / Moss Lantern"
    local parts = { name }
    for part in name:gmatch("[^%p]+") do if part ~= name then parts[#parts + 1] = part end end
    for _, part in ipairs(parts) do
        local c = Canon(part)
        if byName[c] then Add({ byName[c] }, "the name")
        elseif #c >= 3 then Add(Clear(byWord[c] or {}, class), "the name") end
    end
    -- a guild note with the whole name in it: an alt, who may be the one that's on
    if #name >= 3 then
        local noted = {}
        for _, m in ipairs(members) do if m.note and InNote(m.note, name) then noted[#noted + 1] = m end end
        Add(noted, "their guild note")
    end
    -- last, only the first name: "piip mindburner" is Piip Greymane, when there's no other Piip. Not the
    -- surname, as "Water Petals" isn't Sugar Petals.
    if #found == 0 then
        local first = name:match("^%s*([^%s%p]+)")
        if first and #first >= 3 then Add(Clear(byFirst[first] or {}, class), "the first name") end
    end
    return found
end

-- { status = "group", "online", "offline" or "unknown", character, how } for a sign-up
local function Presence(signup)
    if dirty or not members then Read() end
    state = state or {}
    local key = signup.name .. "/" .. (signup.spec or "")
    local p = state[key]
    if p then return p end
    local best
    for _, f in ipairs(Find(signup)) do
        local m = f[1]
        local rank = m.online and (m.group and 3 or 2) or 1
        if not best or rank > best.rank then best = { rank = rank, m = m, how = f[2] } end
    end
    p = best and { status = ({ "offline", "online", "group" })[best.rank], character = best.m.name, how = best.how }
        or { status = "unknown" }
    state[key] = p
    return p
end

local function IsOn(signup)
    local s = Presence(signup).status
    return s == "online" or s == "group"
end

-- how many of the people coming are online
local function CountOnline(e)
    local n = 0
    for _, g in ipairs((ns.Roster(e))) do
        if g.going then for _, s in ipairs(g.people) do if IsOn(s) then n = n + 1 end end end
    end
    return n
end

-- the matches changed: work everybody out again
function ns.ForgetStates() state = nil end

-- The rank of a message's sender, and their character's name as the guild list has it. nil when they aren't in the list, or
-- it hasn't come yet. The sender can come with a surname, a realm, both or neither. With only a first name that several
-- members have there's no telling who it was: that gets the lowest of their ranks, and nobody's name.
function ns.RankOf(who)
    if dirty or not members then Read() end
    local home = Canon(Ask(GetNormalizedRealmName) or Ask(GetRealmName) or "")
    local c = Canon(who)
    for _, m in ipairs(guild) do
        local full = Canon(m.name) .. Canon(m.realm or home)
        if c == full or (not m.realm and c == Canon(m.name)) then return m.rank, m.name end
    end
    local rank, name, count = nil, nil, 0
    for _, m in ipairs(guild) do
        local first = m.name:find("%s") and Fold(m.name):match("^%S+")
        if first and (c == Canon(first) or c == Canon(first) .. home) then
            rank, name, count = math.max(rank or 0, m.rank or 99), m.name, count + 1
        end
    end
    return rank, count == 1 and name or nil
end

-- the raid that's on, else the next one
function ns.CurrentRaid()
    local now, best = ns.Now(), nil
    for _, e in pairs(ns.db.events) do
        if e.start <= now and now < e.stop and (not best or e.start > best.start) then best = e end
    end
    return best or ns.Upcoming()[1]
end

function ns.PrintOnline()
    local e = ns.CurrentRaid()
    if not e then ns.print_("No raids coming up."); return end
    local lists = { on = {}, offline = {}, unknown = {} }
    for _, g in ipairs((ns.Roster(e))) do
        if g.going then
            for _, s in ipairs(g.people) do
                local p = Presence(s)
                local name = ns.Safe(s.name)
                if p.character and not s.name:lower():find(p.character:lower(), 1, true) then
                    name = name .. " (" .. p.character .. ")"
                end
                table.insert(lists[p.status] or lists.on, name)
            end
        end
    end
    local function Say(label, list) if #list > 0 then ns.print_(label .. " (" .. #list .. "): " .. table.concat(list, ", ")) end end
    ns.print_(ns.Safe(e.title) .. ", " .. date("%a %H:%M", e.start))
    Say("|cff66dd77Online|r", lists.on)
    Say("|cffff8866Offline|r", lists.offline)
    Say("Not matched to a character", lists.unknown)
end

-- Somebody came, went or joined the group. These come in bursts, so the window is redrawn once for each burst.
local pending = false
function ns.OnlineChanged()
    dirty = true
    if pending then return end
    pending = true
    After(1, function() pending = false; ns.MatchRosterArrived(); ns.Refresh(); ns.PickerRosterArrived() end)
end

-- Asks for the list the way the game's guild window does. That window can be on another community, and only one has
-- the game's attention at a time: leave it alone while it's open.
function ns.AskRoster()
    dirty = true
    local club = C_Club and Ask(C_Club.GetGuildClubId)
    if club and C_Club.FocusMembers and not (CommunitiesFrame and CommunitiesFrame:IsShown()) then
        pcall(C_Club.FocusMembers, club)
    end
    if C_GuildInfo and C_GuildInfo.GuildRoster then pcall(C_GuildInfo.GuildRoster) end
end

ns.ONLINE_EVENTS = { GUILD_ROSTER_UPDATE = true, CLUB_MEMBER_PRESENCE_UPDATED = true, CLUB_MEMBER_UPDATED = true,
    CLUB_MEMBERS_UPDATED = true,
    GROUP_ROSTER_UPDATE = true, PLAYER_REGEN_ENABLED = true }
-- guild and group members, for the picker
function ns.Members()
    if dirty or not members then Read() end
    return members
end

ns.Presence, ns.CountOnline = Presence, CountOnline
