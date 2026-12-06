-- Spud: a circular, flat-textured power ring you can unlock and drag anywhere.
-- Started as a rage ring; it now follows any class's power (Classes.lua).
--
-- This client hands addons power as a *secret* value in combat: Lua may not
-- compare it or do arithmetic on it. So the ring never touches the number.
-- It is built from 100 wedge textures, and each wedge's alpha comes from
-- UnitPowerPercent() run through a step curve, evaluated by the engine.
--
-- Settings are kept per class: SpudDB.profiles[CLASS].

local ADDON, ns = ...
local MEDIA = "Interface\\AddOns\\" .. ADDON .. "\\media\\"
local RAGE = (Enum and Enum.PowerType and Enum.PowerType.Rage) or 1
local SEGMENTS = 100
local POWER = RAGE -- power type the ring currently shows (set by ResolvePower)

-- Outer radius is 124px of a 256px canvas; inner radius per thickness.
local INNER = { thin = 110, medium = 100, thick = 86 }
local OUTER = 124

local defaults = {
    point = "CENTER", relPoint = "CENTER", x = 0, y = -180,
    size = 110,
    thickness = "medium",
    locked = false,
    showText = true,
    hideWhenIdle = false, -- fade out when idle out of combat (0 rage/runic, full mana/energy/focus)
    clockwise = true,
    start = 9,            -- clock position the fill starts from
    arc = 360,            -- degrees of ring; 180 = half ring
    power = "auto",       -- auto (follows forms/stances) | mana | rage | energy | focus | runic
    powerText = "auto",   -- auto (percent for mana) | value | percent
    colorMode = "power",  -- power (colour per power type) | custom
    color = { 0.86, 0.17, 0.17 },
    alpha = 1,
    swing = true,         -- thin main-hand swing ring around the outside
    swingPad = 3,         -- pixels between the rage ring and the swing ring
    swingColor = { 0.92, 0.92, 0.92 },
    queueIcon = true,     -- faint icon at the swing ring's end while Heroic Strike / Cleave is queued
    queueIconAlpha = 0.5,
    queueIconGap = 4,     -- pixels between the outermost ring and the icon
    queueIconAngle = 270, -- degrees clockwise from 12 o'clock (270 = 9 o'clock, left)
    queueIconSize = 22,
    queueIconShape = "round",  -- round | square | diamond
    queueIconBorder = "dark",  -- none | dark | rage | swing
    queueIconGrey = false,     -- greyscale icon
    queueIconPulse = false,    -- gentle breathing pulse while queued
    queueIconPlace = "ring",   -- ring (around the outside) | centre (fills the middle)
    queueCentreScale = 0.85,   -- centre mode: fraction of the ring's inner diameter
    queueCentreAlpha = 0.35,   -- centre mode: opacity (the rage number stays on top)
    -- tracked cooldowns (Cooldowns.lua); spells the character doesn't know are skipped
    cdEnabled = true,
    -- spell lists live in cdSpecs (built from the class defaults with the profile)
    cdPerSpec = false,    -- separate lists per specialisation / talent group
    cdLayout = "arc",     -- arc | below | above | left | right
    cdAngle = 180,        -- arc centre, degrees clockwise from 12 (180 = bottom)
    cdGap = 6,
    cdSize = 24,
    cdSpacing = 4,
    cdShape = "square",
    cdBorder = "dark",
    cdNumbers = true,
    cdOnlyActive = false,
    cdDesat = true,
    cdAlpha = 1,
    -- glow (per spell: cdGlow[spellID] = true, shared by every list)
    cdGlow = {},          -- filled from the class defaults
    cdGlowStyle = "halo", -- none | halo | outline | both
    cdGlowColor = { 1, 0.82, 0.3 },
    cdGlowAlpha = 0.9,
    cdGlowPulse = true,
    cdGlowPop = true,
    -- usability
    cdNoRage = "tint",    -- tint | fade | off
    cdNoRageColor = { 0.45, 0.55, 1 },
    cdUnusable = "dim",   -- dim | fade | hide | off
    cdRange = true,
    cdRangeColor = { 1, 0.3, 0.3 },
    -- unit lines (Units.lua): player + target health either side of the ring
    ufEnabled = true,
    ufClickable = true,      -- left-click targets, right-click opens the unit menu
    ufTooltip = true,        -- unit tooltip on hover
    ufOrient = "horizontal", -- horizontal | vertical
    ufSwap = false,          -- false: player left, target right
    ufLength = 120,
    ufThickness = 6,
    ufGap = 40,              -- from the outermost ring (0-200)
    ufOffset = 0,            -- vertical nudge
    ufFillFromRing = true,
    ufBorder = true,
    ufBgAlpha = 0.6,
    ufTextPos = "above",     -- above | below (horizontal lines)
    ufFontSize = 11,
    ufPlayer = true,
    ufPlayerColorMode = "class", -- class | gradient | custom
    ufPlayerColor = { 0.3, 0.8, 0.3 },
    ufPlayerText = "percent",    -- none | percent | current | curmax | both
    ufPlayerName = true,
    ufPlayerLevel = true,
    ufTarget = true,
    ufTargetColorMode = "reaction", -- reaction | class | gradient | custom
    ufTargetColor = { 0.85, 0.2, 0.2 },
    ufTargetText = "percent",
    ufTargetName = true,
    ufTargetLevel = true,
    -- small lines: target of target over the target line, focus over the player line
    ufMiniSide = "above",    -- above | below their main line
    ufMiniLength = 80,
    ufMiniThickness = 4,
    ufMiniGap = 4,           -- past the main line's text / cast bar
    ufToT = true,
    ufToTColorMode = "reaction",
    ufToTColor = { 0.85, 0.2, 0.2 },
    ufToTText = "none",
    ufToTName = true,
    ufToTLevel = false,
    ufFocus = true,
    ufFocusColorMode = "reaction",
    ufFocusColor = { 0.6, 0.4, 0.9 },
    ufFocusText = "none",
    ufFocusName = true,
    ufFocusLevel = false,
    -- cast bars (CastBars.lua): under / over the player and target lines
    cbPlayer = true,
    cbTarget = true,
    cbSide = "below",        -- below | above the line
    cbGap = 3,
    cbHeight = 14,
    cbWidth = 0,             -- 0 = match the line
    cbIcon = true,
    cbName = true,
    cbTime = true,
    cbFontSize = 10,
    cbColor = { 1, 0.75, 0.2 },
    cbChannelColor = { 0.35, 0.7, 1 },
    cbNoIntColor = { 0.6, 0.6, 0.6 },
    cbFailColor = { 0.85, 0.2, 0.2 },
    -- target auras (Auras.lua): buffs over a 1px divider, debuffs under it
    auraEdit = "target",   -- which unit the Auras tab is editing
    auEnabled = true,
    auBuffs = true,
    auDebuffs = true,
    auBuffMine = false,      -- only buffs you cast
    auDebuffMine = false,    -- only debuffs you cast
    auBuffMax = 12,
    auDebuffMax = 12,
    auRows = 1,
    auSize = 18,
    auSpacing = 2,
    auGap = 3,               -- from the target line (and its text) down to the divider
    auMatch = true,          -- icons sit the same distance from the divider as the health / cast bars
    auPad = 2,               -- between the icons and the divider (when not matched)
    auColGap = 6,            -- between the line's outer end and the aura icons
    auWidth = 160,           -- width of the aura icon area past the line (the divider runs under it)
    auLineColor = { 1, 1, 1 },
    auLineAlpha = 0.35,
    auSwipe = true,
    auDuration = true,
    -- fonts (Fonts.lua); "" per-element face = same as the main font
    font = "Default",
    fontOutline = "outline", -- none | outline | thick
    fontShadow = false,
    fontRage = "",
    fontUnits = "",
    fontCD = "",
    fontCast = "",
    castTextColor = { 1, 1, 1 },
    fontAuras = "",
    auraTextColor = { 1, 1, 1 },
    rageTextSize = 0,        -- 0 = scale with the ring
    rageTextColor = { 1, 1, 1 },
    unitTextColor = { 1, 1, 1 },
    cdTextSize = 0,          -- 0 = scale with the icon
    cdTextColor = { 1, 1, 1 },
    minimap = true,       -- show the minimap button
    minimapAngle = 200,   -- degrees around the minimap
    -- action bars (ActionBars.lua): shared look; per-bar settings below
    abEdit = 1,           -- which bar the options window is editing
    abShape = "square",
    abBorder = true,
    abShowEmpty = false,
    abHotkeys = true,
    abNumbers = true,
    abShowGCD = false,
    abRange = true,
    abTooltips = true,
    abLocked = true,      -- shift-drag to move spells off a locked bar
}

