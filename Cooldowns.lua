-- Spud cooldown tracker: icons for chosen spells, anchored to the power ring.
--
-- Cooldown timing may be secret on this client, so it never passes through
-- Lua math: C_Spell.GetSpellCooldown's isActive / isOnGCD flags are plain,
-- and the timing itself goes straight into the Cooldown widget as a duration
-- object (SetCooldownFromDurationObject).

local ADDON, ns = ...
local MEDIA = "Interface\\AddOns\\" .. ADDON .. "\\media\\"
local WHITE = "Interface\\Buttons\\WHITE8X8"
local MAX_TRACKED = 12

local issecret = issecretvalue or function() return false end
local function plain(v) return not issecret(v) and v or nil end

local SHAPE_TEX = { round = MEDIA .. "disc", square = WHITE, diamond = MEDIA .. "diamond" }

local db
local icons = {}   -- widget pool, one per tracked slot
local entries = {} -- resolved db.cdList: { id, name, tex, spellID (known rank) or nil }
local ready = false
local UpdateRangeTicker -- assigned near the bottom (needs db and events)

----------------------------------------------------------------------
-- Spell lookup
----------------------------------------------------------------------
local function SpellName(id)
    local n = C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(id)
    if not n and GetSpellInfo then n = GetSpellInfo(id) end
    return plain(n)
end

local function SpellTexture(id)
    local t = C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(id)
    if not t and GetSpellTexture then t = GetSpellTexture(id) end
    return plain(t) or "Interface\\Icons\\INV_Misc_QuestionMark"
end

-- Spellbook by name -> the highest rank known. Looking a spell up by name
-- alone can hand back a rank (or an NPC spell of the same name, e.g. Charge)
-- the player doesn't have, so the spellbook is the source of truth.
local book = {}
local SB = C_SpellBook
local BANK = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player
local SPELL_ITEM = Enum and Enum.SpellBookItemType and Enum.SpellBookItemType.Spell

local function BuildBook()
    wipe(book)
    if not (SB and SB.GetNumSpellBookSkillLines and SB.GetSpellBookItemType and BANK) then return false end
    local lines = plain(SB.GetNumSpellBookSkillLines()) or 0
    for line = 1, lines do
        local li = SB.GetSpellBookSkillLineInfo(line)
        local first = li and not li.offSpecID and plain(li.itemIndexOffset)
        local count = first and plain(li.numSpellBookItems)
        if count then
            for slot = first + 1, first + count do
                local itemType, actionID, spellID = SB.GetSpellBookItemType(slot, BANK)
                local lowRank = SB.IsSpellBookItemLowRank and plain(SB.IsSpellBookItemLowRank(slot, BANK))
                if plain(itemType) == SPELL_ITEM and not lowRank then
                    local id = plain(spellID) or plain(actionID)
                    local name = id and SpellName(id)
                    if name then book[name] = id end
                end
            end
        end
    end
    return true
end

-- The highest rank the player knows of a spell, by name; nil when unknown.
local function KnownID(name)
    if not name then return nil end
    if book[name] then return book[name] end
    local id
    if C_Spell and C_Spell.GetSpellInfo then
        local info = C_Spell.GetSpellInfo(name)
        id = info and plain(info.spellID)
    elseif GetSpellInfo then
        id = plain(select(7, GetSpellInfo(name)))
    end
    if not id then return nil end
    local known = (IsPlayerSpell and plain(IsPlayerSpell(id)))
        or (IsSpellKnown and plain(IsSpellKnown(id)))
    return known and id or nil
end

----------------------------------------------------------------------
-- Spell sets
--
-- db.cdSpecs[spec] = { always = { ids }, forms = { [formKey] = { ids } } }
-- Shown: the "always" list, then the list for the current stance/form.
-- formKey is the form's spell ID (aliased so Bear/Dire Bear share one list),
-- or NO_FORM for caster / no stance. spec is 1 unless cdPerSpec is on.
----------------------------------------------------------------------
local NO_FORM = 0
local currentForm = NO_FORM
local editKey = "always"    -- the list the options window is editing
local editEntries = {}      -- resolved edit list for the options window

