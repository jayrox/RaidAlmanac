-- Raid Almanac: settings window, minimap button, slash commands and start-up.

local _, ns = ...
local ICON, ACCENT, print_, Version, Safe = ns.ICON, ns.ACCENT, ns.print_, ns.Version, ns.Safe
local Text = ns.Style.Text

---------------------------------------------------------------------------
-- Settings window (gear button, /almanac config, and an entry in the game's AddOns options)
---------------------------------------------------------------------------
local config

local function Slider(name, label, y, lo, hi, step, fmt, tip, get, set)
    local sl = CreateFrame("Slider", "RaidAlmanacConfig" .. name, config, "OptionsSliderTemplate")
    sl:SetPoint("TOPLEFT", 20, y); sl:SetWidth(260)
    sl:SetMinMaxValues(lo, hi); sl:SetValueStep(step)
    if sl.SetObeyStepOnDrag then sl:SetObeyStepOnDrag(true) end
    local function Part(k) local v = sl[k] or _G[sl:GetName() .. k]; return type(v) == "table" and v or nil end
    local text, low, high = Part("Text"), Part("Low"), Part("High")
    if low then low:SetText(lo) end
    if high then high:SetText(hi) end
    local function Label(v) if text then text:SetText(string.format(fmt, label, v)) end end
    sl:SetValue(get()); Label(get())
    sl:SetScript("OnValueChanged", function(_, v)
        v = math.floor(v / step + 0.5) * step
        set(v); Label(get())   -- a change can be refused
    end)
    sl:SetScript("OnShow", function(self) self:SetValue(get()) end)
    ns.Style.Tip(sl, "ANCHOR_RIGHT", label, tip)
end

local function Check(name, label, y, tip, get, set, x)
    local cb = CreateFrame("CheckButton", "RaidAlmanacConfig" .. name, config, "UICheckButtonTemplate")
    cb:SetPoint("TOPLEFT", x or 14, y); cb:SetSize(26, 26)
    local text = cb.Text or _G[cb:GetName() .. "Text"]
    if type(text) == "table" then text:SetText(label); text:SetFontObject("GameFontHighlight") end
    cb:SetChecked(get())
    cb:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) end)
    cb:SetScript("OnShow", function(self) self:SetChecked(get()) end)
    ns.Style.Tip(cb, "ANCHOR_RIGHT", label, tip)
end

local function SetShare(on)
    ns.db.share = on
    if on and ns.db.server and not ns.db.guild then ns.BindGuild() elseif on then ns.Hello() end
end

