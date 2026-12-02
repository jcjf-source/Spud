-- Spud action bars: small secure action bars placed beside the power ring or
-- the player / target lines.
--
-- Buttons are plain SecureActionButtonTemplate buttons (type "action"), and
-- Spud draws the icon, cooldown, count, usability and range itself, so none
-- of Blizzard's action-button mixin runs under Spud's taint. Cooldowns go in
-- as duration objects and anything that may be secret is checked first.
--
-- Secure frames can't be moved, resized, shown or hidden in combat. Bars are
-- parented to UIParent and placed by absolute position (not anchored to the
-- ring, which would make the ring protected too). Layout changes made in
-- combat are applied on PLAYER_REGEN_ENABLED. Visibility (combat / target)
-- and stance paging run through secure state drivers, so they work in combat.

local ADDON, ns = ...
local MEDIA = "Interface\\AddOns\\" .. ADDON .. "\\media\\"
local WHITE = "Interface\\Buttons\\WHITE8X8"
local CA = C_ActionBar

local issecret = issecretvalue or function() return false end
local function plain(v) return not issecret(v) and v or nil end

ns.MAX_ACTION_BARS = 4
local MAX_BUTTONS = 12
local SHAPE_TEX = { round = MEDIA .. "disc", square = WHITE, diamond = MEDIA .. "diamond" }

-- Main-bar paging: Blizzard's bar pages, then stance/form bonus bars
-- (warrior stances, druid cat/bear, rogue stealth, priest shadowform).
local PAGE_COND = "[bar:2]2;[bar:3]3;[bar:4]4;[bar:5]5;[bar:6]6;"
    .. "[bonusbar:1]7;[bonusbar:2]8;[bonusbar:3]9;[bonusbar:4]10;1"

local SHOW_COND = {
    always = "show",
    combat = "[combat]show;hide",
    target = "[@target,exists]show;hide",
    either = "[combat]show;[@target,exists]show;hide",
}

local db
local bars = {}          -- bars[n] = header frame with .buttons
local ready, pending = false, false

local function K(n, key) return db["ab" .. n .. key] end

----------------------------------------------------------------------
-- Action API shims (C_ActionBar on newer clients, globals on older)
----------------------------------------------------------------------
local function HasAct(slot)
    local v
    if CA and CA.HasAction then v = CA.HasAction(slot) else v = HasAction(slot) end
    if issecret(v) then return true end
    return v and true or false
end

local function Texture(slot)
    if CA and CA.GetActionTexture then return CA.GetActionTexture(slot) end
    return GetActionTexture(slot)
end

local function Usable(slot)
    local u, noMana
    if CA and CA.IsUsableAction then u, noMana = CA.IsUsableAction(slot) else u, noMana = IsUsableAction(slot) end
    if issecret(u) or issecret(noMana) then return nil end
    return u, noMana
end

local function InRange(slot)
    local v
    if CA and CA.IsActionInRange then v = CA.IsActionInRange(slot) else v = IsActionInRange(slot) end
    if issecret(v) or v == nil then return nil end
    return v == true or v == 1
end

local function Checked(slot)
    local cur = (CA and CA.IsCurrentAction) and CA.IsCurrentAction(slot) or (IsCurrentAction and IsCurrentAction(slot))
    local auto = (CA and CA.IsAutoRepeatAction) and CA.IsAutoRepeatAction(slot) or (IsAutoRepeatAction and IsAutoRepeatAction(slot))
    return (plain(cur) or plain(auto)) and true or false
end

-- the key bound to the Blizzard bar that owns this slot (display only)
local function BindingFor(slot)
    if slot <= 12 or slot >= 73 then return "ACTIONBUTTON" .. ((slot - 1) % 12 + 1) end
    if slot >= 61 then return "MULTIACTIONBAR1BUTTON" .. (slot - 60) end
    if slot >= 49 then return "MULTIACTIONBAR2BUTTON" .. (slot - 48) end
    if slot >= 37 then return "MULTIACTIONBAR4BUTTON" .. (slot - 36) end
    if slot >= 25 then return "MULTIACTIONBAR3BUTTON" .. (slot - 24) end
end

local function ShortKey(key)
    if not key then return "" end
    key = key:gsub("SHIFT%-", "s"):gsub("CTRL%-", "c"):gsub("ALT%-", "a"):gsub("META%-", "m")
    key = key:gsub("BUTTON", "M"):gsub("MOUSEWHEELUP", "WU"):gsub("MOUSEWHEELDOWN", "WD")
    key = key:gsub("NUMPAD", "N"):gsub("PLUS", "+"):gsub("MINUS", "-")
    return key
