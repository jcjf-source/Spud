-- Spud cast bars: a thin bar under (or over) the player and target lines.
--
-- Cast timing can be secret on this client, so the fill runs on the engine's
-- timer: UnitCastingDuration / UnitChannelDuration hand back duration objects
-- and StatusBar:SetTimerDuration animates them. The time text comes from the
-- duration object straight into SetFormattedText. Clients without those APIs
-- fall back to the plain start/end times from UnitCastingInfo.

local ADDON, ns = ...
local FLAT = "Interface\\Buttons\\WHITE8X8"

local issecret = issecretvalue or function() return false end
local function plain(v) return not issecret(v) and v or nil end

local FAIL_HOLD = 0.6 -- seconds an interrupted / failed bar lingers, fading
local TIMER = Enum and Enum.StatusBarTimerDirection

local db, ready = nil, false
local casts = {} -- casts.player, casts.target

----------------------------------------------------------------------
-- Widgets
----------------------------------------------------------------------
local function MakeCast(unit)
    local f = CreateFrame("Frame", nil, ns.frame, "BackdropTemplate")
    f.unit = unit
    f:SetFrameLevel(ns.frame:GetFrameLevel() + 3)

    f.sb = CreateFrame("StatusBar", nil, f)
    f.sb:SetStatusBarTexture(FLAT) -- plain flat fill, no grain
    f.sb:SetMinMaxValues(0, 1)
    f.bg = f.sb:CreateTexture(nil, "BACKGROUND")
    f.bg:SetAllPoints()
    f.bg:SetTexture(FLAT)

    f.spark = f.sb:CreateTexture(nil, "OVERLAY")
    f.spark:SetColorTexture(1, 1, 1, 0.85)
    f.spark:SetWidth(2)

    f.iconHolder = CreateFrame("Frame", nil, f, "BackdropTemplate")
    f.icon = f.iconHolder:CreateTexture(nil, "ARTWORK")
    f.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    f.name = f.sb:CreateFontString(nil, "OVERLAY")
    f.time = f.sb:CreateFontString(nil, "OVERLAY")
    f:Hide()
    return f
end