local function FormKey(spellID) return (ns.FORM_ALIAS and ns.FORM_ALIAS[spellID]) or spellID end

local function ReadForm()
    local idx = GetShapeshiftForm and plain(GetShapeshiftForm())
    if idx == nil then return currentForm end -- secret / unknown: keep the last one
    if idx == 0 then return NO_FORM end
    local _, _, _, sid = GetShapeshiftFormInfo(idx)
    sid = plain(sid)
    return sid and FormKey(sid) or currentForm
end

local function SpecIndex()
    local n
    if GetSpecialization then n = plain(GetSpecialization()) end
    if not n and C_SpecializationInfo and C_SpecializationInfo.GetActiveSpecGroup then
        n = plain(C_SpecializationInfo.GetActiveSpecGroup())
    end
    if not n and GetActiveTalentGroup then n = plain(GetActiveTalentGroup()) end
    return n or 1
end

local function SpecKey() return db.cdPerSpec and SpecIndex() or 1 end

local function DeepCopy(v)
    if type(v) ~= "table" then return v end
    local t = {}
    for k, x in pairs(v) do t[k] = DeepCopy(x) end
    return t
end

local function SpecSet()
    local k = SpecKey()
    local s = db.cdSpecs[k]
    if not s then
        -- a new spec starts as a copy of the first one
        s = DeepCopy(db.cdSpecs[1] or {})
        db.cdSpecs[k] = s
    end
    s.always = s.always or {}
    s.forms = s.forms or {}
    return s
end

local function EditList()
    local s = SpecSet()
    if editKey == "always" then return s.always end
    s.forms[editKey] = s.forms[editKey] or {}
    return s.forms[editKey]
end

local function MakeEntry(id)
    local name = SpellName(id)
    local known = KnownID(name)
    -- knownTex: the known rank's icon, looked up once here rather than on every update
    return { id = id, name = name, tex = SpellTexture(id), spellID = known,
             knownTex = known and SpellTexture(known) or nil }
end