end

----------------------------------------------------------------------
-- Painting (not protected: safe in combat)
----------------------------------------------------------------------
local function SlotOf(b) return b:GetAttribute("action") or 0 end

local function PaintCooldown(b, slot)
    if CA and CA.GetActionCooldown then
        local info = CA.GetActionCooldown(slot)
        local active = info and plain(info.isActive)
        local gcd = info and plain(info.isOnGCD)
        if active and (not gcd or db.abShowGCD) then
            local dur = CA.GetActionCooldownDuration and CA.GetActionCooldownDuration(slot)
            if dur and b.cd.SetCooldownFromDurationObject then
                b.cd:SetCooldownFromDurationObject(dur)
                return true
            end
        end
    elseif GetActionCooldown then
        local start, duration = GetActionCooldown(slot)
        start, duration = plain(start), plain(duration)
        if start and duration and duration > 0 and (duration > 1.5 or db.abShowGCD) then
            b.cd:SetCooldown(start, duration)
            return true
        end
    end
    b.cd:Clear()
    return false
end

local function PaintState(b, slot)
    local r, g, bl = 1, 1, 1
    local usable, noMana = Usable(slot)
    if usable == false then
        if noMana then r, g, bl = 0.45, 0.55, 1 else r, g, bl = 0.4, 0.4, 0.4 end
    end
    if db.abRange and InRange(slot) == false then r, g, bl = 1, 0.3, 0.3 end
    b.icon:SetVertexColor(r, g, bl)
    b.active:SetShown(Checked(slot))
end

local function PaintCount(b, slot)
    local text
    if CA and CA.GetActionDisplayCount then
        text = CA.GetActionDisplayCount(slot)
    elseif GetActionCount then
        local c = plain(GetActionCount(slot))
        text = (c and c > 1) and c or ""
    end
    if not pcall(b.count.SetText, b.count, text or "") then b.count:SetText("") end
end

-- Each Spud button has its own binding: a click on the button itself.
-- (built once per button and cached: hotkey labels repaint often)
local function CommandFor(b)
    local cmd = b.spudCommand
    if not cmd then
        cmd = "CLICK " .. b:GetName() .. ":LeftButton"
        b.spudCommand = cmd
        b.spudStanceBinding = "SHAPESHIFTBUTTON" .. b.index
    end
    return cmd
end

local function PaintHotkey(b, slot)
    if not db.abHotkeys then return b.hotkey:SetText("") end
    -- the button's own key first, else the key of the Blizzard bar owning the slot
    local key = GetBindingKey(CommandFor(b))
    if not key then
        local name = BindingFor(slot)
        key = name and GetBindingKey(name)
    end
    b.hotkey:SetText(ShortKey(key))
end