-- Per-bar defaults: ab<n><Key>. All off until turned on.
do
    local per = {
        Enabled = false,
        Source = "slots",  -- slots (a fixed action page) | stance (main bar, pages with stance/form)
        Page = 1,          -- action page 1-10 for "slots": page p = slots (p-1)*12+1 .. p*12
        Count = 12, PerRow = 12, Size = 26, Spacing = 3,
        Anchor = "ring",   -- ring | player | target
        Side = "below",    -- below | above | left | right
        Gap = 40, X = 0, Y = 0,
        Show = "always",   -- always | combat | target | either
        Alpha = 1,
    }
    local first = { -- bar 1: the main bar, following stance pages, under the ring
        Source = "stance", Gap = 40 }
    local second = { -- bar 2: bottom-left bar's slots, under bar 1
        Page = 6, Gap = 72 }
    for n = 1, 4 do
        for k, v in pairs(per) do defaults["ab" .. n .. k] = v end
    end
    for k, v in pairs(first) do defaults["ab1" .. k] = v end
    for k, v in pairs(second) do defaults["ab2" .. k] = v end
    defaults.ab3Anchor, defaults.ab3Side, defaults.ab3Gap = "player", "below", 6
    defaults.ab4Anchor, defaults.ab4Side, defaults.ab4Gap = "target", "below", 6
    defaults.ab3Count, defaults.ab3PerRow, defaults.ab3Page = 6, 6, 3
    defaults.ab4Count, defaults.ab4PerRow, defaults.ab4Page = 6, 6, 4
end

-- Stance / form bar: abS<Key>, same meaning as the action bars' settings.
do
    local stance = {
        Enabled = false, PerRow = 10, Size = 24, Spacing = 3,
        Anchor = "ring", Side = "above", Gap = 8, X = 0, Y = 0,
        Show = "always", Alpha = 1,
    }
    for k, v in pairs(stance) do defaults["abS" .. k] = v end
end

-- Player auras: the same settings as the target's (au<Key>), as auP<Key>.
do
    local copies = {}
    for k, v in pairs(defaults) do
        local rest = k:match("^au(%u.*)$")
        if rest then
            copies["auP" .. rest] = type(v) == "table" and { unpack(v) } or v
        end
    end
    for k, v in pairs(copies) do defaults[k] = v end