local function BuildEntries()
    wipe(entries)
    wipe(editEntries)
    local s = SpecSet()
    -- while editing a form's list in the options, preview that form
    local form = (ns.configOpen and editKey ~= "always") and editKey or currentForm
    local seen = {}
    local function AddFrom(list)
        for _, id in ipairs(list or {}) do
            local e = MakeEntry(id)
            local k = e.name or id
            if not seen[k] then
                seen[k] = true
                entries[#entries + 1] = e
            end
        end
    end
    AddFrom(s.always)
    AddFrom(s.forms[form])
    for i, id in ipairs(EditList()) do editEntries[i] = MakeEntry(id) end
end

local function Resolve()
    BuildBook()
    BuildEntries()
end

----------------------------------------------------------------------
-- Widgets
----------------------------------------------------------------------
local function GetIcon(i)
    if icons[i] then return icons[i] end
    local f = CreateFrame("Frame", nil, ns.frame)
    f:SetFrameLevel(ns.frame:GetFrameLevel() + 4)

    f.border = f:CreateTexture(nil, "BACKGROUND")
    f.icon = f:CreateTexture(nil, "ARTWORK")
    f.icon:SetAllPoints()
    f.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    f.mask = f:CreateMaskTexture()
    f.mask:SetAllPoints(f.icon)
    f.icon:AddMaskTexture(f.mask)

    f.cd = CreateFrame("Cooldown", nil, f, "CooldownFrameTemplate")
    f.cd:SetAllPoints(f.icon)
    f.cd:SetDrawEdge(false)
    f.cd:SetDrawBling(false)
    f.cd:EnableMouse(false)
    f.cd:SetScript("OnCooldownDone", function() ns.Coalesce(ns.UpdateCooldowns) end)

    -- glow sits one frame level below the icon so it reads as a halo behind it
    f.glow = CreateFrame("Frame", nil, f)
    f.glow:SetFrameLevel(math.max(0, f:GetFrameLevel() - 1))
    f.glow:SetPoint("CENTER")
    f.glow:Hide()
    f.halo = f.glow:CreateTexture(nil, "BACKGROUND")
    f.halo:SetAllPoints()
    f.outline = f.glow:CreateTexture(nil, "ARTWORK")

    f.pulse = f.glow:CreateAnimationGroup()
    f.pulse:SetLooping("BOUNCE")
    local fade = f.pulse:CreateAnimation("Alpha")
    fade:SetFromAlpha(1)
    fade:SetToAlpha(0.3)
    fade:SetDuration(0.7)
    fade:SetSmoothing("IN_OUT")

    -- quick "pop" when a glowing spell becomes usable
    f.pop = f:CreateAnimationGroup()
    local up = f.pop:CreateAnimation("Scale")
    up:SetScale(1.25, 1.25)
    up:SetDuration(0.1)
    up:SetOrder(1)
    local down = f.pop:CreateAnimation("Scale")
    down:SetScale(0.8, 0.8)
    down:SetDuration(0.12)
    down:SetOrder(2)

    icons[i] = f
    return f
end

local function StyleIcon(f)
    local shape = SHAPE_TEX[db.cdShape] and db.cdShape or "square"
    local tex = SHAPE_TEX[shape]
    f:SetSize(db.cdSize, db.cdSize)
    f:SetAlpha(db.cdAlpha)
    f.mask:SetTexture(tex, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    f.cd:SetSwipeTexture(tex)
    f.cd:SetSwipeColor(0, 0, 0, 0.75)
    f.cd:SetHideCountdownNumbers(not db.cdNumbers)
    f.cd.noCooldownCount = not db.cdNumbers -- OmniCC & friends follow the same toggle
    local cdText = f.cd.GetCountdownFontString and f.cd:GetCountdownFontString()
    if cdText then
        local size = db.cdTextSize > 0 and db.cdTextSize or db.cdSize * 0.45 -- 0 = scale with the icon
        ns.ApplyFont(cdText, "CD", size, db.cdTextColor)
    end

    local bw = shape == "square" and 1 or 2
    f.border:SetTexture(tex)
    f.border:ClearAllPoints()
    f.border:SetPoint("TOPLEFT", -bw, bw)
    f.border:SetPoint("BOTTOMRIGHT", bw, -bw)
    if db.cdBorder == "rage" then
        f.border:SetVertexColor(ns.RingColor())
    elseif db.cdBorder == "swing" then
        f.border:SetVertexColor(unpack(db.swingColor))
    else
        f.border:SetVertexColor(0, 0, 0, 0.9)
    end
    f.border:SetShown(db.cdBorder ~= "none")

    -- glow look
    local gr, gg, gb = unpack(db.cdGlowColor)
    local style = db.cdGlowStyle
    f.glow:SetSize(db.cdSize * 2, db.cdSize * 2) -- halo texture's shape fills the middle half
    f.halo:SetTexture(MEDIA .. "glow_" .. shape)
    f.halo:SetVertexColor(gr, gg, gb, db.cdGlowAlpha)
    f.halo:SetShown(style == "halo" or style == "both")
    local ow = bw + 2
    f.outline:SetTexture(tex)
    f.outline:ClearAllPoints()
    f.outline:SetPoint("TOPLEFT", f, "TOPLEFT", -ow, ow)
    f.outline:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", ow, -ow)
    f.outline:SetVertexColor(gr, gg, gb, db.cdGlowAlpha)
    f.outline:SetShown(style == "outline" or style == "both")
end

----------------------------------------------------------------------
-- Layout: visible icons only, packed together
----------------------------------------------------------------------
local function Layout(list)
    local n = #list
    if n == 0 then return end
    local size, step = db.cdSize, db.cdSize + db.cdSpacing
    local ringR = ns.ringOuter or (db.size / 2)
    local R = ringR + db.cdGap + size / 2
    local layout = db.cdLayout

    for i, f in ipairs(list) do
        local x, y
        if layout == "arc" then
            local stepRad = step / R
            local centre = math.rad(db.cdAngle)
            -- read left-to-right: on the lower half of the circle, run anticlockwise
            local a = db.cdAngle % 360
            local dir = (a > 90 and a < 270) and -1 or 1
            local ang = centre + dir * ((i - 1) - (n - 1) / 2) * stepRad
            x, y = math.sin(ang) * R, math.cos(ang) * R
        elseif layout == "below" or layout == "above" then
            x = ((i - 1) - (n - 1) / 2) * step
            y = (layout == "below" and -1 or 1) * R
        else -- left / right
            x = (layout == "left" and -1 or 1) * R
            y = ((n - 1) / 2 - (i - 1)) * step
        end
        f:ClearAllPoints()
        f:SetPoint("CENTER", ns.frame, "CENTER", x, y)
    end
end

----------------------------------------------------------------------
-- State
----------------------------------------------------------------------
-- Returns true when the spell is on a real cooldown (not just the GCD), and
-- arms the cooldown widget.
local function ApplyCooldown(f, id)
    if C_Spell and C_Spell.GetSpellCooldown then
        local info = C_Spell.GetSpellCooldown(id)
        local active = info and plain(info.isActive)
        local gcd = info and plain(info.isOnGCD)
        if active and not gcd then
            local dur = C_Spell.GetSpellCooldownDuration and C_Spell.GetSpellCooldownDuration(id)
            if dur and f.cd.SetCooldownFromDurationObject then
                f.cd:SetCooldownFromDurationObject(dur)
            elseif plain(info.startTime) and plain(info.duration) then
                f.cd:SetCooldown(info.startTime, info.duration)
            end
            return true
        end
    elseif GetSpellCooldown then
        local start, duration = GetSpellCooldown(id)
        start, duration = plain(start), plain(duration)
        if start and duration and duration > 1.5 then
            f.cd:SetCooldown(start, duration)
            return true
        end
    end
    f.cd:Clear()
    return false
end

-- true / false, or nil when there's no target or the spell has no range
local function InRange(id, name)
    local v
    if C_Spell and C_Spell.IsSpellInRange then
        v = C_Spell.IsSpellInRange(id, "target")
    elseif IsSpellInRange and name then
        v = IsSpellInRange(name, "target")
    end
    if issecret(v) or v == nil then return nil end
    return v == true or v == 1
end

local function SetGlow(f, on)
    if on then
        if not f.glow:IsShown() then
            f.glow:Show()
            if db.cdGlowPop then f.pop:Play() end
        end
        if db.cdGlowPulse then
            if not f.pulse:IsPlaying() then f.pulse:Play() end
        else
            f.pulse:Stop()
        end
    else
        f.glow:Hide()
        f.pulse:Stop()
    end
end

-- Tints, fades and glow from usability / range. Returns false when the
-- "unusable" setting is Hide and the spell is unusable.
local function ApplyState(f, e, onCD)
    local id = e.spellID
    f.icon:SetDesaturated(db.cdDesat and onCD or false)

    local usable, noRage
    if C_Spell and C_Spell.IsSpellUsable then
        usable, noRage = C_Spell.IsSpellUsable(id)
    elseif IsUsableSpell then
        usable, noRage = IsUsableSpell(id)
    end
    local secret = issecret(usable) or issecret(noRage)

    local r, g, b, fade, show = 1, 1, 1, 1, true
    if not secret then
        if noRage and db.cdNoRage ~= "off" then
            if db.cdNoRage == "tint" then r, g, b = unpack(db.cdNoRageColor) else fade = 0.35 end
        elseif not usable and db.cdUnusable ~= "off" then
            if db.cdUnusable == "dim" then
                r, g, b = 0.4, 0.4, 0.4
            elseif db.cdUnusable == "fade" then
                fade = 0.35
            elseif db.cdUnusable == "hide" then
                show = false
            end
        end
    end
    if db.cdRange and InRange(id, e.name) == false then
        r, g, b = unpack(db.cdRangeColor)
    end
    f.icon:SetVertexColor(r, g, b)
    f:SetAlpha(db.cdAlpha * fade)

    -- glow: chosen spells, off cooldown, usable with enough rage
    local want = db.cdGlowStyle ~= "none" and db.cdGlow[e.id] and not onCD
    if want and secret then
        -- can't test it in Lua: let the engine gate the glow's visibility
        SetGlow(f, true)
        if f.halo.SetAlphaFromBoolean then
            f.halo:SetAlphaFromBoolean(usable, 1, 0)
            f.outline:SetAlphaFromBoolean(usable, 1, 0)
        end
    else
        f.halo:SetAlpha(1)
        f.outline:SetAlpha(1)
        SetGlow(f, want and usable and not noRage)
    end
    return show
end

-- Glow preview: every glow-enabled icon lights up while the options are open.
local function PreviewGlow(f, e)
    if ns.configOpen and db.cdGlowStyle ~= "none" and db.cdGlow[e.id] then
        f.halo:SetAlpha(1)
        f.outline:SetAlpha(1)
        SetGlow(f, true)
    end
end

-- Reused between updates (no table per update), and the icons are only
-- re-anchored when the set of visible ones actually changes.
local visible, lastVisible = {}, {}
local layoutDirty = true

function ns.UpdateCooldowns()
    if not ready then return end
    wipe(visible)
    local slot = 0
    if db.cdEnabled then
        for _, e in ipairs(entries) do
            if e.spellID then
                slot = slot + 1
                local f = GetIcon(slot)
                if f.texFor ~= e then -- the slot shows a different spell than last time
                    f.icon:SetTexture(e.knownTex)
                    f.texFor = e
                end
                local onCD = ApplyCooldown(f, e.spellID)
                local usableShow = ApplyState(f, e, onCD)
                PreviewGlow(f, e)
                if ns.configOpen or (usableShow and (onCD or not db.cdOnlyActive)) then
                    f:Show()
                    visible[#visible + 1] = f
                else
                    f:Hide()
                end
            end
        end
    end
    for i = slot + 1, #icons do
        icons[i]:Hide()
        icons[i].cd:Clear()
    end
    local changed = layoutDirty or #visible ~= #lastVisible
    if not changed then
        for i = 1, #visible do
            if visible[i] ~= lastVisible[i] then changed = true; break end
        end
    end
    if changed then
        Layout(visible)
        layoutDirty = false
        wipe(lastVisible)
        for i = 1, #visible do lastVisible[i] = visible[i] end
    end
end

-- many events (and the range ticker) ask for an update: run it once a frame
local function UpdateSoon() ns.Coalesce(ns.UpdateCooldowns) end

-- Full restyle; called from ApplyStyle whenever settings change.
function ns.RefreshCooldowns()
    if not ready then return end
    BuildEntries() -- the options window opening/closing changes the previewed form
    UpdateRangeTicker()
    for _, f in ipairs(icons) do StyleIcon(f) end
    -- style any icons about to be created on demand
    local n = 0
    for _, e in ipairs(entries) do if e.spellID then n = n + 1 end end
    for i = 1, n do
        if not icons[i] then StyleIcon(GetIcon(i)) end
    end
    layoutDirty = true -- size / layout settings may have changed
    ns.UpdateCooldowns()
end

----------------------------------------------------------------------
-- List management (used by the options window)
----------------------------------------------------------------------
-- The list being edited (not what's on screen).
function ns.CooldownEntries() return editEntries end

function ns.CooldownEditSet() return editKey end

function ns.SetCooldownEditSet(key)
    editKey = key or "always"
    BuildEntries()
    ns.RefreshCooldowns()
end

function ns.CurrentFormKey() return currentForm end

-- Lists the options window can edit: Always, No form (classes that can drop
-- out of their forms), then each known stance/form.
local ALWAYS_IN_FORM = { WARRIOR = true, DEATHKNIGHT = true }
function ns.CooldownSets()
    local sets = { { key = "always", label = "Always", tip = "Shown in every stance and form." } }
    local n = GetNumShapeshiftForms and plain(GetNumShapeshiftForms()) or 0
    if n > 0 and not ALWAYS_IN_FORM[ns.PlayerClass()] then
        sets[#sets + 1] = { key = NO_FORM, label = "No form", tip = "Added when you're not in any form." }
    end
    local seen = {}
    for i = 1, n do
        local icon, _, _, sid = GetShapeshiftFormInfo(i)
        sid = plain(sid)
        if sid then
            local key = FormKey(sid)
            if not seen[key] then
                seen[key] = true
                sets[#sets + 1] = {
                    key = key, icon = plain(icon) or SpellTexture(sid),
                    label = SpellName(sid) or ("Form " .. i),
                    tip = "Added while in this stance/form.",
                }
            end
        end
    end
    -- forms with saved lists but not currently known still need a way back
    for key in pairs(SpecSet().forms) do
        if key ~= NO_FORM and not seen[key] and #SpecSet().forms[key] > 0 then
            seen[key] = true
            sets[#sets + 1] = { key = key, icon = SpellTexture(key), label = SpellName(key) or ("Form " .. key),
                tip = "Added while in this stance/form." }
        end
    end
    return sets
end

function ns.CooldownSpecLabel()
    if not db.cdPerSpec then return nil end
    local n = SpecIndex()
    if GetSpecializationInfo then
        local _, name = GetSpecializationInfo(n)
        name = plain(name)
        if name then return name end
    end
    return "Spec " .. n
end

function ns.AddCooldown(input)
    local list = EditList()
    if #list >= MAX_TRACKED then return false, "the list is full (" .. MAX_TRACKED .. " spells)." end
    local id = tonumber(input)
    if not id and type(input) == "string" and input ~= "" then
        local info = C_Spell and C_Spell.GetSpellInfo and C_Spell.GetSpellInfo(input)
        id = info and plain(info.spellID)
        if not id and GetSpellInfo then id = plain(select(7, GetSpellInfo(input))) end
    end
    if not id or not SpellName(id) then return false, "couldn't find a spell called \"" .. tostring(input) .. "\"." end
    local name = SpellName(id)
    for _, e in ipairs(editEntries) do
        if e.name == name then return false, name .. " is already in this list." end
    end
    if editKey ~= "always" then
        for _, aid in ipairs(SpecSet().always) do
            if SpellName(aid) == name then return false, name .. " is already in the Always list." end
        end
    end
    table.insert(list, id)
    BuildEntries()
    ns.RefreshCooldowns()
    return true, name
end

function ns.ToggleCooldownGlow(i)
    local id = EditList()[i]
    if not id then return end
    db.cdGlow[id] = not db.cdGlow[id] or nil
    ns.UpdateCooldowns()
end

function ns.CooldownGlows(id) return db.cdGlow[id] and true or false end

function ns.RemoveCooldown(i)
    table.remove(EditList(), i)
    BuildEntries()
    ns.RefreshCooldowns()
end

function ns.MoveCooldown(i, delta)
    local list = EditList()
    local j = i + delta
    if j < 1 or j > #list then return end
    list[i], list[j] = list[j], list[i]
    BuildEntries()
    ns.RefreshCooldowns()
end

-- Adds the class's suggested spells for the list being edited.
function ns.AddClassDefaults()
    local cd = ns.ClassData()
    local src = editKey == "always" and cd.cds or (cd.forms and cd.forms[editKey]) or {}
    local list = EditList()
    local added = 0
    for _, id in ipairs(src) do
        if #list >= MAX_TRACKED then break end
        local name = SpellName(id)
        local dupe = false
        for _, e in ipairs(editEntries) do if e.name == name then dupe = true end end
        if name and not dupe and KnownID(name) then
            table.insert(list, id)
            BuildEntries()
            added = added + 1
        end
    end
    ns.RefreshCooldowns()
    return added
end

function ns.ClearCooldowns()
    wipe(EditList())
    BuildEntries()
    ns.RefreshCooldowns()
end

----------------------------------------------------------------------
-- Init / events
----------------------------------------------------------------------
local ev = CreateFrame("Frame")
local FORM_EVENTS = { UPDATE_SHAPESHIFT_FORM = true, UPDATE_SHAPESHIFT_FORMS = true }
local SPEC_EVENTS = { ACTIVE_TALENT_GROUP_CHANGED = true, PLAYER_SPECIALIZATION_CHANGED = true,
                      PLAYER_TALENT_UPDATE = true }
-- Spellbook rescans and list rebuilds are the heavy ones: SPELLS_CHANGED and
-- friends can fire in bursts, so these are coalesced to once a frame too.
local function Rescan()
    ns.Measure("cooldowns: spellbook scan", Resolve)
    ns.RefreshCooldowns()
end
local function Rebuild()
    if ns.RefreshConfig then ns.RefreshConfig() end -- form list / current marker
    ns.RefreshCooldowns()
end

ev:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_TARGET_CHANGED" then UpdateRangeTicker() end
    if FORM_EVENTS[event] then
        local f = ReadForm()
        if f == currentForm and event == "UPDATE_SHAPESHIFT_FORM" then return UpdateSoon() end
        currentForm = f
        return ns.Coalesce(Rebuild)
    end
    if SPEC_EVENTS[event] then return ns.Coalesce(Rebuild) end
    if event == "SPELLS_CHANGED" or event == "LEARNED_SPELL_IN_TAB" or event == "PLAYER_ENTERING_WORLD" then
        return ns.Coalesce(Rescan)
    end
    UpdateSoon()
end)

-- Range has no event: poll at 4Hz, only while the option is on and there's a target.
local rangeTicker
UpdateRangeTicker = function()
    local want = db.cdEnabled and db.cdRange and UnitExists("target")
    if want and not rangeTicker then
        rangeTicker = C_Timer.NewTicker(0.25, UpdateSoon)
    elseif not want and rangeTicker then
        rangeTicker:Cancel()
        rangeTicker = nil
    end
end

-- Profiles from before spell sets had one flat cdList: it becomes the Always list.
local function Migrate()
    if not db.cdSpecs then
        db.cdSpecs = { [1] = { always = db.cdList or {}, forms = {} } }
    end
    db.cdList = nil
end

function ns.InitCooldowns()
    db = ns.db
    Migrate()
    currentForm = ReadForm()
    Resolve()
    ready = true
    pcall(ev.RegisterEvent, ev, "PLAYER_TARGET_CHANGED")
    for _, e in ipairs({ "SPELL_UPDATE_COOLDOWN", "SPELL_UPDATE_USABLE", "SPELLS_CHANGED",
                         "LEARNED_SPELL_IN_TAB", "PLAYER_ENTERING_WORLD", "ACTIONBAR_UPDATE_USABLE",
                         "UPDATE_SHAPESHIFT_FORM", "UPDATE_SHAPESHIFT_FORMS",
                         "ACTIVE_TALENT_GROUP_CHANGED", "PLAYER_SPECIALIZATION_CHANGED", "PLAYER_TALENT_UPDATE" }) do
        pcall(ev.RegisterEvent, ev, e)
    end
    ns.RefreshCooldowns()
end

-- after a reset or a per-spec toggle
function ns.ReloadCooldowns()
    db = ns.db
    Migrate()
    editKey = "always"
    Resolve()
    ns.RefreshCooldowns()
end