local bindMode = false -- keybind mode (Blizzard's Quick Keybind, or /spud keybind)

local function EmptyVisible()
    return db.abShowEmpty or ns.configOpen or bindMode or (GetCursorInfo() ~= nil)
end

-- honour the "cast on key down" setting, as Blizzard's buttons do
local function KeyDown()
    return GetCVarBool and GetCVarBool("ActionButtonUseKeyDown") or false
end

local function Paint(b)
    if b.isStance then return ns.Coalesce(ns.PaintStanceBar) end -- stance buttons paint themselves
    local slot = SlotOf(b)
    if slot <= 0 then return end
    if HasAct(slot) then
        b.icon:SetTexture(Texture(slot))
        b.icon:Show()
        b:SetAlpha(1)
        PaintCooldown(b, slot)
        PaintState(b, slot)
        PaintCount(b, slot)
    else
        b.icon:Hide()
        b.cd:Clear()
        b.count:SetText("")
        b.active:Hide()
        -- empty slots: alpha only (Hide would be blocked in combat)
        b:SetAlpha(EmptyVisible() and 1 or 0)
    end
    PaintHotkey(b, slot)
end

local function ForEachButton(fn)
    for _, h in pairs(bars) do -- pairs: bars are created on demand, so there can be gaps
        if h:IsShown() then
            for _, b in ipairs(h.buttons) do
                if b:IsShown() then fn(b) end
            end
        end
    end
end

function ns.PaintActionBars() if ready then ForEachButton(Paint) end end

-- Named per-button painters and their all-buttons passes (no closure per
-- event); the passes are coalesced to once a frame by the event handler.
local function CooldownOne(b) local s = SlotOf(b); if HasAct(s) then PaintCooldown(b, s) end end
local function StateOne(b) local s = SlotOf(b); if HasAct(s) then PaintState(b, s) end end
local function PaintAllCooldowns() ForEachButton(CooldownOne) end
local function PaintAllStates() ForEachButton(StateOne) end
local anyEnabled = false -- any bar turned on (set in SyncActionBars)

----------------------------------------------------------------------
-- Construction
----------------------------------------------------------------------
local ArmCapture -- keybind capture, defined in the Keybinds section below

local function MakeButton(h, n, i)
    local b = CreateFrame("CheckButton", "SpudBar" .. n .. "Button" .. i, h, "SecureActionButtonTemplate")
    b.barIndex, b.index = n, i
    -- both edges registered; useOnKeyDown picks which one fires (key bindings
    -- deliver a down and an up, like Blizzard's own action buttons)
    b:RegisterForClicks("AnyUp", "AnyDown")
    b:SetAttribute("type", "action")
    b:SetAttribute("useOnKeyDown", KeyDown())
    b:SetAttribute("action", i)
    b:RegisterForDrag("LeftButton", "RightButton")

    b.border = b:CreateTexture(nil, "BACKGROUND", nil, -1)
    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints()
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetAllPoints()
    b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    b.mask = b:CreateMaskTexture()
    b.mask:SetAllPoints()
    b.icon:AddMaskTexture(b.mask)
    b.bg:AddMaskTexture(b.mask)

    b.active = b:CreateTexture(nil, "OVERLAY")
    b.active:SetAllPoints()
    b.active:SetColorTexture(1, 1, 1, 0.25)
    b.active:AddMaskTexture(b.mask)
    b.active:Hide()
    b.hl = b:CreateTexture(nil, "OVERLAY", nil, 1)
    b.hl:SetAllPoints()
    b.hl:SetColorTexture(1, 1, 1, 0.15)
    b.hl:AddMaskTexture(b.mask)
    b.hl:Hide()
    -- keybind mode tint
    b.bindHL = b:CreateTexture(nil, "OVERLAY", nil, 2)
    b.bindHL:SetAllPoints()
    b.bindHL:SetColorTexture(0.3, 0.7, 1, 0.3)
    b.bindHL:AddMaskTexture(b.mask)
    b.bindHL:Hide()

    b.cd = CreateFrame("Cooldown", nil, b, "CooldownFrameTemplate")
    b.cd:SetAllPoints()
    b.cd:SetDrawEdge(false)
    b.cd:SetDrawBling(false)
    b.cd:EnableMouse(false)

    local top = CreateFrame("Frame", nil, b)
    top:SetAllPoints()
    top:SetFrameLevel(b.cd:GetFrameLevel() + 2)
    b.count = top:CreateFontString(nil, "OVERLAY")
    b.count:SetPoint("BOTTOMRIGHT", -1, 2)
    b.hotkey = top:CreateFontString(nil, "OVERLAY")
    b.hotkey:SetPoint("TOPRIGHT", -1, -2)

    b:HookScript("OnEnter", function(self)
        if bindMode then return ArmCapture(self) end -- keybind mode: capture keys over it
        self.hl:Show()
        if db.abTooltips then
            GameTooltip_SetDefaultAnchor(GameTooltip, self)
            if self.isStance then
                GameTooltip:SetShapeshift(self.index)
            else
                GameTooltip:SetAction(SlotOf(self))
            end
            GameTooltip:Show()
        end
    end)
    b:HookScript("OnLeave", function(self)
        self.hl:Hide()
        GameTooltip:Hide()
    end)
    -- dragging spells on and off: out of combat, and shift-held while locked
    b:HookScript("OnDragStart", function(self)
        if self.isStance or InCombatLockdown() then return end -- stance buttons are fixed
        if db.abLocked and not IsShiftKeyDown() then return end
        PickupAction(SlotOf(self))
        Paint(self)
    end)
    b:HookScript("OnReceiveDrag", function(self)
        if self.isStance or InCombatLockdown() then return end
        PlaceAction(SlotOf(self))
        Paint(self)
    end)
    -- paging changes the slot from secure code; repaint after it
    b:HookScript("OnAttributeChanged", function(self, name)
        if name == "action" then Paint(self) end
    end)
    return b
end

local function MakeBar(n)
    local h = CreateFrame("Frame", "SpudBar" .. n, UIParent, "SecureHandlerStateTemplate")
    h:SetFrameStrata("MEDIUM")
    h:SetFrameLevel(ns.frame:GetFrameLevel() + 6)
    h.buttons = {}
    for i = 1, MAX_BUTTONS do
        local b = MakeButton(h, n, i)
        h.buttons[i] = b
        h:SetFrameRef("b" .. i, b)
    end
    -- stance paging: rewrite every button's slot for the new page
    h:SetAttribute("_onstate-page", [[
        local page = tonumber(newstate) or 1
        local count = self:GetAttribute("count") or 12
        for i = 1, count do
            self:GetFrameRef("b" .. i):SetAttribute("action", (page - 1) * 12 + i)
        end
    ]])
    -- shown by its visibility driver (combat / target): bring it up to date
    h:HookScript("OnShow", function(self)
        for _, b in ipairs(self.buttons) do if b:IsShown() then Paint(b) end end
    end)
    h:Hide()
    return h
end

----------------------------------------------------------------------
-- Layout (protected: out of combat only)
----------------------------------------------------------------------
-- The rect (centre offset from the ring centre, width, height) a bar hangs off.
local function AnchorRect(n)
    local a = K(n, "Anchor")
    if (a == "player" or a == "target") and ns.UnitLineRect then
        local cx, cy, w, h = ns.UnitLineRect(a)
        if cx then return cx, cy, w, h end
    end
    local d = (ns.ringOuter or db.size / 2) * 2
    return 0, 0, d, d
end

local function StyleButton(b, size)
    local shape = SHAPE_TEX[db.abShape] and db.abShape or "square"
    local tex = SHAPE_TEX[shape]
    b:SetSize(size, size)
    b.mask:SetTexture(tex, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    b.cd:SetSwipeTexture(tex)
    b.cd:SetSwipeColor(0, 0, 0, 0.75)
    b.cd:SetHideCountdownNumbers(not db.abNumbers)
    b.cd.noCooldownCount = not db.abNumbers
    local cdText = b.cd.GetCountdownFontString and b.cd:GetCountdownFontString()
    if cdText then ns.ApplyFont(cdText, "CD", math.max(8, size * 0.42), db.cdTextColor) end

    b.bg:SetTexture(tex)
    b.bg:SetVertexColor(0.05, 0.05, 0.05, 0.6)
    local bw = shape == "square" and 1 or 2
    b.border:SetTexture(tex)
    b.border:ClearAllPoints()
    b.border:SetPoint("TOPLEFT", -bw, bw)
    b.border:SetPoint("BOTTOMRIGHT", bw, -bw)
    b.border:SetVertexColor(0, 0, 0, 0.9)
    b.border:SetShown(db.abBorder)

    ns.ApplyFont(b.count, "Bars", math.max(7, size * 0.34))
    ns.ApplyFont(b.hotkey, "Bars", math.max(7, size * 0.3), { 0.85, 0.85, 0.85 })
end

-- Position a bar's header (W x H) from its anchor settings. n is a bar
-- number, or "S" for the stance bar (same ab<n><Key> settings).
local function PlaceHeader(n, h, W, H, fx, fy, k)
    local anchor, gap = K(n, "Anchor"), K(n, "Gap")
    h:ClearAllPoints()
    if anchor == "screenTop" or anchor == "screenBottom" then
        -- screen edge: centred, Gap in from the edge, then the nudges
        local edge = anchor == "screenTop" and "TOP" or "BOTTOM"
        local dy = anchor == "screenTop" and -gap or gap
        h:SetPoint(edge, UIParent, edge, K(n, "X") * k, (dy + K(n, "Y")) * k)
    else
        -- beside the ring or a unit line
        local cx, cy, aw, ah = AnchorRect(n)
        local side = K(n, "Side")
        local x, y = cx, cy
        if side == "above" then y = cy + ah / 2 + gap + H / 2
        elseif side == "left" then x = cx - aw / 2 - gap - W / 2
        elseif side == "right" then x = cx + aw / 2 + gap + W / 2
        else y = cy - ah / 2 - gap - H / 2 end -- below
        x, y = x + K(n, "X"), y + K(n, "Y")
        h:SetPoint("CENTER", UIParent, "BOTTOMLEFT", (fx + x) * k, (fy + y) * k)
    end
    h:SetSize(W * k, H * k)
    h:SetAlpha(K(n, "Alpha"))
end

local function OnScreenEdge(n)
    local a = K(n, "Anchor")
    return a == "screenTop" or a == "screenBottom"
end

----------------------------------------------------------------------
-- Stance / form bar: one button per known stance, form, aura or presence
-- (GetShapeshiftFormInfo). Each casts its form's spell (secure "spell"
-- action); the button count follows the forms known, re-laid out of combat.
----------------------------------------------------------------------
local MAX_STANCES = 10
local stanceBar

local function NumForms()
    return GetNumShapeshiftForms and plain(GetNumShapeshiftForms()) or 0
end

local function MakeStanceBar()
    local h = CreateFrame("Frame", "SpudStanceBar", UIParent, "SecureHandlerStateTemplate")
    h:SetFrameStrata("MEDIUM")
    h:SetFrameLevel(ns.frame:GetFrameLevel() + 6)
    h.buttons = {}
    for i = 1, MAX_STANCES do
        local b = MakeButton(h, "S", i)
        b.isStance = true
        b:SetAttribute("type", "spell")
        h.buttons[i] = b
    end
    h:HookScript("OnShow", function() ns.Coalesce(ns.PaintStanceBar) end)
    h:Hide()
    return h
end

local function PaintStance(b)
    local icon, active, castable, sid = GetShapeshiftFormInfo(b.index)
    pcall(b.icon.SetTexture, b.icon, icon)
    b.icon:Show()
    b:SetAlpha(1)
    b.active:SetShown(plain(active) and true or false)
    b.icon:SetVertexColor(1, 1, 1)
    if plain(castable) == false then b.icon:SetVertexColor(0.4, 0.4, 0.4) end
    b.count:SetText("")
    -- cooldown: the form's spell, the same secret-safe way as the cooldown icons
    sid = plain(sid)
    local shown = false
    if sid and C_Spell and C_Spell.GetSpellCooldown then
        local info = C_Spell.GetSpellCooldown(sid)
        local activeCD = info and plain(info.isActive)
        local gcd = info and plain(info.isOnGCD)
        if activeCD and (not gcd or db.abShowGCD) then
            local dur = C_Spell.GetSpellCooldownDuration and C_Spell.GetSpellCooldownDuration(sid)
            if dur and b.cd.SetCooldownFromDurationObject then
                b.cd:SetCooldownFromDurationObject(dur)
                shown = true
            end
        end
    elseif GetShapeshiftFormCooldown then
        local start, duration = GetShapeshiftFormCooldown(b.index)
        start, duration = plain(start), plain(duration)
        if start and duration and duration > 0 and (duration > 1.5 or db.abShowGCD) then
            b.cd:SetCooldown(start, duration)
            shown = true
        end
    end
    if not shown then b.cd:Clear() end
    -- keybind label: its own, else Blizzard's stance-bar binding
    if db.abHotkeys then
        local key = GetBindingKey(CommandFor(b)) or GetBindingKey(b.spudStanceBinding)
        b.hotkey:SetText(ShortKey(key))
    else
        b.hotkey:SetText("")
    end
end

function ns.PaintStanceBar()
    if not (stanceBar and stanceBar:IsShown()) then return end
    for _, b in ipairs(stanceBar.buttons) do
        if b:IsShown() then PaintStance(b) end
    end
end

local function LayoutStance(fx, fy, k)
    local h = stanceBar
    local count = math.min(NumForms(), MAX_STANCES)
    local perRow = math.max(1, math.min(count, K("S", "PerRow")))
    local size, sp = K("S", "Size"), K("S", "Spacing")
    local rows = math.ceil(count / perRow)
    PlaceHeader("S", h, perRow * size + (perRow - 1) * sp, rows * size + (rows - 1) * sp, fx, fy, k)
    for i, b in ipairs(h.buttons) do
        local sid = i <= count and plain(select(4, GetShapeshiftFormInfo(i)))
        if sid then
            StyleButton(b, size * k)
            local col, row = (i - 1) % perRow, math.floor((i - 1) / perRow)
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", h, "TOPLEFT", col * (size + sp) * k, -row * (size + sp) * k)
            -- cast by name: "/cast Battle Stance" style, works for every client's forms
            b:SetAttribute("spell", (C_Spell and C_Spell.GetSpellName and plain(C_Spell.GetSpellName(sid))) or sid)
            b:SetAttribute("useOnKeyDown", KeyDown())
            b:Show()
        else
            b:Hide()
        end
    end
    RegisterStateDriver(h, "visibility", SHOW_COND[K("S", "Show")] or "show")
end

local function LayoutBar(n, h, fx, fy, k)
    local count = math.max(1, math.min(MAX_BUTTONS, K(n, "Count")))
    local perRow = math.max(1, math.min(count, K(n, "PerRow")))
    local size, sp = K(n, "Size"), K(n, "Spacing")
    local rows = math.ceil(count / perRow)
    local W = perRow * size + (perRow - 1) * sp
    local H = rows * size + (rows - 1) * sp

    PlaceHeader(n, h, W, H, fx, fy, k)
    h:SetAttribute("count", count)

    local stance = K(n, "Source") == "stance"
    local first = (K(n, "Page") - 1) * 12
    if stance then
        -- the driver only fires on a page change, so seed the current page now
        local page = tonumber(SecureCmdOptionParse and SecureCmdOptionParse(PAGE_COND) or 1) or 1
        first = (page - 1) * 12
    end
    for i, b in ipairs(h.buttons) do
        if i <= count then
            StyleButton(b, size * k)
            local col, row = (i - 1) % perRow, math.floor((i - 1) / perRow)
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", h, "TOPLEFT", col * (size + sp) * k, -row * (size + sp) * k)
            b:SetAttribute("action", first + i)
            b:SetAttribute("useOnKeyDown", KeyDown()) -- follows the CVar on each layout
            b:Show()
        else
            b:Hide()
        end
    end

    -- paging + visibility drivers
    UnregisterStateDriver(h, "page")
    if stance then
        RegisterStateDriver(h, "page", PAGE_COND)
    end
    RegisterStateDriver(h, "visibility", SHOW_COND[K(n, "Show")] or "show")
end

function ns.SyncActionBars()
    if not ready then return end
    anyEnabled = false
    for n = 1, ns.MAX_ACTION_BARS do if K(n, "Enabled") then anyEnabled = true end end
    if InCombatLockdown() then
        pending = true
        return
    end
    pending = false
    local fx, fy = ns.frame:GetCenter()
    local k = ns.frame:GetEffectiveScale() / UIParent:GetEffectiveScale()
    local ringShown = ns.frame:IsShown()
    for n = 1, ns.MAX_ACTION_BARS do
        local h = bars[n]
        -- screen-edge bars don't depend on the ring being shown or placed
        if K(n, "Enabled") and (OnScreenEdge(n) or (ringShown and fx)) then
            -- a bar's 12 secure buttons are only built the first time it's turned on
            -- (always out of combat: this function waits for combat to end)
            if not h then
                h = ns.Measure("action bars: create a bar", MakeBar, n)
                bars[n] = h
            end
            LayoutBar(n, h, fx, fy, k)
        elseif h then
            UnregisterStateDriver(h, "page")
            UnregisterStateDriver(h, "visibility")
            h:Hide()
        end
    end

    -- stance bar: only with forms known (a class without any never builds it)
    if K("S", "Enabled") and NumForms() > 0 and (OnScreenEdge("S") or (ringShown and fx)) then
        if not stanceBar then stanceBar = ns.Measure("action bars: create stance bar", MakeStanceBar) end
        LayoutStance(fx, fy, k)
    elseif stanceBar then
        UnregisterStateDriver(stanceBar, "visibility")
        stanceBar:Hide()
    end

    ns.PaintActionBars()
    ns.PaintStanceBar()
end

-- settings changed (from ApplyStyle)
function ns.RefreshActionBars()
    if not ready then return end
    ns.SyncActionBars()
    if pending then ns.PaintActionBars() end -- in combat: at least repaint
end

----------------------------------------------------------------------
-- Events
----------------------------------------------------------------------
local rangeTicker
local function UpdateRangeTicker()
    local want = db.abRange and anyEnabled and UnitExists("target")
    if want and not rangeTicker then
        rangeTicker = C_Timer.NewTicker(0.25, function() ns.Coalesce(PaintAllStates) end)
    elseif not want and rangeTicker then
        rangeTicker:Cancel()
        rangeTicker = nil
    end
end

local ev = CreateFrame("Frame")
local COOLDOWN_EVENTS = { ACTIONBAR_UPDATE_COOLDOWN = true, SPELL_UPDATE_COOLDOWN = true }
local STATE_EVENTS = { ACTIONBAR_UPDATE_USABLE = true, SPELL_UPDATE_USABLE = true,
                       ACTIONBAR_UPDATE_STATE = true, ACTION_USABLE_CHANGED = true }

ev:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_REGEN_ENABLED" then
        if pending then ns.SyncActionBars() end
        return
    end
    if not anyEnabled then return end -- no bars on: nothing to paint
    if COOLDOWN_EVENTS[event] then
        ns.Coalesce(PaintAllCooldowns)
    elseif STATE_EVENTS[event] then
        ns.Coalesce(PaintAllStates)
    elseif event == "PLAYER_TARGET_CHANGED" then
        UpdateRangeTicker()
        ns.Coalesce(PaintAllStates)
    else -- slot changes, bindings, cursor, world, stack counts: full repaint
        ns.Coalesce(ns.PaintActionBars)
    end
end)

----------------------------------------------------------------------
-- Keybinds
--
-- Each button binds as "CLICK SpudBar<n>Button<i>:LeftButton". Keybind mode
-- turns on with Blizzard's Quick Keybind Mode (or /spud keybind). Hovering a
-- button puts a plain capture frame of ours over it, which takes the next
-- key / mouse button / wheel and binds it. Blizzard's QuickKeybind button
-- mixin is NOT used: driving its secure input path from addon code taints it
-- (it causes ADDON_ACTION_FORBIDDEN errors), and our frame swallowing
-- the key keeps it out of Blizzard's input handling entirely. The overlay
-- also covers the button, so nothing gets cast while binding.
----------------------------------------------------------------------
local capture, hovered
local ownMode = false  -- opened with /spud keybind (we save); else Quick Keybind's Okay saves
local MODIFIER = { LSHIFT = true, RSHIFT = true, LCTRL = true, RCTRL = true,
                   LALT = true, RALT = true, LMETA = true, RMETA = true, UNKNOWN = true }

local function SetOutput(text)
    local q = QuickKeybindFrame
    if q and q:IsShown() and q.SetOutputText then pcall(q.SetOutputText, q, text) end
end

local function BindTooltip(b)
    GameTooltip:SetOwner(capture, "ANCHOR_RIGHT")
    if b.isStance then
        GameTooltip:AddLine(("Spud stance bar, button %d"):format(b.index))
    else
        GameTooltip:AddLine(("Spud bar %d, button %d"):format(b.barIndex, b.index))
    end
    local k1, k2 = GetBindingKey(CommandFor(b))
    if k1 then
        GameTooltip:AddLine(k2 and (k1 .. ", " .. k2) or k1, 1, 1, 1)
        GameTooltip:AddLine("Press a key to rebind. Escape unbinds.", 0.7, 0.7, 0.7)
    else
        GameTooltip:AddLine("Not bound", 1, 0.35, 0.35)
        GameTooltip:AddLine("Press a key, mouse button or wheel to bind it.", 0.7, 0.7, 0.7)
    end
    GameTooltip:Show()
end

local function Chord(key)
    if CreateKeyChordStringUsingMetaKeyState then return CreateKeyChordStringUsingMetaKeyState(key) end
    local prefix = ""
    if IsAltKeyDown() then prefix = prefix .. "ALT-" end
    if IsControlKeyDown() then prefix = prefix .. "CTRL-" end
    if IsShiftKeyDown() then prefix = prefix .. "SHIFT-" end
    return prefix .. key
end

local function Bind(input)
    if InCombatLockdown() or not hovered then return end
    local cmd = CommandFor(hovered)
    local old1, old2 = GetBindingKey(cmd)
    if input == "ESCAPE" then
        if old1 then SetBinding(old1) end
        if old2 then SetBinding(old2) end
        SetOutput(KEY_UNBOUND)
    else
        if MODIFIER[input] then return end -- wait for the actual key
        if GetConvertedKeyOrButton then input = GetConvertedKeyOrButton(input) end
        if IsKeyPressIgnoredForBinding and IsKeyPressIgnoredForBinding(input) then return end
        local key = Chord(input)
        if old1 then SetBinding(old1) end
        if old2 then SetBinding(old2) end
        if SetBinding(key, cmd) then SetOutput(KEY_BOUND) end
    end
    BindTooltip(hovered)
    ns.PaintActionBars() -- hotkey labels
    ns.PaintStanceBar()
end

local function GetCapture()
    if capture then return capture end
    capture = CreateFrame("Frame", nil, UIParent)
    capture:SetFrameStrata("FULLSCREEN_DIALOG")
    capture:EnableMouse(true)
    capture:EnableKeyboard(true) -- swallows the key: it never reaches Blizzard's bindings
    capture:EnableMouseWheel(true)
    capture:Hide()
    capture:SetScript("OnLeave", function(self)
        self:Hide()
        hovered = nil
        GameTooltip:Hide()
    end)
    capture:SetScript("OnKeyDown", function(_, key) Bind(key) end)
    capture:SetScript("OnMouseUp", function(_, button)
        if button ~= "LeftButton" and button ~= "RightButton" then Bind(button) end
    end)
    capture:SetScript("OnMouseWheel", function(_, delta)
        Bind(delta > 0 and "MOUSEWHEELUP" or "MOUSEWHEELDOWN")
    end)
    return capture
end

ArmCapture = function(b)
    if InCombatLockdown() then return end
    local c = GetCapture()
    hovered = b
    c:ClearAllPoints()
    c:SetAllPoints(b)
    c:Show()
    BindTooltip(b)
end

local function SetBindMode(on, own)
    if on and InCombatLockdown() then return ns.Print("can't change keybinds in combat.") end
    if bindMode == on then return end
    bindMode, ownMode = on, on and own or false
    if not on and capture then
        capture:Hide()
        hovered = nil
    end
    local function Mark(h)
        for _, b in ipairs(h.buttons) do b.bindHL:SetShown(on) end
        -- show combat / target-only bars while binding; Sync puts the rules back
        if on and h:IsShown() == false and not InCombatLockdown() then
            local n = h.buttons[1].barIndex
            if K(n, "Enabled") then RegisterStateDriver(h, "visibility", "show") end
        end
    end
    for _, h in pairs(bars) do Mark(h) end
    if stanceBar then Mark(stanceBar) end
    if not on then ns.SyncActionBars() end
    ns.PaintActionBars() -- empty slots show while binding
end

-- /spud keybind: our own mode, for clients without (or instead of) Quick Keybind
function ns.ToggleBindMode()
    if not (anyEnabled or (stanceBar and K("S", "Enabled"))) then
        return ns.Print("turn on an action bar or the stance bar first (Bars tab).")
    end
    if bindMode then
        local own = ownMode
        SetBindMode(false)
        if own and SaveBindings and GetCurrentBindingSet then SaveBindings(GetCurrentBindingSet()) end
        ns.Print("keybind mode off - bindings saved.")
    else
        SetBindMode(true, true)
        ns.Print("keybind mode: hover a Spud button and press a key (Escape unbinds). /spud keybind again to finish.")
    end
end

-- follow Blizzard's Quick Keybind Mode; its Okay / Cancel saves or reverts
local qkbHooked = false
local function HookQuickKeybind()
    if qkbHooked or not QuickKeybindFrame then return end
    qkbHooked = true
    QuickKeybindFrame:HookScript("OnShow", function() SetBindMode(true, false) end)
    QuickKeybindFrame:HookScript("OnHide", function() if not ownMode then SetBindMode(false) end end)
end

-- Stance bar events. Learning / losing a form changes the button count (a
-- re-layout, deferred past combat by SyncActionBars); everything else is a
-- repaint, coalesced to once a frame.
local stanceEv = CreateFrame("Frame")
stanceEv:SetScript("OnEvent", function(_, event)
    if not K("S", "Enabled") then return end
    if event == "UPDATE_SHAPESHIFT_FORMS" or event == "PLAYER_ENTERING_WORLD" then
        return ns.SyncActionBars()
    end
    ns.Coalesce(ns.PaintStanceBar)
end)

local qkbWatch = CreateFrame("Frame")
qkbWatch:RegisterEvent("ADDON_LOADED")
qkbWatch:SetScript("OnEvent", function() HookQuickKeybind() end)

function ns.InitActionBars()
    HookQuickKeybind()
    C_Timer.After(1, HookQuickKeybind) -- it may be created a little after login
    db = ns.db
    -- no bars built here: SyncActionBars makes each one when it's first turned on
    ready = true
    for _, e in ipairs({ "PLAYER_REGEN_ENABLED", "ACTIONBAR_SLOT_CHANGED", "ACTIONBAR_UPDATE_COOLDOWN",
                         "SPELL_UPDATE_COOLDOWN", "ACTIONBAR_UPDATE_USABLE", "SPELL_UPDATE_USABLE",
                         "ACTIONBAR_UPDATE_STATE", "ACTION_USABLE_CHANGED", "PLAYER_TARGET_CHANGED",
                         "UPDATE_BINDINGS", "CURSOR_CHANGED", "CURSOR_UPDATE", "PLAYER_ENTERING_WORLD",
                         "BAG_UPDATE_DELAYED" }) do
        pcall(ev.RegisterEvent, ev, e)
    end
    -- the player's own gear only (unfiltered, every party member's fires it)
    pcall(ev.RegisterUnitEvent, ev, "UNIT_INVENTORY_CHANGED", "player")
    for _, e in ipairs({ "UPDATE_SHAPESHIFT_FORM", "UPDATE_SHAPESHIFT_FORMS", "UPDATE_SHAPESHIFT_USABLE",
                         "UPDATE_SHAPESHIFT_COOLDOWN", "SPELL_UPDATE_COOLDOWN", "UPDATE_BINDINGS",
                         "PLAYER_ENTERING_WORLD" }) do
        pcall(stanceEv.RegisterEvent, stanceEv, e)
    end
    ns.frame:HookScript("OnShow", function() ns.SyncActionBars() end)
    ns.frame:HookScript("OnHide", function() ns.SyncActionBars() end)
    ns.SyncActionBars()
    UpdateRangeTicker()
    ns.UpdateActionRangeTicker = UpdateRangeTicker
end
