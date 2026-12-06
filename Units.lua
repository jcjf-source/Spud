-- Spud unit lines: player and target health as thin flat bars either side
-- of the rage ring, plus smaller target-of-target and focus lines that stack
-- off the target and player lines.
--
-- Health may be secret in combat. It only ever flows into widget setters
-- that accept secrets: StatusBar:SetMinMaxValues/SetValue for the fill,
-- FontString:SetFormattedText for text, and UnitHealthPercent with a curve
-- (percent text, gradient colour). No Lua comparison or arithmetic on it.

local ADDON, ns = ...
local MEDIA = "Interface\\AddOns\\" .. ADDON .. "\\media\\"

local issecret = issecretvalue or function() return false end
local function plain(v) return not issecret(v) and v or nil end

local db
local bars = {} -- bars.player, bars.target, bars.targettarget, bars.focus
-- settings prefix per unit (<prefix>, <prefix>ColorMode, <prefix>Text ...)
local PREFIX = { player = "ufPlayer", target = "ufTarget", targettarget = "ufToT", focus = "ufFocus" }
local TAG = { player = "Player", target = "Target", targettarget = "TargetTarget", focus = "Focus" }
-- the small lines and the main line each one stacks off
local PARENT = { targettarget = "target", focus = "player" }
local gradientCurve, pctCurve
local ready = false

----------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------
local function Abbrev(v)
    if AbbreviateNumbers then
        local ok, s = pcall(AbbreviateNumbers, v)
        if ok then return s end
    end
    if AbbreviateLargeNumbers then
        local ok, s = pcall(AbbreviateLargeNumbers, v)
        if ok then return s end
    end
    return v
end

local function ClassColor(unit)
    local _, class = UnitClass(unit)
    class = plain(class)
    local c = class and (C_ClassColor and C_ClassColor.GetClassColor(class) or RAID_CLASS_COLORS[class])
    if c then return c.r, c.g, c.b end
end

local function ReactionColor(unit)
    if plain(UnitIsPlayer(unit)) then
        local r, g, b = ClassColor(unit)
        if r then return r, g, b end
    end
    if UnitIsTapDenied and plain(UnitIsTapDenied(unit)) then return 0.5, 0.5, 0.5 end
    local reaction = plain(UnitReaction(unit, "player"))
    if not reaction then return 0.85, 0.2, 0.2 end
    if reaction <= 3 then return 0.85, 0.2, 0.2 end
    if reaction == 4 then return 0.95, 0.8, 0.25 end
    return 0.3, 0.75, 0.3
end

local function BuildCurves()
    if not (C_CurveUtil and Enum and Enum.LuaCurveType) then return end
    if C_CurveUtil.CreateColorCurve and CreateColor then
        gradientCurve = C_CurveUtil.CreateColorCurve()
        gradientCurve:SetType(Enum.LuaCurveType.Linear)
        gradientCurve:AddPoint(0, CreateColor(0.85, 0.15, 0.15, 1))
        gradientCurve:AddPoint(0.5, CreateColor(0.95, 0.8, 0.2, 1))
        gradientCurve:AddPoint(1, CreateColor(0.3, 0.8, 0.3, 1))
    end
    pctCurve = CurveConstants and CurveConstants.ScaleTo100
end

----------------------------------------------------------------------
-- Widgets
----------------------------------------------------------------------
local function MakeBar(unit)
    local b = CreateFrame("Frame", nil, ns.frame, "BackdropTemplate")
    b.unit = unit
    b:SetFrameLevel(ns.frame:GetFrameLevel() + 3)

    b.bar = CreateFrame("StatusBar", nil, b)
    b.bar:SetStatusBarTexture(MEDIA .. "bar")
    b.bar:SetMinMaxValues(0, 1)
    b.bar:SetValue(1)

    b.bg = b.bar:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints()
    b.bg:SetTexture(MEDIA .. "bar")

    b.value = b:CreateFontString(nil, "OVERLAY")
    b.name = b:CreateFontString(nil, "OVERLAY")

    -- hover highlight, driven by the click button below
    b.hl = b.bar:CreateTexture(nil, "OVERLAY")
    b.hl:SetAllPoints()
    b.hl:SetColorTexture(1, 1, 1, 0.18)
    b.hl:Hide()
    return b
