-- Raid Almanac: raids known only by their link so far.
--
-- raid-helper lets anybody read a raid whose id they know, without a key. So anyone can paste a raid's link in the game:
-- its id goes to the guild, the sync tool of whoever has one reads the raid, and from there it's shared like any other.
-- An addon can't write files or read websites, but the game saves its variables at every /reload and logout, and the tool
-- reads the ids from there (db.follow).

local _, ns = ...
local Now = ns.Now

local KEEP = 14 * 86400   -- how long an id nobody could read is kept
local MOST = 30           -- ids waiting at once: enough for a guild, and somebody sending rubbish can't fill the list
local QUIET = 60          -- seconds before the same ids are sent again
local READ = 660          -- seconds the sync tool gets to read an id: it looks every 10 minutes with --watch 10

local told = -QUIET       -- when they were last sent, by anybody
local pending

-- the ids still waiting, as "id,id"
local function Waiting()
    local out, links = {}, ns.db.toRead
    for id, t in pairs(links) do
        if ns.db.events[id] or Now() - t > KEEP then links[id] = nil else out[#out + 1] = id end
    end
    table.sort(out)
    return out
end

local function Tell()
    pending = nil
    local ids = Waiting()
    if #ids == 0 then return end
    told = GetTime()
    for i = 1, #ids, 9 do ns.Send("A", "0", table.concat(ids, ",", i, math.min(#ids, i + 8))) end
end

-- somebody said hello: they may be the one with the tool
function ns.TellLinks()
    if pending or #Waiting() == 0 then return end
    local wait = math.max(0, told + QUIET - GetTime())
    pending = ns.Later(wait + 2, wait + 10, Tell)
end

local function Keep(id)
    if #id < 15 or #id > 20 or ns.db.events[id] or ns.db.toRead[id] or #Waiting() >= MOST then return false end
    ns.db.toRead[id] = Now()
    return true
end

function ns.ReceiveLinks(text)
    local heard = {}
    for id in text:gmatch("%d+") do heard[id] = true; Keep(id) end
    -- said for us, when nothing of ours is missing
    for _, id in ipairs(Waiting()) do if not heard[id] then return end end
    told = GetTime()
    if pending then pending.off = true; pending = nil end
end

-- the sync tool's file is only there for those who run it
local function HasTool() return type(RaidAlmanacImport) == "table" end

-- a raid's raid-helper link, or its Discord message link: the id is the last number in both. Returns true, or false and why.
function ns.AddLink(text)
    local id
    for n in text:gmatch("%d+") do if #n >= 15 and #n <= 20 then id = n end end
    if not id or text:lower():find("/calendar/", 1, true) then
        return false, "That isn't a raid's link. Use the raid's raid-helper link, or Copy Message Link on its post in Discord."
    end
    if ns.db.events[id] then return false, "That raid is on the calendar already: " .. ns.Describe(ns.db.events[id]) end
    if not Keep(id) and not ns.db.toRead[id] then return false, "Too many raids are waiting to be read already." end
    if ns.Shares() then Tell() end
    if HasTool() then ns.db.nudged[id] = ns.db.nudged[id] or 1 end   -- the answer below says it already
    return true, HasTool() and "Added. Type /reload, run your sync tool, then /reload again to see it."
        or "Added. It shows up once a guild member with the sync tool has read it."
end

-- what the tool should read: "server;id,id,...". Raids that are over don't change any more.
function ns.SaveFollow()
    local ids, since = Waiting(), Now() - 86400
    for id, e in pairs(ns.db.events) do if e.start > since then ids[#ids + 1] = id end end
    table.sort(ids)
    ns.db.follow = (ns.db.server or "0") .. ";" .. table.concat(ids, ",")
end

---------------------------------------------------------------------------
-- Reminders to /reload, for whoever has the sync tool: once so that the tool can see a new id, and once more when it has
-- had time to read the raid. Each is given once a raid, and never in a fight or an instance.
---------------------------------------------------------------------------
local since, written = 0, {}   -- when this session began, and the ids the game had saved by then

local function Nudge(title, line)
    ns.Banner(title, line)
    ns.Notice(title .. ". " .. line)
end

local function CheckNudges()
    local nudged, waits = ns.db.nudged, {}
    local new, ready = {}, {}
    for _, id in ipairs(Waiting()) do
        waits[id] = true
        if not written[id] then
            if not nudged[id] then new[#new + 1] = id end
        elseif nudged[id] ~= 2 and GetTime() - since >= READ then ready[#ready + 1] = id end
    end
    for id in pairs(nudged) do if not waits[id] then nudged[id] = nil end end
    if not HasTool() or ns.Ask(InCombatLockdown) or ns.Ask(IsInInstance) then return end
    if #new > 0 then
        for _, id in ipairs(new) do nudged[id] = 1 end
        Nudge(#new == 1 and "A guild member added a raid" or "Guild members added " .. #new .. " raids",
            "Type /reload so your sync tool can read " .. (#new == 1 and "it" or "them"))
    elseif #ready > 0 then
        for _, id in ipairs(ready) do nudged[id] = 2 end
        Nudge(#ready == 1 and "A raid is waiting to be loaded" or #ready .. " raids are waiting to be loaded",
            "If your sync tool is running, type /reload to see " .. (#ready == 1 and "it" or "them"))
    end
end

function ns.StartNudges()
    since = GetTime()
    for _, id in ipairs(Waiting()) do written[id] = true end
    local function Loop()
        pcall(CheckNudges)
        ns.After(20, Loop)
    end
    ns.After(20, Loop)
end

---------------------------------------------------------------------------
-- The window to paste a link in
---------------------------------------------------------------------------
local win
function ns.OpenAdd()
    if not win then
        win = ns.Style.Window("RaidAlmanacAdd", 360, 112, 0.96)
        win:SetPoint("CENTER", 0, 120); win:SetFrameStrata("DIALOG")
        win:SetScript("OnDragStart", win.StartMoving)
        win:SetScript("OnDragStop", win.StopMovingOrSizing)
        win.title:SetPoint("TOPLEFT", 14, -12); win.title:SetText("Add a raid by its link")
        win.box = CreateFrame("EditBox", nil, win, "InputBoxTemplate")
        win.box:SetSize(326, 20); win.box:SetPoint("TOPLEFT", 20, -38); win.box:SetAutoFocus(false)
        win.say = ns.Style.Text(win)
        win.say:SetPoint("TOPLEFT", 14, -66); win.say:SetWidth(332)
        win.box:SetScript("OnEnterPressed", function(self)
            local ok, say = ns.AddLink(self:GetText())
            win.say:SetText(ns.Safe(say))
            if ok then self:SetText("") end
        end)
        win.box:SetScript("OnEscapePressed", function() win:Hide() end)
    end
    win.say:SetText("Paste the raid's raid-helper link, or Copy Message Link from its post in Discord, and press Enter.")
    win.box:SetText("")
    win:Show()
    win.box:SetFocus()
end
