-- Raid Almanac: the window. The month on the left, and on the right the chosen day's raid with everyone who signed up.

local _, ns = ...
local ACCENT, LABEL, FAINT, PAD, WHITE = ns.ACCENT, ns.LABEL, ns.FAINT, ns.PAD, ns.WHITE
local Text, Line, TextButton = ns.Style.Text, ns.Style.Line, ns.Style.TextButton
local Now, Safe = ns.Now, ns.Safe

local CELL_W, CELL_H, GAP = 78, 78, 2
local GRID_W = 7 * (CELL_W + GAP) - GAP
local SIDE_W = 270
local WIDTH = PAD + GRID_W + PAD + SIDE_W + PAD
local TOP = 62                       -- where the grid starts
local HEIGHT = TOP + 6 * (CELL_H + GAP) + 30
local SIDE_X = PAD + GRID_W + PAD
local ROW_H, GROUP_GAP = 17, 9       -- a line of the sign-up list, and the space above each group but the first
local LIST_BOTTOM = HEIGHT - 32      -- where the list has to end
local ROWS = math.floor((LIST_BOTTOM - 124) / ROW_H)   -- the most lines there's ever room for
local TABS = 4                       -- raids on one day that can be chosen between

local win
local month                          -- { year, month } shown
local day, eventId                   -- the chosen day's key, and the raid chosen on it
local scroll = 0

---------------------------------------------------------------------------
-- Names in class colours
---------------------------------------------------------------------------
-- Many raid-helper templates, WoW Forever's too, have Tank, Melee, Ranged and Healer where the class would be. The spec
-- tells the class. From the table in raid-helper.xyz's own script (December 2026), with the classes Forever has.
local SPECS = {
    WARRIOR = "Arms Fury Protection", PALADIN = "Holy1 Retribution Protection1 Shockadin",
    HUNTER = "Beastmastery Marksmanship Survival", ROGUE = "Assassination Combat Subtlety",
    PRIEST = "Holy Discipline Shadow Smite", SHAMAN = "Enhancement Elemental Restoration1",
    MAGE = "Arcane Fire Frost", WARLOCK = "Demonology Destruction Affliction",
    DRUID = "Balance Feral Guardian Restoration",
}
local CLASS_OF = {}
for class, specs in pairs(SPECS) do
    for spec in specs:gmatch("%S+") do CLASS_OF[spec] = class end
end

-- "MAGE" for a sign-up, nil when neither its class nor its spec says
local function ClassOf(s)
    local class = s.class:upper():gsub("[%s_]", "")
    return SPECS[class] and class or CLASS_OF[s.spec]
end

local function ClassColor(s)
    local colors = RAID_CLASS_COLORS
    if not colors then return 1, 1, 1 end
    local c = colors[ClassOf(s) or ""]
    if c then return c.r, c.g, c.b end
    return 0.85, 0.85, 0.85
end

-- "Protection1" -> "Protection", "Beast_Mastery" -> "Beast Mastery"
local function Spec(s) return Safe((s.spec:gsub("%d+$", ""):gsub("_", " "))) end

-- the dot before a name; none for somebody who isn't matched to a character
local DOT = { group = { 0.3, 0.75, 1 }, online = { 0.3, 0.9, 0.4 }, offline = { 0.45, 0.46, 0.5 } }
local SAY = { group = "In your group", online = "Online", offline = "Offline", unknown = "Not matched to a character" }

-- "2 of 3 online": green when that's everybody, red when it's nobody, yellow in between
local function CountColor(on, n)
    if on >= n then return 0.4, 0.87, 0.47 end
    if on == 0 then return 1, 0.35, 0.35 end
    return 1, 0.96, 0.4   -- well away from the headings' orange
end

---------------------------------------------------------------------------
-- The right side: one raid
---------------------------------------------------------------------------
-- how many of the lines from the one after "from" fit in the height
local function Fit(lines, from, height)
    local y, n = 0, 0
    for i = from + 1, #lines do
        y = y + ROW_H + (lines[i].head and n > 0 and GROUP_GAP or 0)
        if y > height or n == ROWS then break end
        n = n + 1
    end
    return n
end