end

----------------------------------------------------------------------
-- Click layer
--
-- The visible bars are plain frames inside the ring. The clicks come from
-- separate secure unit buttons parented to UIParent and placed over them.
-- Keeping the secure buttons outside the ring frame means the ring never
-- becomes protected, so it can still be hidden, faded and dragged in combat.
-- Secure buttons can only be moved, shown or hidden out of combat; any
-- change made during combat is applied on PLAYER_REGEN_ENABLED.
--
-- This client gates "togglemenu" on unit buttons, so right-click runs a macro
-- that /clicks a hidden SecureActionButton proxy which opens the menu
-- securely. The menu's Set Focus and
-- similar items then work without taint.
----------------------------------------------------------------------
local clicks = {}        -- one per unit line
local pendingSync = false
local TextAbove          -- defined with the layout below

local function MakeProxy(parent, name, action)
    local p = CreateFrame("Button", name, parent, "SecureActionButtonTemplate")
    p:SetAllPoints(parent)  -- the menu anchors beside its owner
    p:SetAlpha(0)
    p:EnableMouse(false)    -- only reached through /click
    p:RegisterForClicks("AnyUp")
    p:SetAttribute("type", action)
    for i = 1, 5 do p:SetAttribute("type" .. i, action) end
    p:SetAttribute("useparent-unit", true)
    p:SetAttribute("useOnKeyDown", false)
    return p
end

local function MakeClick(unit, b)
    local tag = TAG[unit]
    local btn = CreateFrame("Button", "SpudUnitClick" .. tag, UIParent, "SecureUnitButtonTemplate")
    btn:SetFrameStrata("MEDIUM")
    btn:SetFrameLevel(ns.frame:GetFrameLevel() + 10)
    btn:RegisterForClicks("AnyUp")
    btn:SetAttribute("unit", unit)

    MakeProxy(btn, "SpudUnitMenu" .. tag, "togglemenu")
    MakeProxy(btn, "SpudUnitTarget" .. tag, "target")

    -- plain left-click targets; modified left-click goes via the target proxy
    btn:SetAttribute("type1", "target")
    btn:SetAttribute("*type1", "macro")
    btn:SetAttribute("*macrotext1", "/click SpudUnitTarget" .. tag)
    -- any right-click opens the menu through the menu proxy
    btn:SetAttribute("*type2", "macro")
    btn:SetAttribute("*macrotext2", "/click SpudUnitMenu" .. tag)

    btn:HookScript("OnEnter", function(self)
        b.hl:Show()
        if db.ufTooltip then
            GameTooltip_SetDefaultAnchor(GameTooltip, self)
            GameTooltip:SetUnit(unit)
            GameTooltip:Show()
        end
    end)
    btn:HookScript("OnLeave", function()
        b.hl:Hide()
        GameTooltip:Hide()
    end)
    btn:HookScript("OnHide", function() b.hl:Hide() end)

    -- let click-casting addons (Clique etc.) pick these up
    ClickCastFrames = ClickCastFrames or {}
    ClickCastFrames[btn] = true

    btn:Hide()
    return btn
end

-- The line's frame itself (cast bars anchor to it; it keeps its position while hidden).
function ns.UnitLineFrame(unit) return ready and bars[unit] or nil end

-- Where a unit line sits (centre offset from the ring centre, width, height),
-- for things anchored to it. nil when that line is turned off.
function ns.UnitLineRect(unit)
    local b = bars[unit]
    local on = db[PREFIX[unit]]
    if not (ready and b and b.w and db.ufEnabled and on) then return nil end
    return b.cx, b.cy, b.w, b.h
end

