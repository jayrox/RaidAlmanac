-- Raid Almanac: keeping everybody in the guild on the newest of every raid.
--
-- Members say hello with a digest: a short number that's the same for the same raids. When two differ, one lists what they
-- have and when each raid was read. Whoever has an older copy of one, or none, asks for it, and whoever has a newer one
-- lists theirs. Answers go to the whole guild at once, so ten people logging in for a raid cost one answer. Every random
-- wait below is there so that one member speaks and the others, having heard it, don't.
--
-- Messages on the guild's addon channel, fields separated by ";":
--   H;protocol;server;addon version;digest      hello (server and digest 0: no calendar yet)
--   I;protocol;server;digest;i;n;text           part i of n of a list: at,from,to,cut ^ id:read:hash,id:read:hash,...
--                                               at, from, to: db.full. It has every raid that starts after cut.
--   W;protocol;server;id,id,...;who             <who>, please send those raids
--   E;protocol;server;id;read;i;n;text          part i of n of a raid
--   A;protocol;server;0;id,id,...               raids to follow, see Links.lua
--   Q, N and G;protocol;server;0;...            who is who, see Match.lua
-- The start of H stays as it is in every protocol, so that old versions still hear that there's a newer one.
--
-- Any guild member can send a calendar, as the game has no way to prove who read raid-helper. Only the guild the
-- calendar belongs to is listened to, and only for the same Discord server.

local _, ns = ...
local Ask, Plain, Now, After, Guild, Split = ns.Ask, ns.Plain, ns.Now, ns.After, ns.Guild, ns.Split

local PREFIX, VERSION = "RaidAlmanac", "2"
local PART = 185        -- characters of text in a message: the game allows 255, the fields before it take up to 65
local GAP = 1.1         -- seconds between messages: the game lets each addon send about one a second
local MAX_PARTS = 120   -- anything longer isn't a raid or a list of them
local PATIENCE = 25     -- seconds without an answer before asking again
local TRIES = 3
local REPEAT = 90       -- seconds before the same list is sent again to somebody who already heard it
local BEAT = 1200       -- seconds between hellos while playing, and up to half as much again

local queue, pumping = {}, false
local waiting = {}      -- answers coming in: [sender and what] = { n, got, parts, at }
local wanted = {}       -- raids to ask for: [id] = { read, hash, who, tries, at }
local coming, heard = {}, {}     -- when somebody asked for a raid, and when a member last sent a part of one
local busy = {}         -- raids we're sending: [id] = when that's done
local pendingHello, pendingList  -- a table each while a wait runs; .off cancels it
local lastList = {}     -- { digest, at } of the list we sent last
local agreed            -- when a member last said they have just what we have
local pend              -- a whole list read later than ours, until we have every raid in it
local first             -- who the first calendar comes from, until it's here
local fetching = false
ns.stats = { sent = 0, received = 0, refused = 0 }

---------------------------------------------------------------------------
-- Sending, one message at a time
---------------------------------------------------------------------------
local function Locked()
    return (InCombatLockdown and InCombatLockdown())
        or (C_ChatInfo and Ask(C_ChatInfo.InChatMessagingLockdown) == true)
end

-- may this character's guild see the calendar?
local function Shares()
    local db, guild = ns.db, Guild()
    if not db.share or not guild then return false end
    if db.guild then return db.guild == guild end
    return db.server == nil   -- nothing yet: take the first calendar this guild offers
end

local function Pump()
    local m = queue[1]
    if not m then pumping = false; return end
    pumping = true
    if not Shares() then wipe(queue); pumping = false; return end
    if Locked() then After(5, Pump); return end   -- in a fight, or where the game holds addon messages back
    local ok, result = pcall(C_ChatInfo.SendAddonMessage, PREFIX, m.text, "GUILD")
    result = Plain(result)
    if ok and (result == nil or result == true or result == 0) then
        table.remove(queue, 1)
        ns.stats.sent = ns.stats.sent + 1
        After(GAP, Pump)
    else
        -- most likely too many messages at once: wait longer each time, then drop it
        ns.stats.refused, ns.lastRefusal = ns.stats.refused + 1, ok and tostring(result) or "error"
        m.tries = (m.tries or 0) + 1
        if m.tries >= 8 then table.remove(queue, 1) end
        After(2 * m.tries, Pump)
    end
end

