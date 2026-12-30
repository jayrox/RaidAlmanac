-- Raid Almanac: who is who. Which character plays under a sign-up's name, when the names themselves don't tell, shared
-- with the guild.
--
-- Only leaders may say it for anybody, and players for themselves. The game says who really sent a message, and the
-- guild list what rank they have, so every member's addon checks this for itself and drops what isn't allowed:
--   * a leader's word (L) is taken from a leader, their own or one they pass on from another
--   * a player's own word (S, "this is me") is taken from that very character, or passed on by a leader
-- A leader's word goes before a player's. A leader can also take a match away, which clears the player's as well until
-- they say it again. Within each kind the newest counts.
--
-- Leaders are the top ranks of the guild: two of them, unless the guild master says otherwise.
--
-- With testing on (db.testing), anybody can match anybody for their own eyes: those are kept apart (T), go before the
-- others while testing is on, and are never sent.
--
-- db.matches = { [sign-up name, lower case] = { L = { c = character, "" for taken away, t = when, by = who }, S = same } }
--
-- Messages, after the fields every message has (see Sync.lua):
--   Q  digest                         login: here's what my matches come to, leaders please send yours if they differ
--   N  kind,when,by,name,character^...   matches
--   G  when;ranks                     how many ranks are leaders, from the guild master or passed on by a leader

local _, ns = ...
local Ask, Plain, Now, After, Guild = ns.Ask, ns.Plain, ns.Now, ns.After, ns.Guild

local LEADERS = 2     -- ranks, until the guild master changes it
local TEXT = 200      -- characters of matches in one message
local OWN_MAX = 5     -- names one player can say are theirs, so nobody can fill up everyone's list

-- two ways of writing one character's name
local function Same(a, b) return ns.Canon(a) == ns.Canon(b) end

---------------------------------------------------------------------------
-- Ranks: 1 is the guild master
---------------------------------------------------------------------------
local function LeaderRanks() return ns.db.leaders and ns.db.leaders.n or LEADERS end

-- your own rank in the calendar's guild; nil in any other
local function MyRank()
    local guild = Guild()
    if not guild or (ns.db.guild and ns.db.guild ~= guild) then return nil end
    local ok, _, _, index = pcall(GetGuildInfo, "player")
    index = ok and Plain(index) or nil
    return type(index) == "number" and index + 1 or nil
end

local function IsLeader() return (MyRank() or 99) <= LeaderRanks() end

-- may you pick a character for somebody else, if only for yourself?
local function CanPick() return IsLeader() or ns.db.testing == true end

---------------------------------------------------------------------------
-- The matches
---------------------------------------------------------------------------
-- the character for a sign-up name and whose word it is, nil when nobody has said
local function MatchFor(name)
    local m = ns.db.matches[name:lower()]
    if not m then return nil end
    if ns.db.testing and m.T then return m.T.c, m.T.by, "T" end
    if m.L and m.L.c ~= "" then return m.L.c, m.L.by, "L" end
    if m.S and m.S.c ~= "" and not (m.L and m.L.t >= m.S.t) then return m.S.c, m.S.by, "S" end
end

local function Changed()
    if ns.ForgetStates then ns.ForgetStates() end
    ns.Refresh()
end