local function RefreshSide(list)
    local e
    for _, x in ipairs(list) do if x.id == eventId then e = x end end
    e = e or list[1]
    eventId = e and e.id
    for i, tab in ipairs(win.tabs) do
        local x = #list > 1 and list[i]
        tab:SetShown(x and true or false)
        if x then
            tab.id = x.id
            tab.text:SetText(date("%H:%M", x.start))
            tab.text:SetTextColor(unpack(x.id == eventId and { 1, 1, 1 } or ACCENT))
        end
    end

    local lines, top = {}, 104   -- top: where the line with the counts goes, lower when there's a description
    if e then
        local groups, going = ns.Roster(e)
        win.name:SetText(Safe(e.title))
        local ends = e.stop > e.start and date(" to %H:%M", e.stop) or ""
        win.when:SetText(date("%A %d %B, %H:%M", e.start) .. ends)
        win.leader:SetText(e.leader ~= "" and "Led by " .. Safe(e.leader) or "")
        -- many raids have their title as the description too
        local desc = strtrim(e.desc) ~= strtrim(e.title) and strtrim(e.desc) or ""
        win.desc:SetText(Safe(desc))
        if desc ~= "" then top = 134 end
        local answer, coming = ns.MyAnswer(e)
        win.count:SetText(going .. " coming, " .. ns.CountOnline(e) .. " online" .. (e.start > Now() and ", " .. ns.In(e.start - Now()) or ""))
        win.mine:SetText(not answer and "Not signed up" or coming and "Signed up" or answer)
        if coming then win.mine:SetTextColor(0.4, 0.87, 0.47)
        elseif answer then win.mine:SetTextColor(1, 0.8, 0.33)
        else win.mine:SetTextColor(FAINT[1], FAINT[2], FAINT[3]) end
        for _, g in ipairs(groups) do
            local head = { head = Safe(g.name), n = #g.people, on = 0 }
            lines[#lines + 1] = head
            for _, s in ipairs(g.people) do
                local status = ns.Presence(s).status
                if status == "online" or status == "group" then head.on = head.on + 1 end
                lines[#lines + 1] = { signup = s, status = status }
            end
        end
    else
        win.name:SetText(day == ns.DayKey(Now()) and "No raid today" or "No raid this day")
        local nextUp = ns.Upcoming()[1]
        win.when:SetText(nextUp and "Next: " .. Safe(nextUp.title) .. ", " .. date("%a %d %b %H:%M", nextUp.start) or "")
        win.leader:SetText(""); win.desc:SetText(""); win.count:SetText(""); win.mine:SetText("")
    end

    win.count:SetPoint("TOPLEFT", SIDE_X, -top)
    win.mine:SetPoint("TOPRIGHT", -PAD, -top)
    win.list:SetPoint("TOPLEFT", SIDE_X, -(top + 22))
    local height = LIST_BOTTOM - top - 22
    win.list:SetHeight(height)
    -- no further down than it takes to see the last line
    local last = 0
    while last + Fit(lines, last, height) < #lines do last = last + 1 end
    scroll = math.max(0, math.min(scroll, last))
    local fits, y = Fit(lines, scroll, height), 0
    for i, row in ipairs(win.rows) do
        local l = i <= fits and lines[i + scroll] or nil
        row:SetShown(l and true or false)
        if l then
            if l.head and i > 1 then y = y + GROUP_GAP end
            row:SetPoint("TOPLEFT", 0, -y)
            row.left:SetPoint("LEFT", l.head and 0 or 14, 0)
            y = y + ROW_H
        end
        row.rule:SetShown(l and l.head and true or false)
        local dot = l and l.status and DOT[l.status]
        row.signup = l and l.signup or false
        row.dot:SetShown(dot and true or false)
        if dot then row.dot:SetColorTexture(dot[1], dot[2], dot[3], 1) end
        if not l then
            row.left:SetText(""); row.right:SetText("")
        elseif l.head then
            row.left:SetText(l.head); row.left:SetTextColor(ACCENT[1], ACCENT[2], ACCENT[3])
            row.right:SetText(l.on .. " of " .. l.n .. " online")
            -- nobody is waiting for those who said they won't come
            if l.head == "Absent" then row.right:SetTextColor(LABEL[1], LABEL[2], LABEL[3])
            else row.right:SetTextColor(CountColor(l.on, l.n)) end
        else
            row.left:SetText(Safe(l.signup.name)); row.left:SetTextColor(ClassColor(l.signup))
            row.right:SetText(Spec(l.signup)); row.right:SetTextColor(LABEL[1], LABEL[2], LABEL[3])
        end
    end
    local more = #lines - fits - scroll
    win.more:SetText(more > 0 and more .. " more: scroll down" or "")
    return e
end

---------------------------------------------------------------------------
-- The month
---------------------------------------------------------------------------
-- How old what we know of a raid is, and whether that's too old: sign-ups change most in the last day.
local function Age(e)
    local db = ns.db
    if not db.server then return "No calendar yet. It comes from a guild member who has it, or from the sync tool (see the README)." end
    local read = e and e.read or db.fetched
    local ago = math.max(0, Now() - read)
    local when = ago < 90 and "just now" or (ns.In(ago):gsub("^in ", "") .. " ago")
    local text = (e and "This raid was read " or "raid-helper was read ") .. when
    if e then text = text .. (e.source and ", from " .. Safe(e.source) or ", by your sync tool") end
    local old = e and e.start > Now() and ago > (e.start - Now() < 86400 and 2 * 3600 or 86400)
    -- those who have the tool can do something about it
    if old and type(RaidAlmanacImport) == "table" then text = text .. ". Run the tool, then Reload." end
    return text, old
end

local function Refresh()
    if not win or not win:IsShown() then return end
    local days, today = ns.ByDay(), ns.DayKey(Now())
    -- midday, so that a clock change can't move a day into its neighbour
    local first = time({ year = month.year, month = month.month, day = 1, hour = 12 })
    win.month:SetText(date("%B %Y", first))
    local before = date("*t", first).wday - (ns.db.monday and 2 or 1)   -- days of the month before in the first row
    if before < 0 then before = before + 7 end
    for i, c in ipairs(win.cells) do
        local t = time({ year = month.year, month = month.month, day = i - before, hour = 12 })
        local d = date("*t", t)
        c.key = date("%Y-%m-%d", t)
        local list, inMonth = days[c.key] or {}, d.month == month.month
        c.list = list
        c.num:SetText(d.day)
        c.num:SetTextColor(unpack(c.key == today and ACCENT or LABEL))
        for n, l in ipairs(c.lines) do
            local e = list[n]
            if n == #c.lines and #list > n then l:SetText("+" .. (#list - n + 1) .. " more")
            else l:SetText(e and date("%H:%M ", e.start) .. Safe(e.title) or "") end
            local answer, coming
            if e then answer, coming = ns.MyAnswer(e) end
            if coming then l:SetTextColor(0.4, 0.87, 0.47)
            elseif answer then l:SetTextColor(1, 0.8, 0.33)
            else l:SetTextColor(0.9, 0.9, 0.92) end
        end
        c:SetAlpha(inMonth and 1 or 0.4)
        if c.key == day then c.bg:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 0.25)
        else c.bg:SetColorTexture(1, 1, 1, #list > 0 and 0.12 or 0.04) end
    end
    for i, h in ipairs(win.heads) do
        -- 1 January 2023 was a Sunday
        h:SetText(date("%a", time({ year = 2023, month = 1, day = i + (ns.db.monday and 1 or 0), hour = 12 })))
    end
    local text, old = Age(RefreshSide(days[day] or {}))
    win.age:SetText(text)
    win.age:SetTextColor(unpack(old and { 1, 0.96, 0.4 } or FAINT))
    win.update:SetText(ns.newVersion and "Version " .. ns.newVersion .. " is out" or "")
end
ns.Refresh = Refresh

local function Show(t)
    local d = date("*t", t)
    month = { year = d.year, month = d.month }
    day, scroll = ns.DayKey(t), 0
end

local function Turn(by)
    local d = date("*t", time({ year = month.year, month = month.month + by, day = 1, hour = 12 }))
    month = { year = d.year, month = d.month }
    Refresh()
end

---------------------------------------------------------------------------
-- Building it
---------------------------------------------------------------------------
local function BuildCells()
    win.heads, win.cells = {}, {}
    for i = 1, 7 do
        local h = Line(win, "GameFontNormalSmall", CELL_W, LABEL, "CENTER")
        h:SetPoint("TOPLEFT", PAD + (i - 1) * (CELL_W + GAP), -(TOP - 15))
        win.heads[i] = h
    end
    for i = 1, 42 do
        local c = CreateFrame("Button", nil, win)
        c:SetSize(CELL_W, CELL_H)
        c:SetPoint("TOPLEFT", PAD + ((i - 1) % 7) * (CELL_W + GAP), -(TOP + math.floor((i - 1) / 7) * (CELL_H + GAP)))
        c.bg = c:CreateTexture(nil, "BACKGROUND"); c.bg:SetAllPoints()
        c.num = Text(c, "GameFontNormalSmall"); c.num:SetPoint("TOPLEFT", 4, -3)
        c.lines = {}
        for n = 1, 4 do
            c.lines[n] = Line(c, "GameFontHighlightSmall", CELL_W - 6)
            c.lines[n]:SetPoint("TOPLEFT", 4, -4 - n * 14)
        end
        c:SetHighlightTexture(WHITE)
        local glow = c:GetHighlightTexture()
        if glow then glow:SetAlpha(0.08) end
        c:SetScript("OnClick", function(self) day, eventId, scroll = self.key, nil, 0; Refresh() end)
        c:SetScript("OnEnter", function(self)
            if not self.list or #self.list == 0 then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            for _, e in ipairs(self.list) do
                local _, going = ns.Roster(e)
                GameTooltip:AddDoubleLine(date("%H:%M  ", e.start) .. Safe(e.title), going .. " coming", 1, 1, 1, 0.8, 0.8, 0.8)
            end
            GameTooltip:Show()
        end)
        c:SetScript("OnLeave", function() GameTooltip:Hide() end)
        win.cells[i] = c
    end
end

local function BuildSide()
    local function At(font, y, color, width)
        local t = Line(win, font, width or SIDE_W, color)
        t:SetPoint("TOPLEFT", SIDE_X, y)
        return t
    end
    win.name = At("GameFontNormalLarge", -44, { 1, 1, 1 })
    win.when = At("GameFontHighlightSmall", -64, { 0.9, 0.9, 0.92 })
    win.leader = At("GameFontNormalSmall", -78, LABEL)
    win.desc = Text(win, "GameFontNormalSmall")
    win.desc:SetPoint("TOPLEFT", SIDE_X, -94); win.desc:SetSize(SIDE_W, 28)
    win.desc:SetTextColor(LABEL[1], LABEL[2], LABEL[3])
    if win.desc.SetJustifyV then win.desc:SetJustifyV("TOP") end
    win.count = At("GameFontHighlightSmall", -104, nil, SIDE_W - 90)
    win.mine = Line(win, "GameFontHighlightSmall", 90, nil, "RIGHT")
    win.mine:SetPoint("TOPRIGHT", -PAD, -104)

    win.tabs = {}
    for i = 1, TABS do
        local tab = TextButton(win, "", 44, "This raid", "Several raids start this day: show the one at this time.", function(self)
            eventId, scroll = self.id, 0
            Refresh()
        end)
        tab:SetPoint("TOPLEFT", SIDE_X + (i - 1) * 48, -24)
        win.tabs[i] = tab
    end

    -- darker than the rest, so that the names can be read with the world showing through
    local shade = win:CreateTexture(nil, "BACKGROUND")
    shade:SetColorTexture(0, 0, 0, 0.35)
    shade:SetPoint("TOPLEFT", SIDE_X - PAD / 2, -40); shade:SetPoint("BOTTOMRIGHT", -PAD / 2, 28)

    -- RefreshSide puts the list and its lines in their places
    local list = CreateFrame("Frame", nil, win)
    list:SetPoint("TOPLEFT", SIDE_X, -126); list:SetSize(SIDE_W, ROW_H)
    win.list = list
    list:EnableMouseWheel(true)
    list:SetScript("OnMouseWheel", function(_, delta) scroll = math.max(0, scroll - delta * 3); Refresh() end)
    win.rows = {}
    for i = 1, ROWS do
        local row = CreateFrame("Button", nil, list)
        row:SetSize(SIDE_W, ROW_H)
        row.left = Line(row, "GameFontHighlightSmall", SIDE_W - 100); row.left:SetPoint("LEFT")
        row.right = Line(row, "GameFontNormalSmall", 96, LABEL, "RIGHT"); row.right:SetPoint("RIGHT")
        row.dot = row:CreateTexture(nil, "ARTWORK"); row.dot:SetSize(6, 6); row.dot:SetPoint("LEFT", 2, 0)
        row.rule = row:CreateTexture(nil, "ARTWORK"); row.rule:SetHeight(1)
        row.rule:SetPoint("BOTTOMLEFT"); row.rule:SetPoint("BOTTOMRIGHT"); row.rule:SetColorTexture(1, 1, 1, 0.12)
        row:SetScript("OnEnter", function(self)
            if not self.signup then return end
            local p = ns.Presence(self.signup)
            GameTooltip:SetOwner(self, "ANCHOR_LEFT")
            GameTooltip:AddLine(Safe(self.signup.name), ACCENT[1], ACCENT[2], ACCENT[3])
            GameTooltip:AddLine(SAY[p.status], unpack(DOT[p.status] or LABEL))
            if p.character and ns.Canon(p.character) ~= ns.Canon(self.signup.name) then GameTooltip:AddLine(p.character, 0.8, 0.8, 0.8) end
            if ns.CanPick() then GameTooltip:AddLine("Click to change character", FAINT[1], FAINT[2], FAINT[3]) end
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)
        row:SetScript("OnClick", function(self)
            if self.signup then ns.OpenPicker(self.signup) end
        end)
        win.rows[i] = row
    end
    win.more = Line(win, "GameFontNormalSmall", SIDE_W, FAINT, "RIGHT")
    win.more:SetPoint("BOTTOMRIGHT", -PAD, 10)
end

local function Build()
    win = ns.Style.Window("RaidAlmanacWindow", WIDTH, HEIGHT, ns.ALPHA)
    win:Hide()
    local p = ns.db.pos
    if p then win:SetPoint(p[1], UIParent, p[2], p[3], p[4]) else win:SetPoint("CENTER") end
    win:SetFrameStrata("MEDIUM")
    win:SetScript("OnDragStart", function(self) if not ns.db.locked then self:StartMoving() end end)
    win:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local a, _, b, x, y = self:GetPoint()
        ns.db.pos = { a, b, x, y }
    end)
    win.title:SetPoint("TOPLEFT", PAD, -12); win.title:SetText("Raid Almanac")

    local gear = CreateFrame("Button", nil, win)
    gear:SetSize(16, 16); gear:SetPoint("RIGHT", win.close, "LEFT", -2, 0)
    gear:SetNormalTexture("Interface\\Buttons\\UI-OptionsButton")
    gear:SetHighlightTexture("Interface\\Buttons\\UI-OptionsButton")
    gear:SetScript("OnClick", function() ns.OpenConfig() end)
    ns.Style.Tip(gear, "ANCHOR_BOTTOM", "Settings", "/almanac config")

    local back = TextButton(win, "<", 20, "The month before", nil, function() Turn(-1) end)
    back:SetPoint("TOPLEFT", 190, -14)
    win.month = Line(win, "GameFontHighlight", 130, { 1, 1, 1 }, "CENTER")
    win.month:SetPoint("TOPLEFT", 214, -15)
    local on = TextButton(win, ">", 20, "The month after", nil, function() Turn(1) end)
    on:SetPoint("TOPLEFT", 348, -14)
    local now = TextButton(win, "Today", 44, "Today", "Back to this month.", function() Show(Now()); Refresh() end)
    now:SetPoint("TOPLEFT", 376, -14)
    local sync = TextButton(win, "Sync", 40, "Sync with the guild", "Compares your calendar with the guild's, and the newest one wins.\n/almanac sync",
        function() ns.SyncNow() end)
    sync:SetPoint("TOPLEFT", 428, -14)
    local reload = TextButton(win, "Reload", 48, "Reload the game's interface",
        "Reads what your sync tool fetched since you logged in. Guild members' updates arrive without this.",
        function() pcall((C_UI and C_UI.Reload) or ReloadUI) end)
    reload:SetPoint("TOPLEFT", 476, -14)
    local add = TextButton(win, "Add", 34, "Add a raid by its link", "For a raid that's missing. Anybody can, without a key.\n/almanac add <link>",
        function() ns.OpenAdd() end)
    add:SetPoint("TOPLEFT", 532, -14)

    BuildCells()
    BuildSide()
    win.update = Line(win, "GameFontNormalSmall", 130, ACCENT, "RIGHT")
    win.update:SetPoint("BOTTOMLEFT", PAD + GRID_W - 130, 10)
    win.age = Line(win, "GameFontNormalSmall", GRID_W - 136, FAINT)
    win.age:SetPoint("BOTTOMLEFT", PAD, 10)
    win:SetScript("OnHide", function() GameTooltip:Hide() end)
    ns.ApplyLook()
end

-- the guild list goes stale by itself: ask for it now and then while somebody's looking
local watching = false
local function Watch()
    watching = win:IsShown()
    if not watching then return end
    ns.AskRoster()
    ns.After(20, Watch)
end

function ns.ApplyLook()
    if not win then return end
    win:SetScale(ns.db.scale or ns.SCALE)
    win:SetBackdropColor(0.06, 0.07, 0.09, ns.db.alpha or ns.ALPHA)
end

-- show: true, false, or nil to switch
function ns.ToggleWindow(show)
    if not win then Build() end
    if show == nil then show = not win:IsShown() end
    if show then
        -- open on the raid that's on, or the next one
        local nextUp = ns.CurrentRaid()
        Show(nextUp and nextUp.start or Now())
        eventId = nextUp and nextUp.id
    end
    win:SetShown(show)
    if show and not watching then Watch() end
    Refresh()
end

-- what the window shows, for the tests
ns.CountColor = CountColor
ns.ClassOf, ns.SpecName = ClassOf, Spec
function ns.Shown() return win, month, day, eventId end
