-- Raid Almanac: the guild list you pick a character from when a sign-up can't be matched by its name.
--
-- Leaders can pick anybody, and so can anyone for themselves alone with testing on. Everyone else only sees their own character here, to say "this is me" (see Match.lua).
--
-- The likeliest are on top: characters of the class they signed up as, then whoever's online. The list is read when the
-- window opens and stays put after that, so a name can't move from under the mouse as people come and go.

local _, ns = ...
local ACCENT, LABEL, FAINT, PAD, WHITE = ns.ACCENT, ns.LABEL, ns.FAINT, ns.PAD, ns.WHITE
local Text, Line, TextButton = ns.Style.Text, ns.Style.Line, ns.Style.TextButton
local Safe = ns.Safe

local WIDTH, ROWS, ROW_H, TOP = 300, 16, 17, 92

local win, signup
local all, shown, scroll = {}, {}, 0

local function Read()
    local class = ns.ClassOf(signup)
    local me = not ns.CanPick() and ns.Canon(ns.MyName() or "")
    all = {}
    for _, m in ipairs(ns.Members()) do if not me or ns.Canon(m.name) == me then all[#all + 1] = m end end
    table.sort(all, function(a, b)
        local x, y = class ~= nil and a.class == class, class ~= nil and b.class == class
        if x ~= y then return x end
        if a.online ~= b.online then return a.online end
        return a.name:lower() < b.name:lower()
    end)
end

local function Draw()
    scroll = math.max(0, math.min(scroll, #shown - ROWS))
    for i, row in ipairs(win.rows) do
        local m = shown[i + scroll]
        row.member = m or false
        row:SetShown(m and true or false)
        if m then
            local c = m.class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[m.class]
            row.left:SetText(m.typed and "Use \"" .. Safe(m.name) .. "\"" or Safe(m.name))
            if c then row.left:SetTextColor(c.r, c.g, c.b) else row.left:SetTextColor(0.85, 0.85, 0.85) end
            row.right:SetText(m.typed and "not in the list" or (m.level and m.level .. "  " or "") .. Safe(m.noteText or ""))
            row.dot:SetShown(m.online and true or false)
        end
    end
    local more = #shown - ROWS - scroll
    win.more:SetText(more > 0 and more .. " more: scroll down" or #shown == 0 and "The guild list hasn't arrived yet." or "")
end

-- what's typed is looked for in names and guild notes
local function Filter()
    local typed = win.search:GetText():match("^%s*(.-)%s*$")
    local find, exact = ns.Fold(typed), false
    shown, scroll = {}, 0
    for _, m in ipairs(all) do
        if ns.Fold(m.name):find(find, 1, true) or (m.note and m.note:find(find, 1, true)) then shown[#shown + 1] = m end
        exact = exact or ns.Canon(m.name) == ns.Canon(find)
    end
    -- somebody outside the guild can still be given by name
    if find ~= "" and not exact and ns.CanPick() then shown[#shown + 1] = { name = typed, typed = true } end
    Draw()
end

local function Pick(character)
    win:Hide()
    local ok, why = ns.Link(signup.name, character)
    if not ok then ns.print_(why) end
end

local function Build()
    win = ns.Style.Window("RaidAlmanacPicker", WIDTH, TOP + ROWS * ROW_H + 30, 0.96)
    win:SetFrameStrata("DIALOG")
    win:SetScript("OnDragStart", win.StartMoving)
    win:SetScript("OnDragStop", win.StopMovingOrSizing)
    win.title:SetPoint("TOPLEFT", PAD, -12)
    win.title:SetWidth(WIDTH - 50)
    if win.title.SetWordWrap then win.title:SetWordWrap(false) end
    win.sub = Line(win, "GameFontNormalSmall", WIDTH - PAD * 2, LABEL)
    win.sub:SetPoint("TOPLEFT", PAD, -34)

    win.search = CreateFrame("EditBox", "RaidAlmanacPickerSearch", win, "InputBoxTemplate")
    win.search:SetSize(WIDTH - PAD * 2 - 8, 20); win.search:SetPoint("TOPLEFT", PAD + 6, -56)
    win.search:SetAutoFocus(false)
    if win.search.SetMaxLetters then win.search:SetMaxLetters(40) end
    win.search:SetScript("OnTextChanged", Filter)
    win.search:SetScript("OnEscapePressed", function() win:Hide() end)
    -- Enter takes the only one found (the row for using the typed text as it is doesn't count)
    win.search:SetScript("OnEnterPressed", function()
        if #shown == 1 or (#shown == 2 and shown[2].typed) then Pick(shown[1].name) end
    end)

    local list = CreateFrame("Frame", nil, win)
    list:SetPoint("TOPLEFT", PAD, -TOP + 6); list:SetSize(WIDTH - PAD * 2, ROWS * ROW_H)
    list:EnableMouseWheel(true)
    list:SetScript("OnMouseWheel", function(_, delta) scroll = scroll - delta * 3; Draw() end)
    win.rows = {}
    for i = 1, ROWS do
        local row = CreateFrame("Button", nil, list)
        row:SetSize(WIDTH - PAD * 2, ROW_H); row:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H)
        row.dot = row:CreateTexture(nil, "ARTWORK")
        row.dot:SetSize(5, 5); row.dot:SetPoint("LEFT", 2, 0); row.dot:SetColorTexture(0.3, 0.9, 0.4, 1)
        row.left = Line(row, "GameFontHighlightSmall", 130); row.left:SetPoint("LEFT", 12, 0)
        row.right = Line(row, "GameFontNormalSmall", WIDTH - PAD * 2 - 148, LABEL, "RIGHT"); row.right:SetPoint("RIGHT", -2, 0)
        row:SetHighlightTexture(WHITE)
        local glow = row:GetHighlightTexture()
        if glow then glow:SetAlpha(0.12) end
        row:SetScript("OnClick", function(self) if self.member then Pick(self.member.name) end end)
        win.rows[i] = row
    end

    win.clear = TextButton(win, "Match by name", 90, "Match by name", "Takes the match away. A shared one goes for the whole guild.", function() Pick(nil) end)
    win.clear:SetPoint("BOTTOMLEFT", PAD, 8)
    win.others = TextButton(win, "Show the whole guild", 130, "Match others, only for you",
        "Turns testing on: you can pick anybody's character, and only you see it. Leaders' matches are the ones the guild shares.\n/almanac testing",
        function() ns.SetTesting(true); ns.AskRoster(); ns.OpenPicker(signup) end)
    win.others:SetPoint("BOTTOMLEFT", PAD, 8)
    win.more = Text(win, "GameFontNormalSmall", "RIGHT")
    win.more:SetPoint("BOTTOMRIGHT", -PAD, 10); win.more:SetTextColor(FAINT[1], FAINT[2], FAINT[3])
end

function ns.OpenPicker(who)
    if not win then Build() end
    signup = who
    local link, by, kind = ns.MatchFor(who.name)
    local leader = ns.CanPick()
    local class = ns.ClassOf(who)
    local spec = ns.SpecName(who)
    win.title:SetText((leader and "Who is " or "Is this you: ") .. Safe(who.name) .. "?")
    win.sub:SetText(link and "Now " .. Safe(link) .. (kind == "T" and ", a test match only you see" or ", set by " .. Safe(by))
        or not leader and "Pick yourself, or show the whole guild below." or spec ~= "" and "Signed up as " .. spec
        .. (class and ". That class is listed first." or ".") or "Pick their character.")
    win.clear:SetShown(link and (ns.IsLeader() or kind == "T" or (kind == "S" and ns.Canon(by) == ns.Canon(ns.MyName() or ""))) or false)
    -- your own claim on this name shows "Match by name" in the same place
    win.others:SetShown(not leader and not win.clear:IsShown())
    win:SetScale(ns.db.scale or ns.SCALE)
    win:ClearAllPoints()
    win:SetPoint("LEFT", ns.Shown() or UIParent, "RIGHT", 8, 0)
    win.search:SetText("")
    Read()
    win:Show()
    Filter()
    win.search:SetFocus()
end

-- the guild list came in after the window was opened
function ns.PickerRosterArrived()
    if win and win:IsShown() and ns.CanPick() and #all <= 1 then Read(); Filter() end
end

ns.PickerShown = function() return win, shown end
