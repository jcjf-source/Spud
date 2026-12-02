-- Spud unit auras (player and target): a 1px divider just under the unit's
-- line, exactly the line's length, always there while the line is (auras on
-- or off). Beyond the line's outer end, buffs sit level with the health bar
-- and debuffs level with the cast bar, which sits under the divider.
--
--   [ health ]   [ buffs ........ ]
--   ------------                      1px divider (health bar length)
--   [ cast   ]   [ debuffs ...... ]
--
-- Settings per unit: target keys are au<Key>, player keys are auP<Key>.
--
-- This client makes aura data secret in combat (GetAuraDataByIndex errors
-- while auras are restricted), so the icons come from the engine's own aura
-- containers (CustomAuraContainerTemplate): the engine picks the auras, sets
-- icon / cooldown / stacks / duration, and lays them out. Spud only builds
-- each button's regions in its initializer. Clients without containers fall
-- back to a plain scan of C_UnitAuras / UnitAura.

local ADDON, ns = ...
local FLAT = "Interface\\Buttons\\WHITE8X8"

local issecret = issecretvalue or function() return false end
local function plain(v) return not issecret(v) and v or nil end

local db, ready = nil, false
local useEngine
local units = {} -- units.player / units.target: per-unit state

local PREFIX = { target = "au", player = "auP" }

local function K(S, key) return db[S.prefix .. key] end

----------------------------------------------------------------------
-- Geometry
----------------------------------------------------------------------
-- Space under the line taken by its own text when that's below.
local function TextClear(S)
    if db.ufOrient ~= "vertical" and db.ufTextPos == "below" then return ns.UnitTextHeight(S.unit) end
    return 0
end

-- the unit's line is showing (the divider follows this)
local function LineOn(S)
    local on = S.unit == "player" and db.ufPlayer or db.ufTarget
    return db.ufEnabled and on
end

-- auras are on too (the icons follow this)
local function AurasOn(S) return LineOn(S) and K(S, "Enabled") end

-- How far below the unit's line the divider's bottom edge is (0 when the
-- line is off). The unit's cast bar adds this so it sits under the divider.
function ns.AuraBlockHeight(unit)
    local S = units[unit]
    if not (ready and S and LineOn(S)) then return 0 end
    return TextClear(S) + K(S, "Gap") + 1
end

local function LineLength(line)
    return db.ufOrient == "vertical" and db.ufLength or (line.w or db.ufLength)
end

local function PerRow(S)
    local sp = K(S, "Spacing")
    return math.max(1, math.floor((K(S, "Width") + sp) / (K(S, "Size") + sp)))
end

local function Cap(S, max) return math.min(max, PerRow(S) * math.max(1, K(S, "Rows"))) end

local function Filter(S, set)
    if set == "buffs" then return K(S, "BuffMine") and "HELPFUL|PLAYER" or "HELPFUL" end
    return K(S, "DebuffMine") and "HARMFUL|PLAYER" or "HARMFUL"
end

----------------------------------------------------------------------
-- Button regions (engine initializer: runs once per pooled button)
----------------------------------------------------------------------
local function MakeInit(S)
    return function(button)
        local size = K(S, "Size")
        button:SetSize(size, size)
        pcall(button.SetMouseClickEnabled, button, false) -- don't eat clicks meant for frames below

        local border = button:CreateTexture(nil, "BACKGROUND")
        border:SetPoint("TOPLEFT", -1, 1)
        border:SetPoint("BOTTOMRIGHT", 1, -1)
        border:SetColorTexture(0, 0, 0, 0.9)

        local icon = button:CreateTexture(nil, "ARTWORK")
        icon:SetAllPoints(button)
        icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

        local cd = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
        cd:SetAllPoints(button)
        cd:SetDrawEdge(false)
        cd:SetDrawBling(false)
        cd:SetReverse(true)
        cd:SetHideCountdownNumbers(true) -- the duration text does the numbers
        cd.noCooldownCount = true

        local carrier = CreateFrame("Frame", nil, button)
        carrier:SetAllPoints(button)
        carrier:SetFrameLevel(cd:GetFrameLevel() + 2)
        carrier:EnableMouse(false)
        -- fonts must be set before registering: the engine writes text immediately
        local stack = carrier:CreateFontString(nil, "OVERLAY")
        ns.ApplyFont(stack, "Auras", math.max(7, size * 0.45), db.auraTextColor)
        stack:SetPoint("BOTTOMRIGHT", 1, 0)
        local dur = carrier:CreateFontString(nil, "OVERLAY")
        ns.ApplyFont(dur, "Auras", math.max(7, size * 0.42), db.auraTextColor)
        dur:SetPoint("TOPLEFT", -1, 1) -- on the icon, so it never spills over the divider
        if not K(S, "Duration") then dur:SetAlpha(0) end

        button:SetIcon(icon)
        if K(S, "Swipe") then button:SetDurationCooldown(cd) else cd:Hide() end
        button:SetApplicationCount(stack, {})
        pcall(button.SetDurationText, button, dur, {})
    end