end

-- Swing ring band in its 256px texture (media/swing_wedge.tga).
local SWING_IN, SWING_OUT = 117, 124
local SWING_HOLD = 0.6 -- seconds the swing ring stays full waiting for the next swing
local MAINHAND = (Enum and Enum.PlayerSwingType and Enum.PlayerSwingType.MainHand) or 0

local db
local frame, overlay, disc, edgeFull, text, label
local bgSegs, fillSegs, edgeSegs = {}, {}, {}
local curves, idleCurve = {}, nil
local swingFrame, swingBg, swingFill = nil, {}, {}
local ringShapeKey, ringColorKey -- what the ring segments were last styled with
local swingStart, swingDur, swingLit = 0, 0, 0

local issecret = issecretvalue or function() return false end
local secretSafe = UnitPowerPercent and C_CurveUtil and C_CurveUtil.CreateCurve
    and Enum and Enum.LuaCurveType

local printHex
local function Print(msg)
    if not printHex then
        local _, class = UnitClass("player")
        local c = class and not issecret(class) and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
        printHex = c and ("%02x%02x%02x"):format(c.r * 255, c.g * 255, c.b * 255) or "d63a3a"
    end
    DEFAULT_CHAT_FRAME:AddMessage("|cff" .. printHex .. "Spud|r: " .. msg)
end

local function CopyDefaults(src, dst)
    for k, v in pairs(src) do
        if dst[k] == nil then
            dst[k] = type(v) == "table" and CopyDefaults(v, {}) or v
        end
    end
    return dst
end