-- takes one in when it's newer than what's here; says whether it was
local function Take(kind, t, by, name, character)
    local all = ns.db.matches
    local key = name:lower()
    local m = all[key] or {}
    local was = m[kind]
    if was and (was.t > t or (was.t == t and was.c >= character)) then return false end
    m[kind] = { c = character, t = t, by = by }
    all[key] = m
    if kind == "S" then
        local own = {}
        for k, x in pairs(all) do if x.S and x.S.by == by then own[#own + 1] = k end end
        table.sort(own, function(a, b)
            local x, y = all[a].S.t, all[b].S.t
            if x ~= y then return x > y end
            if a == key or b == key then return a == key and b ~= key end   -- the one just said, when made in the same second
            return a < b
        end)
        for i = OWN_MAX + 1, #own do
            all[own[i]].S = nil
            if not all[own[i]].L and not all[own[i]].T then all[own[i]] = nil end
        end
    end
    return true
end

local function Entry(kind, key)
    local x = ns.db.matches[key][kind]
    return table.concat({ kind, string.format("%d", x.t), ns.Esc(x.by), ns.Esc(key), ns.Esc(x.c) }, ",")
end

local function Every()
    local out = {}
    for key, m in pairs(ns.db.matches) do
        for _, kind in ipairs({ "L", "S" }) do if m[kind] then out[#out + 1] = Entry(kind, key) end end
    end
    table.sort(out)
    return out
end

local function Digest() return ns.Hash(table.concat(Every(), "^") .. "#" .. LeaderRanks()) end

local function SendEntries(list)
    local text = ""
    for _, entry in ipairs(list) do
        if text ~= "" and #text + 1 + #entry > TEXT then
            ns.Send("N", "0", text)
            text = ""
        end
        text = text == "" and entry or text .. "^" .. entry
    end
    if text ~= "" then ns.Send("N", "0", text) end
end

local function SendRanks()
    local l = ns.db.leaders
    if l then ns.Send("G", "0", string.format("%d", l.t), l.n) end
end

-- Says which character a sign-up is, "" or nil to take it away. Returns false and why when that isn't yours to say.
function ns.Link(name, character)
    character = character or ""
    local me, kind = ns.MyName() or "?", "L"
    if Same(character, me) or Same(character, Ask(UnitName, "player") or "") then character = me end   -- with the surname
    local key = name:lower()
    if ns.db.testing and not IsLeader() then
        local m = ns.db.matches[key] or {}
        if character ~= "" and character ~= me then
            m.T = { c = character, t = Now(), by = me }
            ns.db.matches[key] = m
            Changed()
            return true
        elseif m.T then
            m.T = nil   -- taken away, or it's you after all: that's yours to say for real, below
            if not m.L and not m.S then ns.db.matches[key] = nil end
            if character == "" then Changed(); return true end
        end
    end
    if not IsLeader() then
        local own = ns.db.matches[key] and ns.db.matches[key].S
        if character == "" and not (own and Same(own.by, me)) or character ~= "" and character ~= me then
            return false, "Only leaders can match others. You can say which sign-up is you: /almanac me <name>"
        end
        kind = "S"
    end
    -- never older than what it replaces, even when two are made in the same second
    local was = ns.db.matches[key]
    local t = Now()
    if was then t = math.max(t, was.L and was.L.t + 1 or 0, was.S and was.S.t + 1 or 0) end
    Take(kind, t, me, name, character)
    ns.Send("N", "0", Entry(kind, key))
    Changed()
    if kind == "S" and character ~= "" and not Same(MatchFor(name) or "", me) then
        return false, "A leader has matched that name to " .. ns.Safe((MatchFor(name))) .. ". Ask them to change it."
    end
    return true
end

function ns.SetLeaderRanks(n)
    if MyRank() ~= 1 then return false, "Only the guild master can change who counts as a leader." end
    n = math.max(1, math.min(10, math.floor(n)))
    ns.db.leaders = { n = n, t = math.max(Now(), ns.db.leaders and ns.db.leaders.t + 1 or 0) }
    SendRanks()
    Changed()
    return true
end

---------------------------------------------------------------------------
-- From the guild
---------------------------------------------------------------------------
local held = {}        -- messages from members whose rank isn't known yet
local answer           -- our answer to a Q, while it waits; .off cancels it
local lastAsk = -1000

local function AskMatches()
    lastAsk = GetTime()
    ns.Send("Q", "0", Digest())
end

local function Handle(kind, who, rest)
    local rank, name = ns.RankOf(who)
    if not rank then
        -- the guild list hasn't come yet: decide when it has
        if #held < 200 then held[#held + 1] = { kind, who, rest } end
        return
    end
    local leader = rank <= LeaderRanks()
    if kind == "Q" then
        if not IsLeader() or rest == Digest() or answer then return end
        local mine = {}
        answer = mine
        After(1 + math.random() * 7, function()
            answer = nil
            if mine.off or not IsLeader() then return end
            SendRanks()
            SendEntries(Every())
            -- another leader may know some that we don't
            if leader and GetTime() - lastAsk > 300 then AskMatches() end
        end)
    elseif kind == "G" then
        local t, n = rest:match("^(%d+);(%d+)$")
        t, n = tonumber(t), tonumber(n)
        local was = ns.db.leaders
        if leader and n and n >= 1 and n <= 10 and t <= Now() + 600 and (not was or t > was.t) then
            ns.db.leaders = { n = n, t = t }
            Changed()
        end
    elseif kind == "N" then
        local new, count = false, 0
        for _, text in ipairs(ns.Split(rest, "^")) do
            local f = ns.Split(text, ",")
            local t = tonumber(f[2])
            if #f == 5 and t and t <= Now() + 600 then
                local by, key, character = ns.Unesc(f[3]), ns.Unesc(f[4]), ns.Unesc(f[5])
                local own = name and f[1] == "S" and Same(by, name) and (Same(character, name) or character == "")
                if key ~= "" and #key <= 60 and #character <= 60 and (own or (leader and (f[1] == "L" or f[1] == "S"))) then
                    count = count + 1
                    new = Take(f[1], t, by, key, character) or new
                end
            end
        end
        -- another leader is answering with the whole list: no need for ours
        if leader and count > 1 and answer then answer.off = true end
        if new then Changed() end
    end
end

function ns.ReceiveMatch(kind, who, rest)
    Handle(kind, who, rest)
    if #held > 0 then ns.AskRoster() end
end

-- the guild list came in
function ns.MatchRosterArrived()
    local list = held
    held = {}
    for _, h in ipairs(list) do Handle(h[1], h[2], h[3]) end
end

function ns.StartMatches()
    After(18 + math.random() * 10, function()
        local me = ns.MyName()
        -- picks from before they were shared
        for name, character in pairs(ns.db.links or {}) do ns.Link(name, character) end
        if Guild() then ns.db.links = nil end
        if not ns.Shares() then return end
        -- your own word again, for those who weren't on when you gave it; it follows you to the character you're on
        for key, m in pairs(ns.db.matches) do
            if m.S and m.S.c ~= "" and me and ns.IsMine(m.S.c) and MyRank() then
                if not Same(m.S.c, me) or not Same(m.S.by, me) then Take("S", math.max(Now(), m.S.t + 1), me, key, me); Changed() end
                ns.Send("N", "0", Entry("S", key))
            end
        end
        if MyRank() == 1 then SendRanks() end
        AskMatches()
    end)
end

function ns.SetTesting(on)
    ns.db.testing = on or nil
    Changed()
end

ns.MatchFor, ns.IsLeader, ns.CanPick, ns.MyRank, ns.LeaderRanks = MatchFor, IsLeader, CanPick, MyRank, LeaderRanks