end

----------------------------------------------------------------------
-- Engine containers
----------------------------------------------------------------------
local function FlowDir(name)
    local F = AnchorUtil and AnchorUtil.FlowDirection
    return F and F[name]
end

local function SetLayout(c, anchorPoint, growH, growV, rowWidth)
    local f = c.SetFlowLayoutAnchorPoint or c.SetAuraLayoutAnchorPoint
    if f then f(c, anchorPoint) end
    f = c.SetFlowLayoutGrowthDirection or c.SetAuraLayoutGrowthDirection
    if f and growH and growV then f(c, growH, growV) end
    f = c.SetFlowLayoutPadding or c.SetAuraLayoutPadding
    if f then f(c, 0, 0, 0, 0) end
    f = c.SetFlowLayoutMaximumLineSize or c.SetAuraLayoutRowWidth
    if f then f(c, rowWidth) end
end

local function Release(c)
    if not c then return end
    pcall(c.SetUnit, c, nil)
    c:Hide()
end

-- Containers can't change their buttons once built, so a change of size,
-- count, filter or look builds fresh ones (rare: only from the options).
-- Each build makes the engine create a batch of 10 buttons through our
-- initializer (several ms), so builds are queued and run ONE PER FRAME
-- across all units, instead of four in the login frame.
local function MakeContainer(S, set, outward)
    local size, sp = K(S, "Size"), K(S, "Spacing")
    local up = set == "buffs"
    local c = CreateFrame("AuraContainer", nil, S.holder, "CustomAuraContainerTemplate")
    c:SetSize(1, 1)
    local corner = (up and "BOTTOM" or "TOP") .. (outward > 0 and "LEFT" or "RIGHT")
    SetLayout(c, corner, FlowDir(outward > 0 and "Right" or "Left"), FlowDir(up and "Up" or "Down"), K(S, "Width"))
    c:AddAuraGroup(set, Filter(S, set), {
        maxFrameCount = Cap(S, up and K(S, "BuffMax") or K(S, "DebuffMax")),
        initializeFrame = S.init,
        layout = { elementWidth = size, elementHeight = size, elementSpacing = sp, lineSpacing = sp },
    })
    c.corner = corner
    return c
end

local buildQueue = {}   -- { S, set, sig } waiting to be built
local lastBuildAt = -1  -- GetTime() of the frame that last built one
local Refresh           -- defined below