-- A fresh profile for a class: shared defaults plus the class's spells.
local function NewProfile(class, into)
    local p = into or {}
    local cd = ns.ClassData(class)
    -- spell lists: Always + per stance/form (see Cooldowns.lua)
    local set = { always = {}, forms = {} }
    for _, id in ipairs(cd.cds) do set.always[#set.always + 1] = id end
    for form, ids in pairs(cd.forms or {}) do
        set.forms[form] = {}
        for _, id in ipairs(ids) do set.forms[form][#set.forms[form] + 1] = id end
    end
    p.cdSpecs = { [1] = set }
    p.cdGlow = {}
    for _, id in ipairs(cd.glow) do p.cdGlow[id] = true end
    if cd.swing == false then p.swing = false end
    return CopyDefaults(defaults, p)
end

-- SpudDB.profiles[CLASS]. Settings saved before profiles existed were made
-- on a warrior (Spud was rage-only), so they become the warrior profile.
local function LoadProfile()
    SpudDB = SpudDB or {}
    if not SpudDB.profiles then
        local legacy
        if next(SpudDB) then
            legacy = {}
            for k, v in pairs(SpudDB) do legacy[k] = v end
            wipe(SpudDB)
            legacy.colorMode = legacy.colorMode or "custom" -- keep the colour they picked
        end
        SpudDB.profiles = { WARRIOR = legacy }
    end
    -- v2: new unit line defaults. Only values still on the old defaults move.
    if (SpudDB.version or 1) < 2 then
        for _, prof in pairs(SpudDB.profiles) do
            if prof.ufGap == nil or prof.ufGap == 8 then prof.ufGap = 40 end
            if prof.ufGap < 0 then prof.ufGap = 0 end
            if prof.ufPlayerName == false then prof.ufPlayerName = true end
            if prof.ufPlayerLevel == false then prof.ufPlayerLevel = true end
        end
        SpudDB.version = 2
    end
    -- v3: aura dividers are static (aura counts can't be read in combat on
    -- this client, so a growing divider froze at its pre-combat length)
    if SpudDB.version < 3 then
        for _, prof in pairs(SpudDB.profiles) do
            prof.auGrow, prof.auPGrow = false, false
        end
        SpudDB.version = 3
    end
    local class = ns.PlayerClass()
    local p = SpudDB.profiles[class]
    if not p then
        p = NewProfile(class)
        SpudDB.profiles[class] = p
    else
        CopyDefaults(defaults, p)
    end
    return p
end

-- Copy another class's layout and look, keeping this class's own spells and power choice.
local CLASS_KEYS = { cdList = true, cdSpecs = true, cdPerSpec = true, cdGlow = true, power = true }
local function DeepCopy(v)
    if type(v) ~= "table" then return v end
    local t = {}
    for k, x in pairs(v) do t[k] = DeepCopy(x) end
    return t
end
function ns.CopyProfileFrom(class)
    local src = SpudDB.profiles[class]
    if not src or src == ns.db then return false end
    for k, v in pairs(src) do
        if not CLASS_KEYS[k] then ns.db[k] = DeepCopy(v) end
    end
    return true
end
function ns.OtherProfiles()
    local list = {}
    for class in pairs(SpudDB.profiles) do
        if SpudDB.profiles[class] ~= ns.db then list[#list + 1] = class end
    end
    table.sort(list)
    return list
end

local function StepCurve(threshold, below, above)
    local c = C_CurveUtil.CreateCurve()
    c:SetType(Enum.LuaCurveType.Step)
    c:AddPoint(0, below)
    c:AddPoint(threshold, above)
    return c
end

----------------------------------------------------------------------
-- Power -> ring
----------------------------------------------------------------------
-- The player's active power (changes with druid forms). Secret -> keep the last one.
local activePower = RAGE
local function ActivePower()
    local pt = UnitPowerType("player")
    if not issecret(pt) and pt then activePower = pt end
    return activePower
end

-- Which power the ring shows. Returns true when it changed.
local function ResolvePower()
    local pt = db.power ~= "auto" and ns.POWER_TYPE[db.power] or ActivePower()
    local changed = pt ~= POWER
    POWER = pt
    return changed
end

-- A fixed power choice hides the ring while it isn't the active one
-- (e.g. a druid set to Rage outside bear form).
local function PowerShown()
    if db.power == "auto" then return true end
    return ActivePower() == POWER
end

local function RingColor()
    if db.colorMode == "power" and ns.POWER_COLOR[POWER] then
        return unpack(ns.POWER_COLOR[POWER])
    end
    return unpack(db.color)
end
ns.RingColor = RingColor

local function TextIsPercent()
    if db.powerText == "auto" then return POWER == (ns.POWER_TYPE.mana) end
    return db.powerText == "percent"
end

local function UpdateFill()
    if secretSafe then
        for i = 1, SEGMENTS do
            fillSegs[i]:SetAlpha(UnitPowerPercent("player", POWER, false, curves[i]))
        end
    else
        -- Plain-number fallback for clients without the curve API.
        local cur, max = UnitPower("player", POWER), UnitPowerMax("player", POWER)
        if not max or max <= 0 then max = 100 end
        local pct = cur / max
        for i = 1, SEGMENTS do
            fillSegs[i]:SetAlpha(pct >= (i - 0.5) / SEGMENTS and 1 or 0)
        end
    end
    if db.showText then
        if TextIsPercent() then
            local scale = CurveConstants and CurveConstants.ScaleTo100
            local pct
            if secretSafe and scale then
                pct = UnitPowerPercent("player", POWER, false, scale)
            else
                local cur, max = UnitPower("player", POWER), UnitPowerMax("player", POWER)
                pct = (max and max > 0) and cur / max * 100 or 0
            end
            -- mana shows a bare number (no % sign); other powers keep the sign
            local fmt = POWER == ns.POWER_TYPE.mana and "%d" or "%d%%"
            pcall(text.SetFormattedText, text, fmt, pct)
        else
            -- Widget setters accept secret values; try both forms in case one is refused.
            local v = UnitPower("player", POWER)
            if not pcall(text.SetText, text, v) then
                pcall(text.SetFormattedText, text, "%d", v)
            end
        end
    end
end

local function UpdateVisibility()
    if not frame then return end
    if not db.locked then
        frame:Show()
        frame:SetAlpha(db.alpha)
        return
    end
    if not PowerShown() then
        frame:Hide()
        return
    end
    frame:Show()
    if db.hideWhenIdle and not UnitAffectingCombat("player") then
        if secretSafe then
            frame:SetAlpha(UnitPowerPercent("player", POWER, false, idleCurve))
        else
            local cur, max = UnitPower("player", POWER), UnitPowerMax("player", POWER)
            local idle
            if ns.POWER_EMPTY_IDLE[POWER] then idle = cur <= 0 else idle = cur >= max end
            frame:SetAlpha(idle and 0 or db.alpha)
        end
    else
        frame:SetAlpha(db.alpha)
    end
end

local function Update()
    UpdateVisibility()
    -- a hidden ring (power not active) needn't be redrawn; it is on show
    if frame:IsShown() then UpdateFill() end
end

----------------------------------------------------------------------
-- Swing timer (PLAYER_SWING gives a plain, non-secret duration)
----------------------------------------------------------------------
-- k = how many segments are lit (fractional: the leading one is partly faded in)
local function PaintSwing(k)
    local lo = math.max(1, math.floor(math.min(k, swingLit)))
    local hi = math.min(SEGMENTS, math.ceil(math.max(k, swingLit)) + 1)
    for i = lo, hi do
        local a = k - (i - 1)
        swingFill[i]:SetAlpha(a < 0 and 0 or a > 1 and 1 or a)
    end
    swingLit = k
end

local function OnSwingUpdate(self)
    local elapsed = GetTime() - swingStart
    if elapsed < swingDur then
        PaintSwing(elapsed / swingDur * SEGMENTS)
    elseif elapsed < swingDur + SWING_HOLD then
        PaintSwing(SEGMENTS)
    else
        PaintSwing(0)
        self:SetScript("OnUpdate", nil)
    end
end

----------------------------------------------------------------------
-- On-next-swing queue (Heroic Strike / Cleave): faint icon at the swing ring's end
----------------------------------------------------------------------
local QUEUE_SPELLS = {} -- this class's on-next-swing attacks, filled at login from Classes.lua
local queueHolder, queueIcon, queueBorder, queueMask, queuePulse
local SHAPE_TEX = {
    round = MEDIA .. "disc",
    square = "Interface\\Buttons\\WHITE8X8",
    diamond = MEDIA .. "diamond",
}

local function ResolveQueueNames()
    for _, q in ipairs(QUEUE_SPELLS) do
        local name = C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(q.id)
        if not name and GetSpellInfo then name = GetSpellInfo(q.id) end
        q.name = (name and not issecret(name)) and name or nil

        local tex = C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(q.id)
        if not tex and GetSpellTexture then tex = GetSpellTexture(q.id) end
        q.icon = (tex and not issecret(tex)) and tex or "Interface\\Icons\\INV_Misc_QuestionMark"
    end
end

local function IsQueued(name)
    local cur
    if C_Spell and C_Spell.IsCurrentSpell then
        cur = C_Spell.IsCurrentSpell(name)
    elseif IsCurrentSpell then
        cur = IsCurrentSpell(name)
    end
    return not issecret(cur) and cur and true or false
end

local function UpdateQueueIcon()
    local found
    if db.queueIcon then
        for _, q in ipairs(QUEUE_SPELLS) do
            if not q.name then ResolveQueueNames() end -- spell data may load late
            if q.name and IsQueued(q.name) then found = q; break end
        end
        if not found and ns.configOpen then found = QUEUE_SPELLS[1] end -- preview while the options window is open
    end
    if found then
        queueIcon:SetTexture(found.icon)
        queueHolder:Show()
        if db.queueIconPulse then
            if not queuePulse:IsPlaying() then queuePulse:Play() end
        else
            queuePulse:Stop()
        end
    else
        queueHolder:Hide()
        queuePulse:Stop()
    end
end

local function OnSwing(duration, swingType)
    if issecret(duration) or issecret(swingType) then return end
    if swingType ~= MAINHAND or not duration or duration <= 0 then return end
    swingStart, swingDur = GetTime(), duration
    swingFrame:SetScript("OnUpdate", OnSwingUpdate)
end

----------------------------------------------------------------------
-- Layout / styling
----------------------------------------------------------------------
local function ApplyStyle()
    local s = db.size
    local thick = INNER[db.thickness] and db.thickness or "medium"
    ResolvePower()
    local r, g, b = RingColor()
    local arc = db.arc
    local fullRing = arc >= 360
    local span = arc / SEGMENTS
    local startDeg = (db.start % 12) * 30 -- clock hour -> degrees clockwise from 12
    local dir = db.clockwise and 1 or -1

    frame:SetSize(s, s)

    -- 500 texture writes: only redo the parts whose inputs changed since last time
    -- (most settings changes touch neither the ring's shape nor its colours)
    local shapeKey = thick .. "|" .. arc .. "|" .. startDeg .. "|" .. dir
    local sc = db.swingColor
    local colorKey = ("%.3f|%.3f|%.3f|%.3f|%.3f|%.3f"):format(r, g, b, sc[1], sc[2], sc[3])
    if shapeKey ~= ringShapeKey then
        ringShapeKey = shapeKey
        local wedge, edge = MEDIA .. "wedge_" .. thick, MEDIA .. "wedgeedge_" .. thick
        for i = 1, SEGMENTS do
            local rad = -math.rad(startDeg + dir * (i - 0.5) * span) -- SetRotation turns counter-clockwise
            bgSegs[i]:SetTexture(wedge)
            bgSegs[i]:SetRotation(rad)
            fillSegs[i]:SetTexture(wedge)
            fillSegs[i]:SetRotation(rad)
            edgeSegs[i]:SetTexture(edge)
            edgeSegs[i]:SetRotation(rad)
            edgeSegs[i]:SetVertexColor(0, 0, 0, 0.9)
            edgeSegs[i]:SetShown(not fullRing)
            swingBg[i]:SetRotation(rad)
            swingBg[i]:SetVertexColor(0, 0, 0, 0.6)
            swingFill[i]:SetRotation(rad)
        end
    end
    if colorKey ~= ringColorKey then
        ringColorKey = colorKey
        for i = 1, SEGMENTS do
            bgSegs[i]:SetVertexColor(r * 0.18, g * 0.18, b * 0.18, 0.85)
            fillSegs[i]:SetVertexColor(r, g, b)
            swingFill[i]:SetVertexColor(sc[1], sc[2], sc[3])
        end
    end

    -- Size the swing frame so its ring's inner edge sits swingPad px outside the rage ring.
    local swingSize = (s * OUTER / 128 + 2 * db.swingPad) * 128 / SWING_IN
    swingFrame:SetSize(swingSize, swingSize)
    swingFrame:SetShown(db.swing)
    if not db.locked then
        PaintSwing(SEGMENTS * 0.6) -- preview while positioning
    elseif not swingFrame:GetScript("OnUpdate") then
        PaintSwing(0)
    end

    -- Queue icon: outside the outermost ring, at any angle around the circle.
    local outerR = db.swing and (swingSize / 2 * SWING_OUT / 128) or (s / 2 * OUTER / 128)
    ns.ringOuter = outerR -- cooldown icons lay out from here
    queueHolder:ClearAllPoints()
    if db.queueIconPlace == "centre" then
        -- fill the hole in the middle of the rage ring, under the rage number
        local innerD = s * INNER[thick] / 128
        local iconSize = math.max(8, innerD * db.queueCentreScale)
        queueHolder:SetSize(iconSize, iconSize)
        queueHolder:SetPoint("CENTER", frame, "CENTER")
        queueHolder:SetAlpha(db.queueCentreAlpha)
        queueHolder:SetFrameLevel(frame:GetFrameLevel()) -- its inner frame sits below the number's overlay
    else
        local iconSize = db.queueIconSize
        local radius = outerR + db.queueIconGap + iconSize / 2
        local iconRad = math.rad(db.queueIconAngle)
        queueHolder:SetSize(iconSize, iconSize)
        queueHolder:SetPoint("CENTER", frame, "CENTER", math.sin(iconRad) * radius, math.cos(iconRad) * radius)
        queueHolder:SetAlpha(db.queueIconAlpha)
        queueHolder:SetFrameLevel(frame:GetFrameLevel() + 2)
    end

    local shape = SHAPE_TEX[db.queueIconShape] and db.queueIconShape or "round"
    queueMask:SetTexture(SHAPE_TEX[shape], "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    queueIcon:SetDesaturated(db.queueIconGrey)

    local bw = shape == "square" and 1 or 2
    queueBorder:SetTexture(SHAPE_TEX[shape])
    queueBorder:ClearAllPoints()
    queueBorder:SetPoint("TOPLEFT", -bw, bw)
    queueBorder:SetPoint("BOTTOMRIGHT", bw, -bw)
    local border = db.queueIconBorder
    if border == "rage" then
        queueBorder:SetVertexColor(r, g, b, 1)
    elseif border == "swing" then
        queueBorder:SetVertexColor(unpack(db.swingColor))
    else
        queueBorder:SetVertexColor(0, 0, 0, 0.9)
    end
    queueBorder:SetShown(border ~= "none")
    UpdateQueueIcon()

    edgeFull:SetTexture(MEDIA .. "edge_" .. thick)
    edgeFull:SetVertexColor(0, 0, 0, 0.9)
    edgeFull:SetShown(fullRing)

    local discSize = s * (INNER[thick] / OUTER) * 0.98
    disc:SetSize(discSize, discSize)
    disc:SetVertexColor(0.05, 0.05, 0.05, 0.55)
    disc:SetShown(fullRing)

    local fontSize = db.rageTextSize > 0 and db.rageTextSize or math.max(8, s * 0.24) -- 0 = scale with ring
    ns.ApplyFont(text, "Rage", fontSize, db.rageTextColor)
    text:SetShown(db.showText)

    if secretSafe then
        if ns.POWER_EMPTY_IDLE[POWER] then
            idleCurve = StepCurve(0.005, 0, db.alpha)  -- idle = empty (rage, runic power)
        else
            idleCurve = StepCurve(0.995, db.alpha, 0)  -- idle = full (mana, energy, focus)
        end
    end

    label:SetShown(not db.locked)
    frame:EnableMouse(not db.locked)
    frame:EnableMouseWheel(not db.locked)

    Update()
    if ns.RefreshCooldowns then ns.RefreshCooldowns() end
    if ns.RefreshUnits then ns.RefreshUnits() end
    if ns.RefreshActionBars then ns.RefreshActionBars() end
    if ns.RefreshConfig then ns.RefreshConfig() end
end

local function ApplyPosition()
    frame:ClearAllPoints()
    frame:SetPoint(db.point, UIParent, db.relPoint, db.x, db.y)
end

local function SavePosition()
    local point, _, relPoint, x, y = frame:GetPoint(1)
    db.point, db.relPoint, db.x, db.y = point, relPoint, math.floor(x + 0.5), math.floor(y + 0.5)
end

----------------------------------------------------------------------
-- Frame construction
----------------------------------------------------------------------
local function Build()
    frame = CreateFrame("Frame", "SpudRageRing", UIParent)
    ns.frame = frame
    frame:SetFrameStrata("MEDIUM")
    frame:SetMovable(true)
    frame:SetClampedToScreen(true)
    frame:RegisterForDrag("LeftButton")

    frame:SetScript("OnDragStart", function(self)
        if not db.locked then self:StartMoving() end
    end)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        SavePosition()
        if ns.SyncUnitClicks then ns.SyncUnitClicks() end
        if ns.SyncActionBars then ns.SyncActionBars() end
    end)
    frame:SetScript("OnMouseWheel", function(_, delta)
        if db.locked then return end
        db.size = math.max(40, math.min(400, db.size + delta * 5))
        ApplyStyle()
    end)

    disc = frame:CreateTexture(nil, "BACKGROUND", nil, -1)
    disc:SetTexture(MEDIA .. "disc")
    disc:SetPoint("CENTER")

    for i = 1, SEGMENTS do
        local bgT = frame:CreateTexture(nil, "BACKGROUND", nil, 1)
        bgT:SetAllPoints()
        bgSegs[i] = bgT

        local fillT = frame:CreateTexture(nil, "ARTWORK")
        fillT:SetAllPoints()
        fillT:SetAlpha(0)
        fillSegs[i] = fillT

        local edgeT = frame:CreateTexture(nil, "OVERLAY", nil, 1)
        edgeT:SetAllPoints()
        edgeSegs[i] = edgeT

        if secretSafe then
            curves[i] = StepCurve((i - 0.5) / SEGMENTS, 0, 1)
        end
    end

    swingFrame = CreateFrame("Frame", nil, frame)
    swingFrame:SetPoint("CENTER")
    for i = 1, SEGMENTS do
        local b = swingFrame:CreateTexture(nil, "BACKGROUND")
        b:SetTexture(MEDIA .. "swing_wedge")
        b:SetAllPoints()
        swingBg[i] = b

        local f = swingFrame:CreateTexture(nil, "ARTWORK")
        f:SetTexture(MEDIA .. "swing_wedge")
        f:SetAllPoints()
        f:SetAlpha(0)
        swingFill[i] = f
    end

    -- round, flat icon for a queued Heroic Strike / Cleave
    -- holder carries the user's opacity; inner frame carries the pulse animation
    queueHolder = CreateFrame("Frame", nil, frame)
    queueHolder:SetFrameLevel(frame:GetFrameLevel() + 2)
    local inner = CreateFrame("Frame", nil, queueHolder)
    inner:SetAllPoints()
    queueBorder = inner:CreateTexture(nil, "BACKGROUND")
    queueIcon = inner:CreateTexture(nil, "ARTWORK")
    queueIcon:SetAllPoints()
    queueIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    queueMask = inner:CreateMaskTexture()
    queueMask:SetAllPoints(queueIcon)
    queueIcon:AddMaskTexture(queueMask)

    queuePulse = inner:CreateAnimationGroup()
    queuePulse:SetLooping("BOUNCE")
    local fade = queuePulse:CreateAnimation("Alpha")
    fade:SetFromAlpha(1)
    fade:SetToAlpha(0.35)
    fade:SetDuration(0.6)
    fade:SetSmoothing("IN_OUT")
    queueHolder:Hide()

    edgeFull = frame:CreateTexture(nil, "OVERLAY", nil, 1)
    edgeFull:SetAllPoints()

    overlay = CreateFrame("Frame", nil, frame)
    overlay:SetAllPoints()
    overlay:SetFrameLevel(frame:GetFrameLevel() + 2)

    text = overlay:CreateFontString(nil, "OVERLAY")
    text:SetPoint("CENTER", 0, 0)
    text:SetTextColor(1, 1, 1)

    label = overlay:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    label:SetPoint("TOP", frame, "BOTTOM", 0, -4)
    label:SetText("Spud - drag to move, scroll to resize\n/spud lock when done")

    ApplyPosition()
    ApplyStyle()
end

----------------------------------------------------------------------
-- Events
----------------------------------------------------------------------
local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function(self, event, a1, a2)
    if event == "PLAYER_SWING" then
        OnSwing(a1, a2)
        return UpdateQueueIcon()
    end
    if event == "ACTIONBAR_UPDATE_STATE" or event == "CURRENT_SPELL_CAST_CHANGED" then
        return ns.Coalesce(UpdateQueueIcon) -- these fire in bursts in combat
    end
    if event == "PLAYER_LOGIN" then
        db = LoadProfile()
        ns.db = db
        for _, id in ipairs(ns.ClassData().queue or {}) do
            QUEUE_SPELLS[#QUEUE_SPELLS + 1] = { id = id }
        end
        ns.HasQueueSpells = #QUEUE_SPELLS > 0
        ResolveQueueNames()
        local names, seen = {}, {}
        for _, q in ipairs(QUEUE_SPELLS) do
            if q.name and not seen[q.name] then seen[q.name] = true; names[#names + 1] = q.name end
        end
        ns.QueueLabel = #names > 0 and table.concat(names, " / ") or nil
        ns.Measure("login: power ring", Build)
        ns.Measure("login: cooldowns", ns.InitCooldowns)
        ns.Measure("login: unit lines", ns.InitUnits)
        ns.Measure("login: auras", ns.InitAuras)
        ns.Measure("login: cast bars", ns.InitCastBars)
        ns.Measure("login: action bars", ns.InitActionBars)
        ns.CreateMinimapButton()

        self:RegisterUnitEvent("UNIT_POWER_UPDATE", "player")
        self:RegisterUnitEvent("UNIT_POWER_FREQUENT", "player")
        self:RegisterUnitEvent("UNIT_MAXPOWER", "player")
        self:RegisterUnitEvent("UNIT_DISPLAYPOWER", "player")
        self:RegisterEvent("UPDATE_SHAPESHIFT_FORM")
        self:RegisterEvent("PLAYER_ENTERING_WORLD")
        self:RegisterEvent("PLAYER_REGEN_ENABLED")
        self:RegisterEvent("PLAYER_REGEN_DISABLED")
        if not pcall(self.RegisterEvent, self, "PLAYER_SWING") then
            Print("this client has no swing event - swing ring disabled.")
            db.swing = false
            swingFrame:Hide()
        end
        -- queue / dequeue of on-next-swing attacks
        pcall(self.RegisterEvent, self, "ACTIONBAR_UPDATE_STATE")
        pcall(self.RegisterEvent, self, "CURRENT_SPELL_CAST_CHANGED")

        if not db.locked then
            Print("ring is unlocked - drag it into place, scroll to resize, then type /spud lock")
        end
        return
    end
    -- forms / stances can switch the active power: recolour and re-curve the ring
    if (event == "UNIT_DISPLAYPOWER" or event == "UPDATE_SHAPESHIFT_FORM" or event == "PLAYER_ENTERING_WORLD") then
        ActivePower()
        if ResolvePower() then return ApplyStyle() end
    end
    -- Power events arrive in pairs (UPDATE + FREQUENT) and many times a second
    -- for energy / mana; a ring redraw is 100 curve lookups, so do it once a frame.
    ns.Coalesce(Update)
end)

----------------------------------------------------------------------
-- Slash commands
----------------------------------------------------------------------
-- Shared with Config.lua
ns.Print = Print
ns.ApplyStyle = function() if frame then ns.Measure("restyle everything (settings change)", ApplyStyle) end end
ns.Reset = function()
    wipe(db) -- this class's profile only; modules keep the same table
    NewProfile(ns.PlayerClass(), db)
    ApplyPosition()
    if ns.ReloadCooldowns then ns.ReloadCooldowns() end
    ApplyStyle()
    if ns.UpdateMinimapButton then ns.UpdateMinimapButton() end
    Print("reset to defaults.")
end

local function Help()
    Print("commands:")
    print("  /spud  - open the options window")
    print("  /spud lock | unlock  - lock in place (click-through) or unlock to drag")
    print("  /spud size <40-400>  - ring diameter (or scroll the ring while unlocked)")
    print("  /spud thickness thin|medium|thick")
    print("  /spud start <1-12>  - clock position the fill starts from (default 9)")
    print("  /spud arc <90-360>  - how much of a circle the bar covers (180 = half ring)")
    print("  /spud direction  - toggle clockwise / counter-clockwise fill")
    print("  /spud color <r> <g> <b>  - 0-1 or 0-255, e.g. /spud color 255 60 40")
    print("  /spud swing  - toggle the swing timer ring")
    print("  /spud swingpad <0-20>  - gap in pixels between the swing ring and power ring")
    print("  /spud power auto|mana|rage|energy|focus|runic  - which power the ring shows")
    print("  /spud swingcolor <r> <g> <b>")
    print("  /spud queue  - toggle the faint icon when an on-next-swing attack is queued")
    print("  /spud alpha <0-1>")
    print("  /spud text  - toggle the power number")
    print("  /spud hide  - toggle hiding when idle out of combat")
    print("  /spud minimap  - toggle the minimap button")
    print("  /spud keybind  - bind keys to Spud's action bar buttons (also works in Quick Keybind Mode)")
    print("  /spud perf  - Spud's CPU time per frame (client profiler)")
    print("  /spud reset  - restore all defaults and position")
end

SLASH_SPUD1 = "/spud"
SlashCmdList.SPUD = function(msg)
    if not db then return end
    local cmd, rest = msg:match("^%s*(%S*)%s*(.-)%s*$")
    cmd = (cmd or ""):lower()

    if cmd == "" or cmd == "config" or cmd == "options" then
        return ns.ToggleConfig()
    elseif cmd == "minimap" then
        db.minimap = not db.minimap
        ns.UpdateMinimapButton()
    elseif cmd == "lock" then
        db.locked = true
        Print("locked.")
    elseif cmd == "unlock" then
        db.locked = false
        Print("unlocked - drag to move, scroll to resize.")
    elseif cmd == "size" then
        local n = tonumber(rest)
        if not n then return Print("usage: /spud size <40-400>") end
        db.size = math.max(40, math.min(400, math.floor(n)))
    elseif cmd == "thickness" or cmd == "thick" then
        rest = rest:lower()
        if not INNER[rest] then return Print("usage: /spud thickness thin|medium|thick") end
        db.thickness = rest
    elseif cmd == "start" then
        local n = tonumber(rest)
        if not n then return Print("usage: /spud start <1-12>  (9 = left, 6 = bottom)") end
        db.start = n
    elseif cmd == "arc" then
        local n = tonumber(rest)
        if not n then return Print("usage: /spud arc <90-360>") end
        db.arc = math.max(90, math.min(360, n))
    elseif cmd == "color" or cmd == "colour" or cmd == "swingcolor" or cmd == "swingcolour" then
        local r, g, b = rest:match("^(%S+)%s+(%S+)%s+(%S+)$")
        r, g, b = tonumber(r), tonumber(g), tonumber(b)
        if not (r and g and b) then return Print("usage: /spud " .. cmd .. " <r> <g> <b>") end
        if r > 1 or g > 1 or b > 1 then r, g, b = r / 255, g / 255, b / 255 end
        local c = { math.min(1, math.max(0, r)), math.min(1, math.max(0, g)), math.min(1, math.max(0, b)) }
        if cmd:find("^swing") then db.swingColor = c else db.color = c; db.colorMode = "custom" end
    elseif cmd == "power" then
        rest = rest:lower()
        if not ns.POWER_NAMES[rest] then return Print("usage: /spud power auto|mana|rage|energy|focus|runic") end
        db.power = rest
        Print("ring shows: " .. ns.POWER_NAMES[rest] .. ".")
    elseif cmd == "swing" then
        db.swing = not db.swing
        Print("swing ring " .. (db.swing and "on." or "off."))
    elseif cmd == "keybind" or cmd == "kb" or cmd == "bind" then
        return ns.ToggleBindMode()
    elseif cmd == "perf" then
        return ns.PrintPerf()
    elseif cmd == "debug" then
        Print(("locked=%s  queueIcon=%s  optionsOpen=%s"):format(
            tostring(db.locked), tostring(db.queueIcon), tostring(ns.configOpen and true or false)))
        for _, q in ipairs(QUEUE_SPELLS) do
            local raw = C_Spell and C_Spell.IsCurrentSpell and q.name and C_Spell.IsCurrentSpell(q.name)
            Print(("  %s (id %d): name=%s  isCurrent=%s  secret=%s"):format(
                tostring(q.name), q.id, tostring(q.name), issecret(raw) and "?" or tostring(raw), tostring(issecret(raw))))
        end
        return
    elseif cmd == "queue" then
        db.queueIcon = not db.queueIcon
        Print((ns.QueueLabel or "on-next-swing") .. " queue icon " .. (db.queueIcon and "on." or "off."))
    elseif cmd == "swingpad" then
        local n = tonumber(rest)
        if not n then return Print("usage: /spud swingpad <0-20>") end
        db.swingPad = math.max(0, math.min(20, n))
    elseif cmd == "alpha" then
        local a = tonumber(rest)
        if not a then return Print("usage: /spud alpha <0-1>") end
        db.alpha = math.max(0.05, math.min(1, a))
    elseif cmd == "text" then
        db.showText = not db.showText
        Print("power number " .. (db.showText and "shown." or "hidden."))
    elseif cmd == "hide" then
        db.hideWhenIdle = not db.hideWhenIdle
        Print("hide when idle out of combat: " .. (db.hideWhenIdle and "on." or "off."))
    elseif cmd == "direction" or cmd == "dir" then
        db.clockwise = not db.clockwise
        Print("fill direction flipped.")
    elseif cmd == "reset" then
        return ns.Reset()
    else
        return Help()
    end
    ApplyStyle()
end