----------------------------------------------------------------------
-- Layout
----------------------------------------------------------------------
local function Place(f)
    local line = ns.UnitLineFrame and ns.UnitLineFrame(f.unit)
    if not line then return end
    local side = line.side or -1           -- -1 left of the ring, 1 right
    local vertical = db.ufOrient == "vertical"
    local H = db.cbHeight
    local W = db.cbWidth > 0 and db.cbWidth or (vertical and db.ufLength or (line.w or db.ufLength))
    local showIcon = db.cbIcon
    if showIcon then W = W - H - 2 end      -- icon sits inside the line's width
    W = math.max(10, W)

    -- clear the line's own text when it's on the same side
    local gap = db.cbGap
    local above = db.cbSide == "above"
    local auraBlock = (not above and ns.AuraBlockHeight) and ns.AuraBlockHeight(f.unit) or 0
    if auraBlock > 0 then
        gap = gap + auraBlock -- below the target's buffs / divider / debuffs (includes its text)
    elseif not vertical and ((db.ufTextPos == "above") == above) then
        gap = gap + ns.UnitTextHeight(f.unit)
    end

    f:ClearAllPoints()
    f:SetSize(W, H)
    -- the icon goes at the line's outer end; the bar keeps to the ring end
    local outer = side < 0 and "LEFT" or "RIGHT"
    local inner = side < 0 and "RIGHT" or "LEFT"
    if above then
        f:SetPoint("BOTTOM" .. inner, line, "TOP" .. inner, 0, gap)
    else
        f:SetPoint("TOP" .. inner, line, "BOTTOM" .. inner, 0, -gap)
    end

    local bw = db.ufBorder and 1 or 0
    f.sb:ClearAllPoints()
    f.sb:SetPoint("TOPLEFT", bw, -bw)
    f.sb:SetPoint("BOTTOMRIGHT", -bw, bw)
    if db.ufBorder then
        f:SetBackdrop({ edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
        f:SetBackdropBorderColor(0, 0, 0, 0.9)
        f.iconHolder:SetBackdrop({ edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
        f.iconHolder:SetBackdropBorderColor(0, 0, 0, 0.9)
    else
        f:SetBackdrop(nil)
        f.iconHolder:SetBackdrop(nil)
    end
    f.bg:SetVertexColor(0.05, 0.05, 0.05, db.ufBgAlpha)

    -- fill grows away from the ring, like the health line
    local fromRight = side < 0
    if not db.ufFillFromRing then fromRight = not fromRight end
    f.sb:SetReverseFill(fromRight)
    f.spark:ClearAllPoints()
    f.spark:SetPoint("TOP", f.sb:GetStatusBarTexture(), "TOP" .. (fromRight and "LEFT" or "RIGHT"), 0, 0)
    f.spark:SetPoint("BOTTOM", f.sb:GetStatusBarTexture(), "BOTTOM" .. (fromRight and "LEFT" or "RIGHT"), 0, 0)

    f.iconHolder:ClearAllPoints()
    f.iconHolder:SetSize(H, H)
    f.iconHolder:SetPoint(inner, f, outer, side < 0 and -2 or 2, 0)
    f.icon:ClearAllPoints()
    f.icon:SetPoint("TOPLEFT", bw, -bw)
    f.icon:SetPoint("BOTTOMRIGHT", -bw, bw)
    f.iconHolder:SetShown(showIcon)

    -- name at the outer end, time at the ring end
    local size = db.cbFontSize
    ns.ApplyFont(f.name, "Cast", size, db.castTextColor)
    ns.ApplyFont(f.time, "Cast", size, db.castTextColor)
    f.name:ClearAllPoints()
    f.time:ClearAllPoints()
    f.name:SetPoint(outer, f.sb, outer, side < 0 and 3 or -3, 0)
    f.time:SetPoint(inner, f.sb, inner, side < 0 and -3 or 3, 0)
    f.name:SetPoint(inner, f.time, outer, side < 0 and -4 or 4, 0) -- clip long names before the time
    f.name:SetJustifyH(outer)
    f.name:SetWordWrap(false)
    f.name:SetShown(db.cbName)
    f.time:SetShown(db.cbTime)
end

local function Enabled(unit)
    return unit == "player" and db.cbPlayer or db.cbTarget
end

----------------------------------------------------------------------
-- Cast state
----------------------------------------------------------------------
local function Color(f, c)
    f.sb:GetStatusBarTexture():SetVertexColor(c[1], c[2], c[3])
end

local function OnUpdate(f, elapsed)
    if f.failing then
        f.failT = f.failT - elapsed
        if f.failT <= 0 then
            f.failing = nil
            f:SetScript("OnUpdate", nil)
            f:Hide()
        else
            f:SetAlpha(f.failT / FAIL_HOLD)
        end
        return
    end
    f.acc = (f.acc or 0) + elapsed
    if f.dur then
        if f.acc >= 0.05 then
            f.acc = 0
            if db.cbTime then pcall(f.time.SetFormattedText, f.time, "%.1f", f.dur:GetRemainingDuration()) end
        end
    elseif f.s then
        local now = GetTime()
        local p = (now - f.s) / math.max(0.001, f.e - f.s)
        p = p < 0 and 0 or p > 1 and 1 or p
        f.sb:SetValue(f.kind == "channel" and (1 - p) or p)
        if db.cbTime then f.time:SetFormattedText("%.1f", math.max(0, f.e - now)) end
        if now >= f.e then
            f:SetScript("OnUpdate", nil)
            f:Hide()
        end
    end
end

-- Begin or refresh from whatever the unit is casting now. false when nothing.
local function Start(f)
    local unit = f.unit
    local kind = "cast"
    local name, _, tex, startMS, endMS, _, _, notInt = UnitCastingInfo(unit)
    if type(name) == "nil" and UnitChannelInfo then
        kind = "channel"
        name, _, tex, startMS, endMS, _, notInt = UnitChannelInfo(unit)
    end
    if type(name) == "nil" then return false end

    f.kind, f.failing, f.dur, f.s, f.e = kind, nil, nil, nil, nil
    if not pcall(f.name.SetText, f.name, name) then f.name:SetText("") end
    if not pcall(f.icon.SetTexture, f.icon, tex) then f.icon:SetTexture(nil) end
    local locked = plain(notInt) -- secret: can't tell, use the normal colour
    Color(f, locked and db.cbNoIntColor or (kind == "channel" and db.cbChannelColor) or db.cbColor)

    local durFn = kind == "channel" and UnitChannelDuration or UnitCastingDuration
    local dur = TIMER and f.sb.SetTimerDuration and durFn and durFn(unit)
    if dur then
        f.dur = dur
        f.sb:SetMinMaxValues(0, 1)
        f.sb:SetTimerDuration(dur, nil,
            kind == "channel" and TIMER.RemainingTime or TIMER.ElapsedTime)
        if f.sb.SetToTargetValue then f.sb:SetToTargetValue() end
    else
        local s, e = plain(startMS), plain(endMS)
        if not (s and e) then return false end
        f.s, f.e = s / 1000, e / 1000
        f.sb:SetMinMaxValues(0, 1)
    end
    f.spark:Show()
    f:SetAlpha(1)
    f:Show()
    f:SetScript("OnUpdate", OnUpdate)
    return true
end

local function Fail(f, text)
    if not f:IsShown() then return end
    f.dur, f.s = nil, nil
    pcall(f.sb.SetValue, f.sb, 1) -- stop the timer at full
    Color(f, db.cbFailColor)
    f.spark:Hide()
    f.name:SetText(text)
    f.time:SetText("")
    f.failing, f.failT = true, FAIL_HOLD
    f:SetScript("OnUpdate", OnUpdate)
end

local function Preview(f)
    f.dur, f.s, f.failing = nil, nil, nil
    f:SetScript("OnUpdate", nil)
    f.sb:SetMinMaxValues(0, 1)
    pcall(f.sb.SetValue, f.sb, 0.6)
    Color(f, db.cbColor)
    f.name:SetText(f.unit == "player" and "Preview cast" or "Target cast")
    f.time:SetText("1.2")
    f.icon:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")
    f.spark:Show()
    f:SetAlpha(1)
    f:Show()
end

-- Re-read the unit and show / hide to match.
local function Sync(f)
    if not Enabled(f.unit) then
        f:SetScript("OnUpdate", nil)
        return f:Hide()
    end
    if Start(f) then return end
    if ns.configOpen then return Preview(f) end
    if not f.failing then
        f:SetScript("OnUpdate", nil)
        f:Hide()
    end
end

----------------------------------------------------------------------
-- Public
----------------------------------------------------------------------
function ns.RefreshCastBars()
    if not ready then return end
    for _, f in pairs(casts) do
        Place(f)
        Sync(f)
    end
end

local STOPS = {
    UNIT_SPELLCAST_STOP = true, UNIT_SPELLCAST_CHANNEL_STOP = true,
}
local FAILS = {
    UNIT_SPELLCAST_INTERRUPTED = "Interrupted", UNIT_SPELLCAST_FAILED = "Failed",
}

local ev = CreateFrame("Frame")
ev:SetScript("OnEvent", function(_, event, unit)
    if event == "PLAYER_TARGET_CHANGED" then
        local f = casts.target
        f.failing = nil
        return Sync(f)
    end
    local f = casts[unit]
    if not f or not Enabled(unit) then return end
    -- whatever happened, the unit may still be casting something (a failed
    -- instant pressed mid-cast reports FAILED for the instant, not this cast)
    if Start(f) then return end
    if FAILS[event] then
        return Fail(f, FAILS[event])
    end
    if STOPS[event] or event == "UNIT_SPELLCAST_SUCCEEDED" then
        if f.failing then return end
        f:SetScript("OnUpdate", nil)
        if ns.configOpen then return Preview(f) end
        f:Hide()
    end
end)

function ns.InitCastBars()
    db = ns.db
    casts.player = MakeCast("player")
    casts.target = MakeCast("target")
    ready = true
    ev:RegisterEvent("PLAYER_TARGET_CHANGED")
    for _, e in ipairs({ "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_FAILED",
                         "UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_DELAYED", "UNIT_SPELLCAST_SUCCEEDED",
                         "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_CHANNEL_UPDATE",
                         "UNIT_SPELLCAST_CHANNEL_STOP", "UNIT_SPELLCAST_INTERRUPTIBLE",
                         "UNIT_SPELLCAST_NOT_INTERRUPTIBLE" }) do
        pcall(ev.RegisterUnitEvent, ev, e, "player", "target")
    end
    ns.RefreshCastBars()
end
