-- Raid Almanac: the alerts before a raid starts, and the message at login that says what's next.

local _, ns = ...
local Now, After, Safe = ns.Now, ns.After, ns.Safe

local EVERY = 20   -- seconds between looks at the clock

-- "in 25 minutes", "in 3 hours", "in 2 days"
local function In(seconds)
    local m = math.max(1, math.floor(seconds / 60 + 0.5))
    local function Say(n, word) return string.format("in %d %s%s", n, word, n == 1 and "" or "s") end
    if m == 60 then return Say(1, "hour") end
    if m < 90 then return Say(m, "minute") end
    if m < 36 * 60 then return Say(math.floor(m / 60 + 0.5), "hour") end
    return Say(math.floor(m / 1440 + 0.5), "day")
end

-- how long ago a time was
local function Ago(t)
    local seconds = math.max(0, Now() - t)
    return seconds < 90 and "just now" or (In(seconds):gsub("^in ", "") .. " ago")
end

local function Answer(e)
    local answer, coming = ns.MyAnswer(e)
    if not answer then return "|cffff8866you haven't signed up|r" end
    return coming and "|cff66dd77you're signed up|r" or ("|cffffcc55you're down as " .. answer .. "|r")
end

local function Describe(e)
    local _, going = ns.Roster(e)
    return string.format("%s %s (%s), %d coming, %s", Safe(e.title), In(e.start - Now()), date("%a %H:%M", e.start), going,
        Answer(e))
end

---------------------------------------------------------------------------
-- The alert in the middle of the screen
---------------------------------------------------------------------------
local banner

local function Banner(title, line)
    if not banner then
        banner = CreateFrame("Frame", "RaidAlmanacAlert", UIParent)
        banner:SetSize(700, 60); banner:SetPoint("TOP", 0, -180); banner:SetFrameStrata("HIGH")
        banner.title = banner:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
        banner.title:SetPoint("TOP"); banner.title:SetTextColor(1, 0.72, 0.25)
        banner.line = banner:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
        banner.line:SetPoint("TOP", banner.title, "BOTTOM", 0, -4)
    end
    banner.title:SetText(title); banner.line:SetText(line)
    banner:Show()
    local mine = {}
    banner.now = mine
    After(8, function() if banner.now == mine then banner:Hide() end end)
end

local function Alert(e)
    local db = ns.db
    local _, going = ns.Roster(e)
    local on = ns.CountOnline(e)
    Banner(Safe(e.title) .. " " .. In(e.start - Now()), string.format("%d of %d online, %s", on, going, Answer(e)))
    if db.sound and PlaySound then
        pcall(PlaySound, SOUNDKIT and SOUNDKIT.READY_CHECK or 8960)
    end
end

---------------------------------------------------------------------------
-- When. Each raid has the alerts in db.alerts (minutes before the start). Logging in late gives only the one that's
-- due now, not those that were missed. Only for raids you're down for: not those you haven't signed up for, or said
-- you'll miss. They're on your own screen only, never in chat.
---------------------------------------------------------------------------
local function Check()
    local db, now = ns.db, Now()
    for key, a in pairs(db.alerted) do if a.start < now - 86400 then db.alerted[key] = nil end end
    local first = 0
    for _, m in ipairs(db.alerts) do first = math.max(first, m) end
    for _, e in ipairs(ns.Upcoming()) do
        local left = e.start - now
        if left > first * 60 then break end
        local due
        for _, m in ipairs(db.alerts) do if left <= m * 60 and (not due or m < due) then due = m end end
        local key = e.id .. ":" .. e.start   -- a raid that's moved is announced again
        local was = db.alerted[key]
        if due and (not was or due < was.m) then
            db.alerted[key] = { start = e.start, m = due }
            local answer = ns.MyAnswer(e)
            if answer and answer ~= "Absent" then Alert(e) end
        end
    end
end

-- "60 30 15" -> the alerts at those minutes; nil when there's no number in it
function ns.SetAlerts(text)
    local list, seen = {}, {}
    for n in text:gmatch("%d+") do
        n = math.min(1440, tonumber(n))
        if n > 0 and not seen[n] then seen[n] = true; list[#list + 1] = n end
    end
    if #list == 0 and not text:find("%d") and text ~= "off" then return nil end
    table.sort(list, function(a, b) return a > b end)
    while #list > 6 do table.remove(list, 1) end
    ns.db.alerts = list
    return list
end

-- one of them on or off, for the settings
function ns.HasAlert(m)
    for _, x in ipairs(ns.db.alerts) do if x == m then return true end end
    return false
end
function ns.SwitchAlert(m, on)
    local keep = on and { m } or {}
    for _, x in ipairs(ns.db.alerts) do if x ~= m then keep[#keep + 1] = x end end
    ns.SetAlerts(#keep > 0 and table.concat(keep, " ") or "off")
end

-- what one looks like: for the next raid, or made up when there's none
function ns.PreviewAlert()
    local e = ns.Upcoming()[1]
    if e then Alert(e) else Banner("Molten Core in 15 minutes", "31 of 40 online, " .. "|cff66dd77you're signed up|r") end
end

local function Loop()
    pcall(Check)
    After(EVERY, Loop)
end

function ns.StartReminders()
    local nextUp = ns.Upcoming()[1]
    if nextUp then ns.Notice("Next: " .. Describe(nextUp)) end
    After(EVERY, Loop)
end

ns.In, ns.Ago, ns.Describe, ns.CheckReminders, ns.Banner = In, Ago, Describe, Check, Banner