local function Send(...)
    if not (C_ChatInfo and C_ChatInfo.SendAddonMessage) or not Shares() then return end
    queue[#queue + 1] = { text = table.concat({ ... }, ";") }
    if not pumping then Pump() end
end

---------------------------------------------------------------------------
-- Versions
---------------------------------------------------------------------------
-- "0.4.12" -> 0, 4, 12; nothing for a version that isn't one
local function Numbers(v)
    local a, b, c = tostring(v):match("^(%d%d?%d?)%.(%d%d?%d?)%.(%d%d?%d?)$")
    return tonumber(a) or 0, tonumber(b) or 0, tonumber(c) or 0
end

local function NewerVersion(v, than)
    local a, b, c = Numbers(v)
    local x, y, z = Numbers(than)
    if a ~= x then return a > x end
    if b ~= y then return b > y end
    return c > z
end

local function MyVersion() return tostring(ns.Version() or "0"):match("^[%d%.]+$") or "0" end

-- somebody runs a newer version than ours: say so, once for each version
local function SawVersion(v, protocol, who)
    if not NewerVersion(v, ns.newVersion or MyVersion()) then return end
    ns.newVersion = v
    if tonumber(protocol) > tonumber(VERSION) then
        ns.print_(who .. " has version " .. v .. ". Yours is " .. MyVersion() .. ", too old to share calendars with it: please update.")
    else
        ns.Notice(who .. " has version " .. v .. ". Yours is " .. MyVersion() .. ".")
    end
    if ns.Refresh then ns.Refresh() end
end

---------------------------------------------------------------------------
-- What we have
---------------------------------------------------------------------------
local function Listing()
    local out, list, cut = {}, ns.Current()
    for i, e in ipairs(list) do out[i] = e.id .. ":" .. string.format("%d", e.read) .. ":" .. e.hash end
    return table.concat(out, ","), cut
end

local function Digest()
    if not ns.db.server then return "0" end
    return ns.Hash(Listing() .. "^" .. string.format("%d", ns.db.full.at))
end

local function Hello()
    if pendingHello then pendingHello.off = true; pendingHello = nil end
    Send("H", VERSION, ns.db.server or "0", MyVersion(), Digest())
end

-- runs fn after a random wait, unless the returned table's .off is set by then
local function Later(lo, hi, fn)
    local t = {}
    After(lo + math.random() * (hi - lo), function() if not t.off then fn() end end)
    return t
end

local function SayHello() if not pendingHello then pendingHello = Later(1, 6, Hello) end end

-- sends a text in as many parts as it takes; the arguments after it are the message's first fields
local function SendParts(text, ...)
    local n = math.max(1, math.ceil(#text / PART))
    local head = table.concat({ ... }, ";")
    for i = 1, n do Send(head, i, n, text:sub((i - 1) * PART + 1, i * PART)) end
end

local function SendList()
    pendingList = nil
    if not ns.db.server then return end
    local full, digest = ns.db.full, Digest()
    local list, cut = Listing()
    lastList = { digest = digest, at = GetTime() }
    SendParts(string.format("%d,%d,%d,%d^", full.at, full.from, full.to, cut) .. list, "I", VERSION, ns.db.server, digest)
end

local function CancelList() if pendingList then pendingList.off = true; pendingList = nil end end

local function SendRaid(id)
    local e = ns.db.events[id]
    if not e or GetTime() < (busy[id] or 0) then return end
    SendParts(ns.Pack(e), "E", VERSION, ns.db.server, id, string.format("%d", e.read))
    busy[id] = GetTime() + #queue * GAP
end

---------------------------------------------------------------------------
-- Receiving
---------------------------------------------------------------------------
-- the game may give a sender with a surname, a realm, both or neither
local function IsMe(who)
    local c, realm = ns.Canon(who), ns.Canon(Ask(GetNormalizedRealmName) or Ask(GetRealmName) or "")
    for _, name in ipairs({ ns.MyName() or "", ns.FullName("player") or "", Ask(UnitName, "player") or "" }) do
        name = ns.Canon(name)
        if name ~= "" and (c == name or c == name .. realm) then return true end
    end
    return false
end

-- somebody else's whole list counts as ours once we have every raid in it
local function TryFull()
    if not pend then return end
    for id, x in pairs(pend.list) do
        local own = ns.db.events[id]
        if not x.gone and (not own or ns.Newer(x.read, x.hash, own.read, own.hash)) then return end
    end
    -- again: an old copy of a cancelled raid may have come in meanwhile
    ns.DropMissing(pend.list, pend.at, math.max(pend.from, pend.cut), pend.to)
    ns.SetFull(pend.at, pend.from, pend.to)
    pend = nil
end

-- asks for the raids that are wanted, and again for those that don't come
local function Fetch()
    fetching = false
    local now, ask, left = GetTime(), {}, false
    for id, w in pairs(wanted) do
        local own = ns.db.events[id]
        if own and not ns.Newer(w.read, w.hash, own.read, own.hash) then wanted[id] = nil
        elseif Locked() then w.at, left = now, true
        elseif now - math.max(w.at or -PATIENCE, heard[w.who] or -PATIENCE, coming[id] or -PATIENCE) < PATIENCE then left = true
        elseif w.tries >= TRIES then wanted[id] = nil   -- the next hello starts over
        else
            w.tries, w.at, left = w.tries + 1, now, true
            ask[w.who] = ask[w.who] or {}
            table.insert(ask[w.who], id)
        end
    end
    for who, ids in pairs(ask) do
        for i = 1, #ids, 6 do Send("W", VERSION, ns.db.server, table.concat(ids, ",", i, math.min(#ids, i + 5)), who) end
    end
    if left then fetching = true; After(5, Fetch) end
end

local function Want()
    if not next(wanted) then return end
    if not fetching then fetching = true; Later(1, 5, Fetch) end
end

-- nil when the text isn't a list, or has a time in the future: that would beat every real one
local function ReadList(text)
    local at, from, to, cut, rest = text:match("^(%d+),(%d+),(%d+),(%d+)^(.*)$")
    local t = { at = tonumber(at), from = tonumber(from), to = tonumber(to), cut = tonumber(cut), list = {} }
    local limit = Now() + 600
    if not at or t.at > limit then return nil end
    if rest ~= "" then
        for _, entry in ipairs(Split(rest, ",")) do
            local id, read, hash = entry:match("^(%d+):(%d+):(%x+)$")
            read = tonumber(read)
            if not id or read > limit then return nil end
            t.list[id] = { read = read, hash = hash }
        end
    end
    return t
end

-- do we have anything that's newer than in the list?
local function Ahead(t)
    if ns.db.full.at > t.at then return true end
    for _, e in ipairs((ns.Current())) do
        local x = t.list[e.id]
        if (not x and e.start >= t.cut) or (x and ns.Newer(e.read, e.hash, x.read, x.hash)) then return true end
    end
    return false
end

local function GotList(server, text, who)
    local t = ReadList(text)
    if not t then return end
    local db = ns.db
    if not db.server then
        if not next(t.list) then return end
        db.server, db.guild, first = server, db.guild or Guild(), who
    end
    if t.at > 0 and t.at >= db.full.at then
        ns.DropMissing(t.list, t.at, math.max(t.from, t.cut), t.to)
        if t.at > db.full.at and (not pend or t.at > pend.at) then pend = t end
    end
    for id, x in pairs(t.list) do
        local own, w = db.events[id], wanted[id]
        if own and own.hash == x.hash then
            -- the same raid, read again later: nothing in it needs sending
            if x.read > own.read then own.read, own.source, db.fetched = x.read, who, math.max(db.fetched, x.read) end
        elseif (not own or ns.Newer(x.read, x.hash, own.read, own.hash))
            and (not w or ns.Newer(x.read, x.hash, w.read, w.hash)) then
            wanted[id] = { read = x.read, hash = x.hash, who = who, tries = 0 }
        end
    end
    TryFull()
    Want()
    if not Ahead(t) then CancelList()
    elseif not pendingList and (lastList.digest ~= Digest() or GetTime() - lastList.at > REPEAT) then
        pendingList = Later(1, 8, SendList)
    end
    if ns.Refresh then ns.Refresh() end
end

local function GotRaid(id, read, text, who)
    local e = ns.Unpack(text)
    if not e or e.id ~= id or not ns.db.server then return end
    if not ns.Put(e, read, who) and not ns.db.events[id] then   -- cancelled, by what we know
        wanted[id] = nil
        if pend and pend.list[id] then pend.list[id].gone = true end
    end
    TryFull()
    if first then
        ns.Notice("Got the guild's raid calendar from " .. first .. ". /almanac shows it.")
        first = nil
    end
    if ns.Refresh then ns.Refresh() end
end

-- puts the parts of a text together. Returns it when this was the last one missing.
local function Join(key, i, n, part)
    i, n = tonumber(i), tonumber(n)
    if not i or not n or n < 1 or n > MAX_PARTS or i < 1 or i > n then return nil end
    local now = GetTime()
    for k, w in pairs(waiting) do if now - w.at > 300 then waiting[k] = nil end end
    local w = waiting[key]
    if not w or w.n ~= n then w = { n = n, got = 0, parts = {} }; waiting[key] = w end
    w.at = now
    if not w.parts[i] then w.parts[i] = part; w.got = w.got + 1 end
    if w.got < n then return nil end
    waiting[key] = nil
    return table.concat(w.parts)
end

local function GotHello(server, version, digest)
    local mine = Digest()
    local older = NewerVersion(MyVersion(), version)
    if digest == mine then
        agreed = GetTime()
        if pendingHello and not older then pendingHello.off = true; pendingHello = nil end   -- somebody said it for us
    elseif not ns.db.server then SayHello()        -- they'll list what they have
    elseif not pendingList then pendingList = Later(1, 8, SendList) end
    ns.TellLinks()
    if older then SayHello() end                   -- so that they hear there's a newer version
end

-- who in the guild the addon has heard from, for /almanac heard
local REMEMBER = 30 * 86400
local function Note(who, version)
    local all = ns.db.heard
    local h = all[who] or { n = 0 }
    h.t, h.n, h.v = Now(), h.n + 1, version or h.v
    all[who] = h
end

function ns.PrintHeard()
    local all, list = ns.db.heard, {}
    for who, h in pairs(all) do
        if Now() - h.t > REMEMBER then all[who] = nil else list[#list + 1] = who end
    end
    if not Shares() then ns.print_("Sharing is off, or this isn't the calendar's guild: nobody is listened to.") end
    if #list == 0 then ns.print_("Nobody else's Raid Almanac has been heard from yet."); return end
    table.sort(list, function(a, b) if all[a].t ~= all[b].t then return all[a].t > all[b].t end return a < b end)
    ns.print_("Heard from " .. #list .. (#list == 1 and " guild member:" or " guild members:"))
    for i = 1, math.min(20, #list) do
        local h = all[list[i]]
        ns.print_(string.format("%s: %s (%s), %s%d message%s", ns.Safe(list[i]), ns.Ago(h.t), date("%a %H:%M", h.t),
            h.v and "version " .. h.v .. ", " or "", h.n, h.n == 1 and "" or "s"))
    end
end

local function Receive(prefix, text, channel, who)
    prefix, text, channel, who = Plain(prefix), Plain(text), Plain(channel), Plain(who)
    if prefix ~= PREFIX or channel ~= "GUILD" or type(text) ~= "string" or type(who) ~= "string" then return end
    if IsMe(who) or not Shares() then return end
    local kind, protocol, server, rest = text:match("^(%u);(%d+);(%d+);(.*)$")
    if not kind then return end
    local version, digest
    if kind == "H" then
        version, digest = rest:match("^([%d%.]+);(%x+)")
        if not version then return end
        Note(who, version)
        SawVersion(version, protocol, ns.Safe(who))
        if protocol ~= VERSION then
            if tonumber(protocol) < tonumber(VERSION) then SayHello() end
            return
        end
    else
        Note(who)
        if protocol ~= VERSION then return end
    end
    local db = ns.db
    ns.stats.received = ns.stats.received + 1
    if server ~= "0" and db.server and server ~= db.server then return end

    if kind == "H" then GotHello(server, version, digest)
    elseif kind == "I" and server ~= "0" then
        local theirs, i, n, part = rest:match("^(%x+);(%d+);(%d+);(.*)$")
        if not theirs then return end
        if theirs == Digest() then CancelList() end   -- it says what ours would
        local all = Join("I" .. who .. theirs, i, n, part)
        if all then GotList(server, all, who) end
    elseif kind == "W" then
        local ids, target = rest:match("^([%d,]+);(.+)$")
        if not ids then return end
        local me = IsMe(target)
        for id in ids:gmatch("%d+") do
            coming[id] = GetTime()
            if me and server == db.server then SendRaid(id) end
        end
    elseif kind == "E" then
        local id, read, i, n, part = rest:match("^(%d+);(%d+);(%d+);(%d+);(.*)$")
        read = tonumber(read)
        if not id or read > Now() + 600 then return end
        heard[who], coming[id] = GetTime(), GetTime()
        local all = Join("E" .. who .. ";" .. id .. ";" .. read, i, n, part)
        if all then GotRaid(id, read, all, who) end
    elseif kind == "Q" or kind == "N" or kind == "G" then
        ns.ReceiveMatch(kind, who, rest:match("^%d+;?(.*)$") or "")
    elseif kind == "A" then
        ns.ReceiveLinks(rest:match("^%d+;([%d,]+)$") or "")
    end
end

---------------------------------------------------------------------------
-- Which guild it's for. Your own copy is never sent anywhere until you've said so.
---------------------------------------------------------------------------
function ns.BindGuild()
    local guild = Guild()
    if not guild then ns.print_("You're not in a guild."); return end
    if ns.db.guild and ns.db.guild ~= guild then ns.db.matches, ns.db.leaders, ns.db.heard = {}, nil, {} end   -- other people
    ns.db.guild, ns.db.share = guild, true
    ns.print_("The calendar is shared with <" .. ns.Safe(guild) .. ">.")
    Hello()
end

-- Asked in a window of our own. The game's popups (StaticPopupDialogs, StaticPopup_Show) are gone through at every press
-- of Escape, just before the game stops a spell being cast: what an addon has touched there can make the game refuse that,
-- with an error in the addon's name.
local question
function ns.AskShare(guild)
    if not question then
        local f = ns.Style.Window("RaidAlmanacShare", 340, 128, 0.96)
        f:SetPoint("TOP", 0, -160); f:SetFrameStrata("DIALOG")
        f:SetScript("OnDragStart", f.StartMoving)
        f:SetScript("OnDragStop", f.StopMovingOrSizing)
        f.title:SetPoint("TOPLEFT", 14, -12); f.title:SetText("Share this raid calendar?")
        f.text = ns.Style.Text(f)
        f.text:SetPoint("TOPLEFT", 14, -38); f.text:SetWidth(312)
        local function Button(label, x, onClick)
            local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
            b:SetSize(100, 22); b:SetPoint("BOTTOM", x, 12); b:SetText(label)
            b:SetScript("OnClick", function() f:Hide(); onClick() end)
            return b
        end
        f.yes = Button(YES or "Yes", -56, function() ns.BindGuild() end)
        f.no = Button(NO or "No", 56, function()
            ns.db.share = false
            ns.print_("Not shared. /almanac guild shares it after all.")
        end)
        question = f
    end
    question.text:SetText("Members of <" .. ns.Safe(guild) .. "> who run Raid Almanac get the raids and who signed up. "
        .. "Close this to be asked again next time.")
    question:Show()
end

function ns.SyncNow()
    if not Guild() then ns.print_("You're not in a guild."); return end
    if not ns.db.share then ns.print_("Sharing is off. /almanac share on turns it on."); return end
    if not Shares() then
        ns.print_(ns.db.guild and ("This calendar belongs to <" .. ns.Safe(ns.db.guild) .. ">, not to your guild.")
            or "Say who the calendar is for first: /almanac guild")
        return
    end
    Hello()
    ns.print_("Comparing calendars with the guild.")
end

function ns.StartSync()
    if C_ChatInfo then Ask(C_ChatInfo.RegisterAddonMessagePrefix, PREFIX) end
    -- the guild isn't known right at login, and everyone logging in at once shouldn't all speak at once
    After(8 + math.random() * 7, function()
        local guild = Guild()
        if ns.db.server and not ns.db.guild and ns.db.share and guild then
            ns.AskShare(guild)
        else
            Hello()
        end
    end)
    -- and now and then while playing, in case a message was missed. Not when somebody else just said the same.
    local function Beat()
        if not agreed or GetTime() - agreed > BEAT / 2 then Hello() end
        After(BEAT * (1 + math.random() / 2), Beat)
    end
    After(BEAT * (1 + math.random() / 2), Beat)
end

-- for Match.lua: a message with the fields they all have
function ns.Send(kind, ...) Send(kind, VERSION, ns.db.server or "0", ...) end

ns.Receive, ns.Hello, ns.Shares, ns.Digest, ns.Later, ns.NewerVersion = Receive, Hello, Shares, Digest, Later, NewerVersion