-- Position and show/hide the secure buttons to match the visible bars.
function ns.SyncUnitClicks()
    if not ready then return end
    if InCombatLockdown() then
        pendingSync = true
        return
    end
    pendingSync = false

    local fx, fy = ns.frame:GetCenter()
    local ringShown = ns.frame:IsShown()
    local k = ns.frame:GetEffectiveScale() / UIParent:GetEffectiveScale()
    -- widen the hit area across the bar so thin lines (and their text) are easy to hit
    for unit, btn in pairs(clicks) do
        local b = bars[unit]
        local c = db[PREFIX[unit]]
        if db.ufEnabled and db.ufClickable and c and ringShown and fx and b.w then
            local w, h, dy = b.w, b.h, 0
            if db.ufOrient == "vertical" then
                w = w + 8
            elseif PARENT[unit] then
                -- a small line only reaches over its own text, so it never
                -- overlaps its main line's button
                local th = ns.UnitTextHeight(unit) + 1
                h = h + th
                dy = (TextAbove(unit) and 1 or -1) * th / 2
            else
                h = h + 2 * (ns.UnitTextHeight(unit) + 1)
            end
            btn:ClearAllPoints()
            btn:SetPoint("CENTER", UIParent, "BOTTOMLEFT", (fx + b.cx) * k, (fy + b.cy + dy) * k)
            btn:SetSize(w * k, h * k)
            -- the unit watch shows the button only while the unit exists
            RegisterUnitWatch(btn)
        else
            UnregisterUnitWatch(btn)
            btn:Hide()
        end
    end
end

----------------------------------------------------------------------
-- Layout / style
----------------------------------------------------------------------
-- Widest health value expected per format, in characters.
local VALUE_CHARS = { none = 0, percent = 4, current = 6, curmax = 13, both = 13 }
local NAME_CHARS = 12 -- room a name needs before it shares the value's row

-- A short horizontal line has no room for name and value side by side, so the
-- name gets its own row. Text widths can be secret, so this is estimated from
-- the settings rather than measured.
local function Stacked(unit)
    if db.ufOrient == "vertical" then return false end
    local p = PREFIX[unit]
    local chars = VALUE_CHARS[db[p .. "Text"]] or 0
    if chars == 0 or not db[p .. "Name"] then return false end
    local len = PARENT[unit] and db.ufMiniLength or db.ufLength
    return len < (chars + NAME_CHARS) * db.ufFontSize * 0.55
end

-- Whether a horizontal line's text sits above it. A small line keeps its
-- text on the side away from its main line.
function TextAbove(unit)
    if PARENT[unit] then return db.ufMiniSide ~= "below" end
    return db.ufTextPos ~= "below"
end

-- Height of the text above / below a unit's line (0 for vertical lines).
function ns.UnitTextHeight(unit)
    if db.ufOrient == "vertical" then return 0 end
    local row = db.ufFontSize + 3
    return Stacked(unit) and row * 2 or row
end

-- How far past its main line's edge a small line starts, clearing what the
-- main line has on that side: its text, its aura divider and its cast bar.
-- The cast bar's room is kept even while nothing is casting, so the small
-- line doesn't jump about.
local function MiniOffset(parent, above)
    local vertical = db.ufOrient == "vertical"
    local textSame = not vertical and ((db.ufTextPos ~= "below") == above)
    local off = textSame and ns.UnitTextHeight(parent) or 0
    if not above then
        local aura = ns.AuraBlockHeight and ns.AuraBlockHeight(parent) or 0
        if aura > 0 then off = aura end -- includes the text below the line
    end
    local cast = parent == "player" and db.cbPlayer or db.cbTarget
    if cast and (db.cbSide == "above") == above then off = off + db.cbGap + db.cbHeight end
    return off + db.ufMiniGap
end

-- side: -1 = left of the ring, 1 = right
local function PlaceMain(b, side)
    local L, T, gap = db.ufLength, db.ufThickness, db.ufGap
    local R = (ns.ringOuter or db.size / 2) + gap
    local bw = db.ufBorder and 1 or 0
    b.side = side
    if db.ufOrient == "vertical" then
        b.w, b.h = T + 2 * bw, L + 2 * bw
        b.cx, b.cy = side * (R + T / 2 + bw), db.ufOffset
    else
        b.w, b.h = L + 2 * bw, T + 2 * bw
        b.cx, b.cy = side * (R + L / 2 + bw), db.ufOffset
    end
end