function ns.OpenConfig()
    if config then config:SetShown(not config:IsShown()); return end
    config = ns.Style.Window("RaidAlmanacConfig", 300, 474, 0.96)
    config:SetPoint("CENTER"); config:SetFrameStrata("DIALOG")
    config:SetScript("OnDragStart", config.StartMoving)
    config:SetScript("OnDragStop", config.StopMovingOrSizing)
    config.title:SetPoint("TOPLEFT", 16, -14); config.title:SetText("Raid Almanac")
    local db = ns.db

    Slider("Scale", "Size", -58, 0.5, 2, 0.05, "%s: %.2f", "How large the calendar is.",
        function() return db.scale or ns.SCALE end, function(v) db.scale = v; ns.ApplyLook() end)
    Slider("Alpha", "Background", -104, 0, 1, 0.05, "%s: %.2f", "How dark the calendar's background is.",
        function() return db.alpha or ns.ALPHA end, function(v) db.alpha = v; ns.ApplyLook() end)
    local label = Text(config, "GameFontHighlight")
    label:SetPoint("TOPLEFT", 18, -138); label:SetText("Alert me before a raid")
    for i, a in ipairs({ { 60, "1 hour" }, { 30, "30 min" }, { 15, "15 min" } }) do
        Check("Alert" .. a[1], a[2], -152, "Alerts you this long before raids you're down for, on your own screen.\n/almanac remind 60 30 15 (any minutes you like)",
            function() return ns.HasAlert(a[1]) end, function(v) ns.SwitchAlert(a[1], v) end, 14 + (i - 1) * 92)
    end
    ns.Style.TextButton(config, "Preview", 60, "Preview", "Shows what an alert looks like.\n/almanac alert", function() ns.PreviewAlert() end)
        :SetPoint("TOPRIGHT", -14, -136)
    Slider("Leaders", "Leaders: top guild ranks", -196, 1, 10, 1, "%s: %d",
        "Leaders can say which character plays under which Discord name, for the whole guild. Everyone else can only say it for themselves. Only the guild master can change this.\n/almanac leaders <ranks>",
        ns.LeaderRanks, function(v)
            if v ~= ns.LeaderRanks() and not ns.SetLeaderRanks(v) then RaidAlmanacConfigLeaders:SetValue(ns.LeaderRanks()) end
        end)
    Check("Share", "Share with my guild", -232,
        "Passes the newest calendar between guild members who run Raid Almanac, both ways.\n/almanac share on | off",
        function() return db.share end, SetShare)
    Check("Chat", "Show chat messages", -260, "The next raid at login, and other messages you didn't ask for.\n/almanac chat",
        function() return db.chat end, function(v) db.chat = v end)
    Check("Sound", "Sound with the alerts", -288, "Plays the ready check sound with it.\n/almanac sound",
        function() return db.sound end, function(v) db.sound = v end)
    Check("Monday", "Weeks start on Monday", -316, "Otherwise on Sunday.\n/almanac monday",
        function() return db.monday end, function(v) db.monday = v; ns.Refresh() end)
    Check("Lock", "Lock window position", -344, "The calendar can't be dragged.\n/almanac lock",
        function() return db.locked end, function(v) db.locked = v end)
    Check("Minimap", "Show minimap button", -372, "/almanac minimap",
        function() return not db.hideMinimap end, function(v) db.hideMinimap = not v; ns.UpdateMinimapButton() end)

    Check("Testing", "Testing: match anyone, only for me", -400,
        "Lets you pick anybody's character without being a leader. Only you see those matches. They're never sent, and are hidden while this is off.\n/almanac testing",
        function() return db.testing end, ns.SetTesting)

    local ver = Text(config, "GameFontNormalSmall")
    ver:SetPoint("BOTTOMRIGHT", -14, 8); ver:SetTextColor(0.5, 0.52, 0.58)
    ver:SetText("Version " .. tostring(Version()))
end

local function RegisterOptions()
    local panel = CreateFrame("Frame")
    panel.name = "Raid Almanac"
    local btn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    btn:SetSize(170, 24); btn:SetPoint("TOPLEFT", 16, -16)
    btn:SetText("Open settings")
    btn:SetScript("OnClick", function() ns.OpenConfig() end)
    if Settings and Settings.RegisterCanvasLayoutCategory then
        Settings.RegisterAddOnCategory(Settings.RegisterCanvasLayoutCategory(panel, panel.name))
    elseif InterfaceOptions_AddCategory then
        InterfaceOptions_AddCategory(panel)
    end
end

---------------------------------------------------------------------------
-- Minimap button: click shows the calendar, right-click the settings, drag moves it round the minimap
---------------------------------------------------------------------------
local button

local function Place()
    local a = math.rad(ns.db.minimapAngle or 160)
    local r = (Minimap:GetWidth() / 2) + 5
    button:ClearAllPoints()
    button:SetPoint("CENTER", Minimap, "CENTER", math.cos(a) * r, math.sin(a) * r)
end

