-- Raid Almanac: the look of its windows, the same as Quest Mob Tracker's and Herb Scout's.

local _, ns = ...

local WHITE = "Interface\\Buttons\\WHITE8X8"
local ACCENT = { 1.0, 0.72, 0.25 }
local LABEL = { 0.62, 0.64, 0.7 }
local FAINT = { 0.5, 0.52, 0.58 }
local PAD = 12
local SCALE, ALPHA = 0.85, 0.6   -- until changed in the settings

local function Text(parent, font, justify)
    local t = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
    t:SetJustifyH(justify or "LEFT")
    return t
end

-- one line, cut off with dots where it doesn't fit
local function Line(parent, font, width, color, justify)
    local t = Text(parent, font, justify)
    t:SetWidth(width)
    if t.SetWordWrap then t:SetWordWrap(false) end
    if color then t:SetTextColor(color[1], color[2], color[3]) end
    return t
end

-- a dark window with the accent line along its top, that drags to move and closes with Escape
local function Window(name, width, height, alpha)
    local f = CreateFrame("Frame", name, UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    f:SetSize(width, height)
    f:SetMovable(true); f:EnableMouse(true); f:SetClampedToScreen(true)
    f:RegisterForDrag("LeftButton")
    f:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    f:SetBackdropColor(0.06, 0.07, 0.09, alpha)
    f:SetBackdropBorderColor(0, 0, 0, 1)
    table.insert(UISpecialFrames, name)
    local line = f:CreateTexture(nil, "ARTWORK")
    line:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 1)
    line:SetPoint("TOPLEFT"); line:SetPoint("TOPRIGHT"); line:SetHeight(2)
    f.close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    f.close:SetPoint("TOPRIGHT", 2, 0)
    f.title = Text(f, "GameFontNormalLarge")
    f.title:SetTextColor(ACCENT[1], ACCENT[2], ACCENT[3])
    return f
end

local function Tip(frame, anchor, title, body)
    frame:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, anchor)
        GameTooltip:AddLine(title, ACCENT[1], ACCENT[2], ACCENT[3])
        if body then GameTooltip:AddLine(body, 0.8, 0.8, 0.8, true) end
        GameTooltip:Show()
    end)
    frame:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

-- a word that's a button
local function TextButton(parent, label, width, title, body, onClick)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(width, 16)
    b.text = Text(b, "GameFontNormalSmall", "CENTER")
    b.text:SetAllPoints(); b.text:SetText(label)
    b.text:SetTextColor(ACCENT[1], ACCENT[2], ACCENT[3])
    b:SetScript("OnClick", onClick)
    Tip(b, "ANCHOR_TOP", title, body)
    return b
end

ns.WHITE, ns.ACCENT, ns.LABEL, ns.FAINT, ns.PAD, ns.SCALE, ns.ALPHA = WHITE, ACCENT, LABEL, FAINT, PAD, SCALE, ALPHA
ns.Style = { Text = Text, Line = Line, Window = Window, Tip = Tip, TextButton = TextButton }