-- A small line sits above or below its main line, ring ends level (vertical
-- lines: end to end, carrying the column on).
local function PlaceMini(b)
    local p = bars[PARENT[b.unit]]
    local L, T = db.ufMiniLength, db.ufMiniThickness
    local bw = db.ufBorder and 1 or 0
    local above = db.ufMiniSide ~= "below"
    b.side = p.side
    if db.ufOrient == "vertical" then
        b.w, b.h = T + 2 * bw, L + 2 * bw
        b.cx = p.cx
    else
        b.w, b.h = L + 2 * bw, T + 2 * bw
        b.cx = p.cx - p.side * (p.w - b.w) / 2
    end
    local off = MiniOffset(p.unit, above)
    b.cy = p.cy + (above and 1 or -1) * (p.h / 2 + off + b.h / 2)
end

local function Place(b, side)
    if PARENT[b.unit] then PlaceMini(b) else PlaceMain(b, side) end
    side = b.side
    local vertical = db.ufOrient == "vertical"
    local bw = db.ufBorder and 1 or 0

    b:ClearAllPoints()
    b:SetSize(b.w, b.h)
    b:SetPoint("CENTER", ns.frame, "CENTER", b.cx, b.cy)
    b.bar:ClearAllPoints()
    b.bar:SetPoint("TOPLEFT", bw, -bw)
    b.bar:SetPoint("BOTTOMRIGHT", -bw, bw)
    if vertical then
        b.bar:SetOrientation("VERTICAL")
        b.bar:SetReverseFill(not db.ufFillFromRing) -- "from ring" = bottom-up here
    else
        b.bar:SetOrientation("HORIZONTAL")
        -- the left bar's ring end is its right end, so it fills reversed to grow from the ring
        local fromRight = (side < 0)
        if not db.ufFillFromRing then fromRight = not fromRight end
        b.bar:SetReverseFill(fromRight)
    end

    if db.ufBorder then
        b:SetBackdrop({ edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
        b:SetBackdropBorderColor(0, 0, 0, 0.9)
    else
        b:SetBackdrop(nil)
    end
    b.bg:SetVertexColor(0.05, 0.05, 0.05, db.ufBgAlpha)

    -- text: name at the outer end, value at the ring end
    local size = db.ufFontSize
    ns.ApplyFont(b.value, "Units", size, db.unitTextColor)
    ns.ApplyFont(b.name, "Units", size, db.unitTextColor)
    b.value:ClearAllPoints()
    b.name:ClearAllPoints()
    b.name:SetWidth(0)
    b.name:SetWordWrap(false)
    local outer = side < 0 and "LEFT" or "RIGHT"
    local inner = side < 0 and "RIGHT" or "LEFT"
    if vertical then
        -- beside the bar on its outer side: value at the top, name at the bottom
        local away = side < 0 and "RIGHT" or "LEFT"
        local dx = side < 0 and -4 or 4
        b.value:SetPoint("TOP" .. away, b, "TOP" .. outer, dx, 0)
        b.name:SetPoint("BOTTOM" .. away, b, "BOTTOM" .. outer, dx, 0)
        b.value:SetJustifyH(away)
        b.name:SetJustifyH(away)
    else
        local above = TextAbove(b.unit)
        local vp = above and "BOTTOM" or "TOP"
        local bp = above and "TOP" or "BOTTOM"
        local dy = above and 2 or -2
        b.value:SetPoint(vp .. inner, b, bp .. inner, 0, dy)
        b.value:SetJustifyH(inner)
        if Stacked(b.unit) then
            -- second row, growing outward from the ring end; below the line it
            -- is cut to the line's length to stay clear of the auras
            local row = size + 3
            b.name:SetPoint(vp .. inner, b, bp .. inner, 0, dy + (above and row or -row))
            if not above then b.name:SetWidth(b.w) end
            b.name:SetJustifyH(inner)
        else
            b.name:SetPoint(vp .. outer, b, bp .. outer, 0, dy)
            -- cut long names before the value (or at the line's end without one)
            if db[PREFIX[b.unit] .. "Text"] == "none" then
                b.name:SetPoint(vp .. inner, b, bp .. inner, 0, dy)
            else
                b.name:SetPoint(vp .. inner, b.value, vp .. outer, side < 0 and -4 or 4, 0)
            end
            b.name:SetJustifyH(outer)
        end
    end
end

----------------------------------------------------------------------
-- Painting
----------------------------------------------------------------------
-- One reused table per unit, keys pre-built: this runs on every health
-- update, so no new table or string concatenation per call.
local CFG_KEYS, cfgCache = {}, {}
for unit, p in pairs(PREFIX) do
    CFG_KEYS[unit] = { show = p, colorMode = p .. "ColorMode", color = p .. "Color",
                       text = p .. "Text", name = p .. "Name", level = p .. "Level" }
    cfgCache[unit] = {}
end

local function Cfg(unit)
    local keys = CFG_KEYS[unit]
    local c = cfgCache[unit]
    for field, key in pairs(keys) do c[field] = db[key] end
    return c
end

local function PaintColor(b, c)
    local unit = b.unit
    local tex = b.bar:GetStatusBarTexture()
    if c.colorMode == "gradient" and gradientCurve and UnitHealthPercent then
        local col = UnitHealthPercent(unit, false, gradientCurve)
        if type(col) == "table" and col.GetRGB then
            tex:SetVertexColor(col:GetRGB())
            return
        end
    end
    local r, g, bl
    if c.colorMode == "class" then
        r, g, bl = ClassColor(unit)
    elseif c.colorMode == "reaction" then
        r, g, bl = ReactionColor(unit)
    end
    if not r then r, g, bl = unpack(c.color) end
    tex:SetVertexColor(r, g, bl)
end

local function PaintText(b, c)
    local unit = b.unit
    local fmt = c.text
    if plain(UnitIsDeadOrGhost(unit)) then
        b.value:SetText(fmt ~= "none" and "Dead" or "")
    elseif fmt == "none" then
        b.value:SetText("")
    else
        local cur, max = UnitHealth(unit), UnitHealthMax(unit)
        local pct
        if UnitHealthPercent and pctCurve then
            pct = UnitHealthPercent(unit, false, pctCurve)
        else
            local pc, pm = plain(cur), plain(max)
            pct = (pc and pm and pm > 0) and (pc / pm * 100) or 0
        end
        if fmt == "percent" then
            b.value:SetFormattedText("%d%%", pct)
        elseif fmt == "current" then
            b.value:SetFormattedText("%s", Abbrev(cur))
        elseif fmt == "curmax" then
            b.value:SetFormattedText("%s / %s", Abbrev(cur), Abbrev(max))
        else -- "both"
            b.value:SetFormattedText("%s  %d%%", Abbrev(cur), pct)
        end
    end

    if c.name then
        -- names/levels may be secret: no truthiness tests on them, straight into the formatter
        local name = UnitName(unit)
        if not issecret(name) and name == nil then name = "" end
        if c.level then
            local lvl = UnitLevel(unit)
            if not issecret(lvl) and (lvl == nil or lvl < 0) then lvl = "??" end
            b.name:SetFormattedText("%s |cffaaaaaa%s|r", name, lvl)
        else
            b.name:SetFormattedText("%s", name)
        end
    else
        b.name:SetText("")
    end
end

local function PaintHealth(b)
    local unit = b.unit
    b.bar:SetMinMaxValues(0, UnitHealthMax(unit))
    b.bar:SetValue(UnitHealth(unit))
end

local function Paint(b)
    local c = Cfg(b.unit)
    local exists = b.unit == "player" or plain(UnitExists(b.unit))
    if not (db.ufEnabled and c.show and exists) then
        b:Hide()
        return
    end
    b:Show()
    PaintHealth(b)
    PaintColor(b, c)
    PaintText(b, c)
end

----------------------------------------------------------------------
-- Public
----------------------------------------------------------------------
function ns.RefreshUnits()
    if not ready then return end
    local playerSide = db.ufSwap and 1 or -1
    Place(bars.player, playerSide)
    Place(bars.target, -playerSide)
    -- the small lines after the main ones: they're placed from them
    Place(bars.targettarget)
    Place(bars.focus)
    for _, b in pairs(bars) do Paint(b) end
    ns.SyncUnitClicks()
    if ns.RefreshAuras then ns.RefreshAuras() end
    if ns.RefreshCastBars then ns.RefreshCastBars() end
end

local ev = CreateFrame("Frame")
-- per-unit health repaint (fixed functions, so Coalesce can de-duplicate them)
local function PaintHealthPass(unit)
    local b = bars[unit]
    if not (b and b:IsShown()) then return end
    local c = Cfg(unit)
    PaintHealth(b)
    if c.colorMode == "gradient" then PaintColor(b, c) end
    PaintText(b, c)
end
-- full repaint (name / level / faction / flags): UNIT_FLAGS especially fires
-- often in combat, so this is coalesced to once a frame as well
local HEALTH_PAINT, FULL_PAINT = {}, {}
for unit in pairs(PREFIX) do
    HEALTH_PAINT[unit] = function() PaintHealthPass(unit) end
    FULL_PAINT[unit] = function() Paint(bars[unit]) end
end

-- The game sends no unit events for "targettarget", so while that line shows
-- it repaints on a short timer; UNIT_TARGET catches the target switching.
local TOT_EVERY = 0.2
local function ToTTick(self, elapsed)
    self.tick = (self.tick or 0) + elapsed
    if self.tick < TOT_EVERY then return end
    self.tick = 0
    Paint(self)
end

ev:SetScript("OnEvent", function(_, event, unit)
    if event == "PLAYER_REGEN_ENABLED" then
        if pendingSync then ns.SyncUnitClicks() end
        return
    end
    if event == "PLAYER_ENTERING_WORLD" then
        ns.SyncUnitClicks()
        for _, b in pairs(bars) do Paint(b) end
        return
    end
    if event == "PLAYER_TARGET_CHANGED" then
        Paint(bars.player)
        Paint(bars.target)
        return Paint(bars.targettarget)
    end
    if event == "PLAYER_FOCUS_CHANGED" then return Paint(bars.focus) end
    if event == "UNIT_TARGET" then
        if unit == "target" then ns.Coalesce(FULL_PAINT.targettarget) end
        return
    end
    local b = bars[unit]
    if not b or not b:IsShown() then return end
    if event == "UNIT_HEALTH" or event == "UNIT_MAXHEALTH" or event == "UNIT_HEALTH_FREQUENT" then
        -- UNIT_HEALTH and UNIT_HEALTH_FREQUENT arrive together: paint once a frame
        ns.Coalesce(HEALTH_PAINT[unit])
    else
        ns.Coalesce(FULL_PAINT[unit])
    end
end)

function ns.InitUnits()
    db = ns.db
    BuildCurves()
    for unit in pairs(PREFIX) do
        bars[unit] = MakeBar(unit)
        clicks[unit] = MakeClick(unit, bars[unit])
    end
    -- OnUpdate only runs while the line is shown
    bars.targettarget:SetScript("OnUpdate", ToTTick)
    -- the ring hides itself for non-rage forms; follow it
    ns.frame:HookScript("OnShow", function() ns.SyncUnitClicks() end)
    ns.frame:HookScript("OnHide", function() ns.SyncUnitClicks() end)
    ready = true
    ev:RegisterEvent("PLAYER_TARGET_CHANGED")
    ev:RegisterEvent("PLAYER_REGEN_ENABLED")
    ev:RegisterEvent("PLAYER_ENTERING_WORLD")
    pcall(ev.RegisterEvent, ev, "PLAYER_FOCUS_CHANGED") -- not every client has focus
    pcall(ev.RegisterUnitEvent, ev, "UNIT_TARGET", "target")
    -- a unit event takes at most two units per frame, so focus gets its own frame
    local evFocus = CreateFrame("Frame")
    evFocus:SetScript("OnEvent", ev:GetScript("OnEvent"))
    for _, e in ipairs({ "UNIT_HEALTH", "UNIT_MAXHEALTH", "UNIT_HEALTH_FREQUENT", "UNIT_NAME_UPDATE",
                         "UNIT_FACTION", "UNIT_LEVEL", "UNIT_FLAGS" }) do
        pcall(ev.RegisterUnitEvent, ev, e, "player", "target")
        pcall(evFocus.RegisterUnitEvent, evFocus, e, "focus")
    end
    ns.RefreshUnits()
end