local function BuildButton()
    button = CreateFrame("Button", "RaidAlmanacMinimapButton", Minimap)
    button:SetSize(31, 31)
    button:SetFrameStrata("MEDIUM"); button:SetFrameLevel(8)
    button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    button:RegisterForDrag("LeftButton")
    local icon = button:CreateTexture(nil, "ARTWORK")
    icon:SetTexture(ICON); icon:SetSize(20, 20); icon:SetPoint("CENTER", 0, 1)
    local ring = button:CreateTexture(nil, "OVERLAY")
    ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    ring:SetSize(53, 53); ring:SetPoint("TOPLEFT")
    button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    button:SetScript("OnClick", function(_, which)
        if which == "RightButton" then ns.OpenConfig() else ns.ToggleWindow() end
    end)
    button:SetScript("OnDragStart", function(self)
        self:SetScript("OnUpdate", function()
            local mx, my = Minimap:GetCenter()
            local px, py = GetCursorPosition()
            local s = Minimap:GetEffectiveScale()
            ns.db.minimapAngle = math.deg(math.atan2(py / s - my, px / s - mx))
            Place()
        end)
    end)
    button:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
    button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine("Raid Almanac", ACCENT[1], ACCENT[2], ACCENT[3])
        local list = ns.Upcoming()
        if #list == 0 then GameTooltip:AddLine("No raids coming up", 0.6, 0.6, 0.6) end
        for i = 1, math.min(5, #list) do
            local e = list[i]
            local _, coming = ns.MyAnswer(e)
            GameTooltip:AddDoubleLine(Safe(e.title), date("%a %d %b %H:%M", e.start), coming and 0.4 or 1, coming and 0.87 or 1,
                coming and 0.47 or 1, 0.8, 0.8, 0.8)
        end
        local e = ns.CurrentRaid()
        if e then
            local _, going = ns.Roster(e)
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(string.format("%s: %d of %d online", Safe(e.title), ns.CountOnline(e), going), 0.4, 0.87, 0.47)
        end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Click: show or hide the calendar", 0.8, 0.8, 0.8)
        GameTooltip:AddLine("Right-click: settings", 0.8, 0.8, 0.8)
        GameTooltip:AddLine("Drag: move this button", 0.8, 0.8, 0.8)
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

function ns.UpdateMinimapButton()
    if not Minimap then return end
    if not button then BuildButton() end
    Place()
    button:SetShown(not ns.db.hideMinimap)
end

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------
local function Debug()
    local db, n = ns.db, 0
    for _ in pairs(db.events) do n = n + 1 end
    print_("Version " .. tostring(Version()) .. (ns.newVersion and ", and " .. ns.newVersion .. " is out" or ""))
    print_(string.format("Server %s, %d events, newest read %s, whole list read %s", tostring(db.server), n,
        db.fetched > 0 and date("%Y-%m-%d %H:%M", db.fetched) or "never",
        db.full.at > 0 and date("%Y-%m-%d %H:%M", db.full.at) or "never"))
    print_(string.format("RaidAlmanac_Data: %s", type(RaidAlmanacImport) == "table" and "loaded" or "not loaded"))
    print_(string.format("Guild %s, calendar's guild %s, sharing %s", tostring(ns.Guild()), tostring(db.guild),
        ns.Shares() and "yes" or "no"))
    print_(string.format("Messages: %d sent, %d received, %d refused (last: %s)", ns.stats.sent, ns.stats.received,
        ns.stats.refused, tostring(ns.lastRefusal)))
end

local HELP = "/almanac [show | hide | next | online | link <name> = <character> | leaders <ranks> | add <link> | sync | guild | share on | share off | remind <minutes> <minutes> ... | remind off | alert | me <name> | chat | sound | monday | lock | minimap | testing | config | debug]"

-- the settings that are on or off
local SWITCHES = {
    chat = { "chat", "Chat messages" }, sound = { "sound", "Alert sound" },
    monday = { "monday", "Weeks starting on Monday" }, lock = { "locked", "Window lock" },
}

SLASH_RAIDALMANAC1 = "/almanac"
SlashCmdList["RAIDALMANAC"] = function(input)
    local cmd, rest = (input or ""):match("^(%S*)%s*(.-)%s*$")
    cmd = cmd:lower()
    local db, switch = ns.db, SWITCHES[cmd]
    if cmd == "" then ns.ToggleWindow()
    elseif cmd == "show" then ns.ToggleWindow(true)
    elseif cmd == "hide" then ns.ToggleWindow(false)
    elseif cmd == "next" then
        local list = ns.Upcoming()
        if #list == 0 then print_("No raids coming up.") end
        for i = 1, math.min(3, #list) do print_(ns.Describe(list[i])) end
    elseif cmd == "online" then ns.PrintOnline()
    elseif cmd == "link" and rest:find("=", 1, true) then
        local name, character = rest:match("^(.-)%s*=%s*(.-)$")
        local ok, why = ns.Link(name, character)
        print_(not ok and why or character ~= "" and Safe(name) .. " plays " .. Safe(character) .. "." or Safe(name) .. " is matched by name again.")
    elseif cmd == "leaders" then
        local ok, why = true, nil
        if tonumber(rest) then ok, why = ns.SetLeaderRanks(tonumber(rest)) end
        print_(ok and "Leaders are the top " .. ns.LeaderRanks() .. " guild ranks. You're " .. (ns.IsLeader() and "" or "not ")
            .. "one of them." or why)
    elseif cmd == "add" then
        if rest == "" then ns.OpenAdd() else
            local _, say = ns.AddLink(rest)
            print_(Safe(say))
        end
    elseif cmd == "sync" then ns.SyncNow()
    elseif cmd == "heard" then ns.PrintHeard() -- left out of the help and the README on purpose
    elseif cmd == "guild" then ns.BindGuild()
    elseif cmd == "share" and (rest == "on" or rest == "off") then
        SetShare(rest == "on")
        print_("Sharing with your guild is " .. rest .. ".")
    elseif cmd == "remind" then
        if rest ~= "" and not ns.SetAlerts(rest:lower()) then print_("Give the minutes, for example /almanac remind 60 30 15"); return end
        print_(#db.alerts == 0 and "No alerts." or "Alerts " .. table.concat(db.alerts, ", ") .. " minutes before a raid.")
    elseif cmd == "alert" then ns.PreviewAlert()
    elseif cmd == "me" then
        db.me = rest ~= "" and rest or nil
        if db.me and ns.MyRank() then
            local ok, why = ns.Link(db.me, ns.MyName())
            if not ok then print_(why) end
        end
        print_(db.me and "You sign up as \"" .. Safe(rest) .. "\"." or "You sign up under your characters' names.")
        ns.Refresh()
    elseif switch then
        db[switch[1]] = not db[switch[1]]
        print_(switch[2] .. ": " .. (db[switch[1]] and "on" or "off") .. ".")
        ns.Refresh()
    elseif cmd == "testing" then
        ns.SetTesting(not db.testing)
        print_(db.testing and "Testing is on: you can match anyone, and only you see it." or "Testing is off: your test matches are hidden.")
    elseif cmd == "minimap" then
        db.hideMinimap = not db.hideMinimap
        ns.UpdateMinimapButton()
    elseif cmd == "config" or cmd == "settings" or cmd == "options" then ns.OpenConfig()
    elseif cmd == "debug" then Debug()
    else print_(HELP) end
end

---------------------------------------------------------------------------
-- Start-up
---------------------------------------------------------------------------
local frame = CreateFrame("Frame")
frame:SetScript("OnEvent", function(_, event, ...)
    if event == "ADDON_LOADED" then
        if ... == ns.ADDON then ns.InitDB() end
    elseif event == "PLAYER_LOGIN" then
        ns.InitDB()   -- again: the character's name may not have been known before
        ns.Import()
        ns.UpdateMinimapButton()
        pcall(RegisterOptions)
        ns.StartReminders()
        ns.StartNudges()
        ns.StartSync()
        ns.StartMatches()
        ns.AskRoster()
    elseif event == "PLAYER_LOGOUT" and ns.db then ns.SaveFollow()   -- at a /reload too
    elseif event == "CHAT_MSG_ADDON" and ns.db then
        ns.Receive(...)
    elseif ns.ONLINE_EVENTS[event] and ns.db then
        ns.OnlineChanged()
    end
end)
for _, e in ipairs({ "ADDON_LOADED", "PLAYER_LOGIN", "PLAYER_LOGOUT", "CHAT_MSG_ADDON" }) do pcall(frame.RegisterEvent, frame, e) end
for e in pairs(ns.ONLINE_EVENTS) do pcall(frame.RegisterEvent, frame, e) end