local function QueueBuild(S, outward, sig)
    Release(S.containers.buffs)
    Release(S.containers.debuffs)
    S.containers.buffs, S.containers.debuffs = nil, nil
    S.init = MakeInit(S)
    -- drop anything still queued for this unit (an older signature)
    for i = #buildQueue, 1, -1 do
        if buildQueue[i].S == S then table.remove(buildQueue, i) end
    end
    if K(S, "Buffs") then buildQueue[#buildQueue + 1] = { S = S, set = "buffs", sig = sig, outward = outward } end
    if K(S, "Debuffs") then buildQueue[#buildQueue + 1] = { S = S, set = "debuffs", sig = sig, outward = outward } end
end

local function DrainOne()
    if #buildQueue == 0 then return end
    local now = GetTime()
    if now ~= lastBuildAt then
        lastBuildAt = now
        local job = table.remove(buildQueue, 1)
        if job.S.builtSig == job.sig then -- still current
            job.S.containers[job.set] = ns.Measure("auras: build an aura container", MakeContainer, job.S, job.set, job.outward)
            Refresh(job.S) -- position it, bind the unit, show it
        end
    end
    if #buildQueue > 0 then C_Timer.After(0, DrainOne) end
end

----------------------------------------------------------------------
-- Fallback: plain scan (clients without aura containers)
----------------------------------------------------------------------
local function FallbackIcon(S, set, i)
    local list = S.fallback[set]
    if list[i] then return list[i] end
    local f = CreateFrame("Frame", nil, S.holder)
    f.border = f:CreateTexture(nil, "BACKGROUND")
    f.border:SetPoint("TOPLEFT", -1, 1)
    f.border:SetPoint("BOTTOMRIGHT", 1, -1)
    f.border:SetColorTexture(0, 0, 0, 0.9)
    f.icon = f:CreateTexture(nil, "ARTWORK")
    f.icon:SetAllPoints()
    f.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    f.cd = CreateFrame("Cooldown", nil, f, "CooldownFrameTemplate")
    f.cd:SetAllPoints()
    f.cd:SetDrawEdge(false)
    f.cd:SetReverse(true)
    f.cd:SetHideCountdownNumbers(true)
    f.count = f:CreateFontString(nil, "OVERLAY")
    list[i] = f
    return f
end

local function ReadAura(unit, i, filter)
    if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
        local ok, a = pcall(C_UnitAuras.GetAuraDataByIndex, unit, i, filter)
        if not ok then return false end -- restricted: keep what's shown
        if not a then return nil end
        return a.icon, a.applications, a.duration, a.expirationTime
    elseif UnitAura then
        local name, icon, count, _, duration, expires = UnitAura(unit, i, filter)
        if not name then return nil end
        return icon, count, duration, expires
    end
end

local function FallbackFill(S, set, up, outward)
    local list = S.fallback[set]
    local size, sp = K(S, "Size"), K(S, "Spacing")
    local perRow = PerRow(S)
    local max = Cap(S, set == "buffs" and K(S, "BuffMax") or K(S, "DebuffMax"))
    local corner = (up and "BOTTOM" or "TOP") .. (outward > 0 and "LEFT" or "RIGHT")
    local shown = 0
    for i = 1, 40 do
        if shown >= max then break end
        local icon, count, duration, expires = ReadAura(S.unit, i, Filter(S, set))
        if icon == false then return end
        if not icon then break end
        shown = shown + 1
        local f = FallbackIcon(S, set, shown)
        f:SetSize(size, size)
        local col, row = (shown - 1) % perRow, math.floor((shown - 1) / perRow)
        f:ClearAllPoints()
        f:SetPoint(corner, S.anchors[set], corner,
            outward * col * (size + sp), (up and 1 or -1) * row * (size + sp))
        f.icon:SetTexture(icon)
        ns.ApplyFont(f.count, "Auras", math.max(7, size * 0.45), db.auraTextColor)
        f.count:SetPoint("BOTTOMRIGHT", 1, 0)
        local c = plain(count)
        f.count:SetText((c and c > 1) and c or "")
        local d, e = plain(duration), plain(expires)
        if K(S, "Swipe") and d and e and d > 0 then f.cd:SetCooldown(e - d, d) else f.cd:Clear() end
        f:Show()
    end
    for i = shown + 1, #list do list[i]:Hide() end
end

----------------------------------------------------------------------
-- Divider: always the health line's length, shown whenever the line is,
-- whether or not auras are on (the target's only with a target).
----------------------------------------------------------------------
local function SizeDivider(S)
    if not (ready and S.holder:IsShown()) then return end
    local exists = S.unit == "player" or (plain(UnitExists(S.unit)) and true or false)
    S.divider:SetShown(exists or ns.configOpen or false)
    S.divider:SetWidth(S.lineLen)
end

----------------------------------------------------------------------
-- Layout
----------------------------------------------------------------------
local function Signature(S, outward)
    local parts = { outward, db.font, db.fontAuras or "", db.fontOutline }
    for _, k in ipairs({ "Size", "Spacing", "Rows", "Width", "BuffMax", "DebuffMax",
                         "Buffs", "Debuffs", "BuffMine", "DebuffMine", "Swipe", "Duration" }) do
        parts[#parts + 1] = tostring(K(S, k))
    end
    return table.concat(parts, "|")
end

Refresh = function(S) -- forward-declared above (DrainOne calls it)
    local line = ns.UnitLineFrame and ns.UnitLineFrame(S.unit)
    if not (line and LineOn(S)) then
        S.holder:Hide()
        return
    end
    S.holder:Show()
    local aurasOn = AurasOn(S)

    local outward = (line.side or 1) > 0 and 1 or -1 -- right of the ring: grow right
    local inner = outward > 0 and "LEFT" or "RIGHT"
    local lineLen = LineLength(line)

    -- divider: just under the line (and its text), from the ring end outward
    S.divider:ClearAllPoints()
    S.divider:SetPoint("TOP" .. inner, line, "BOTTOM" .. inner, 0, -(TextClear(S) + K(S, "Gap")))
    S.divider:SetHeight(1)
    S.lineLen = lineLen -- width set by SizeDivider below
    local c = K(S, "LineColor")
    S.divider:SetColorTexture(c[1], c[2], c[3], K(S, "LineAlpha"))

    -- anchors for the icon columns: beyond the line's end, either side of the divider
    -- Lined up: buffs sit as far above the divider as the health bar does, and
    -- debuffs hang as far below it as the cast bar does. Otherwise one shared gap.
    local x = outward * (lineLen + K(S, "ColGap"))
    local padUp, padDown = K(S, "Pad"), K(S, "Pad")
    if K(S, "Match") then
        padUp = TextClear(S) + K(S, "Gap") -- the health bar's bottom edge to the divider
        padDown = db.cbGap                -- the divider to the cast bar's top edge
    end
    S.anchors.buffs:ClearAllPoints()
    S.anchors.buffs:SetPoint("BOTTOM" .. inner, S.divider, "TOP" .. inner, x, padUp)
    S.anchors.debuffs:ClearAllPoints()
    S.anchors.debuffs:SetPoint("TOP" .. inner, S.divider, "BOTTOM" .. inner, x, -padDown)

    if useEngine then
        if aurasOn then
            local sig = Signature(S, outward)
            if sig ~= S.builtSig then
                S.builtSig = sig
                QueueBuild(S, outward, sig)
                C_Timer.After(0, DrainOne) -- built over the next frames, one each
            end
        end
        for set, a in pairs(S.anchors) do
            local ct = S.containers[set]
            if ct and aurasOn then
                ct:ClearAllPoints()
                ct:SetPoint(ct.corner, a, ct.corner)
                ct:SetUnit(S.unit)
                ct:UpdateAllAuras()
                ct:Show()
            elseif ct then
                ct:Hide() -- auras off: the divider stays, the icons go
            end
        end
    else
        for _, set in ipairs({ "buffs", "debuffs" }) do
            for _, f in ipairs(S.fallback[set]) do f:Hide() end
        end
        if aurasOn and K(S, "Buffs") then FallbackFill(S, "buffs", true, outward) end
        if aurasOn and K(S, "Debuffs") then FallbackFill(S, "debuffs", false, outward) end
    end
    SizeDivider(S)
end

function ns.RefreshAuras()
    if not ready then return end
    for _, S in pairs(units) do Refresh(S) end
end

----------------------------------------------------------------------
-- Init
----------------------------------------------------------------------
-- unitChanged: the token now points at a different unit (a target swap).
local function OnAuraChange(S, unitChanged)
    if not useEngine then return Refresh(S) end -- fallback icons: redraw (sizes the divider too)
    if unitChanged and AurasOn(S) then
        -- The engine only re-parses on UNIT_AURA or show/hide, and a target
        -- swap fires neither: without this the old target's auras stay up (or
        -- the new target's never appear). UpdateAllAuras marks it dirty.
        for _, ct in pairs(S.containers) do ct:UpdateAllAuras() end
    end
    -- containers watch UNIT_AURA themselves; the divider only needs to
    -- follow whether the unit exists
    SizeDivider(S)
end

local ev = CreateFrame("Frame")
ev:SetScript("OnEvent", function(_, event, unit)
    if event == "PLAYER_TARGET_CHANGED" then return OnAuraChange(units.target, true) end
    if event == "PLAYER_ENTERING_WORLD" then -- zoning / loading screens: re-read both
        for _, S in pairs(units) do OnAuraChange(S, true) end
        return
    end
    -- UNIT_AURA: only the fallback (no engine) path redraws icons itself
    if units[unit] and not useEngine then OnAuraChange(units[unit]) end
end)

local function NewUnit(unit)
    local S = { unit = unit, prefix = PREFIX[unit], containers = {}, anchors = {},
                fallback = { buffs = {}, debuffs = {} }, lineLen = 0 }
    S.holder = CreateFrame("Frame", nil, ns.frame)
    S.holder:SetAllPoints(ns.frame)
    S.holder:SetFrameLevel(ns.frame:GetFrameLevel() + 3)
    S.divider = S.holder:CreateTexture(nil, "ARTWORK")
    S.divider:SetTexture(FLAT)
    for _, set in ipairs({ "buffs", "debuffs" }) do
        local a = CreateFrame("Frame", nil, S.holder)
        a:SetSize(1, 1)
        S.anchors[set] = a
    end
    return S
end

function ns.InitAuras()
    db = ns.db
    if C_AddOns and C_AddOns.IsAddOnLoaded and not C_AddOns.IsAddOnLoaded("Blizzard_AuraContainer") then
        pcall(C_AddOns.LoadAddOn, "Blizzard_AuraContainer")
    end
    units.player = NewUnit("player")
    units.target = NewUnit("target")
    useEngine = pcall(function()
        local probe = CreateFrame("AuraContainer", nil, units.target.holder, "CustomAuraContainerTemplate")
        probe:Hide()
    end)

    ready = true
    ev:RegisterEvent("PLAYER_TARGET_CHANGED")
    ev:RegisterEvent("PLAYER_ENTERING_WORLD")
    pcall(ev.RegisterUnitEvent, ev, "UNIT_AURA", "player", "target")
    ns.RefreshAuras()
end
