-- Spud options window + minimap button. Flat widgets built from plain
-- textures, so nothing depends on Blizzard templates that vary by client.

local ADDON, ns = ...

local WHITE = "Interface\\Buttons\\WHITE8X8"
-- Spud's own flat ring icon (media/icon.tga, neutral white so it can be class-tinted)
local ICON = "Interface\\AddOns\\" .. ADDON .. "\\media\\icon"
-- Accent colours follow the player's class; filled in by SetAccent() before
-- the panel is built (the tables are updated in place).
local ACCENT = { 0.86, 0.17, 0.17 } -- lines, ticks, borders, slider fills
local FILL = { 0.86, 0.17, 0.17 }   -- selected tabs/choices and the title bar (white text on top)
local LIGHT = { 1, 0.5, 0.5 }       -- value text

local function SetAccent()
    local _, class = UnitClass("player")
    if issecretvalue and issecretvalue(class) then class = nil end
    local c = class and ((C_ClassColor and C_ClassColor.GetClassColor(class))
        or (RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]))
    if not c then return end
    local r, g, b = c.r, c.g, c.b
    ACCENT[1], ACCENT[2], ACCENT[3] = r, g, b
    -- bright class colours (priest white, rogue yellow) need darkening under white text
    local lum = 0.299 * r + 0.587 * g + 0.114 * b
    local k = lum > 0.45 and 0.45 / lum or 1
    FILL[1], FILL[2], FILL[3] = r * k, g * k, b * k
    LIGHT[1], LIGHT[2], LIGHT[3] = r + (1 - r) * 0.4, g + (1 - g) * 0.4, b + (1 - b) * 0.4
end
local WIDTH, PAD = 440, 16
local INNER_W = WIDTH - PAD * 2

local panel
local refreshers = {}
local refreshing = false

local function db() return ns.db end

-- A slider drag fires many value changes; the full restyle (ring, bars,
-- auras, every options widget) runs once a frame, not once per change.
local function Set(key, value)
    db()[key] = value
    ns.Coalesce(ns.ApplyStyle)
end

-- SetBackdrop rebuilds a frame's border textures, so it runs once per frame;
-- later calls (selection highlights on every refresh) only recolour.
local FLAT_BACKDROP = { bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 }
local function Flat(f, r, g, b, a, br, bg, bb, ba)
    if not f.spudFlat then
        if not f.SetBackdrop then Mixin(f, BackdropTemplateMixin) end
        f:SetBackdrop(FLAT_BACKDROP)
        f.spudFlat = true
    end
    f:SetBackdropColor(r, g, b, a)
    f:SetBackdropBorderColor(br or 0, bg or 0, bb or 0, ba or 1)
end

----------------------------------------------------------------------
-- Widgets. Each takes the panel and a y cursor, returns the new cursor.
----------------------------------------------------------------------
local function Header(parent, y, text)
    local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    fs:SetPoint("TOPLEFT", PAD, y)
    fs:SetText(text)
    local line = parent:CreateTexture(nil, "ARTWORK")
    line:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 0.6)
    line:SetHeight(1)
    line:SetPoint("TOPLEFT", PAD, y - 16)
    line:SetPoint("TOPRIGHT", -PAD, y - 16)
    return y - 26
end

local function Checkbox(parent, y, label, get, set)
    local row = CreateFrame("Button", nil, parent)
    row:SetSize(INNER_W, 18)
    row:SetPoint("TOPLEFT", PAD, y)

    local box = CreateFrame("Frame", nil, row, "BackdropTemplate")
    box:SetSize(14, 14)
    box:SetPoint("LEFT")
    Flat(box, 0.12, 0.12, 0.13, 1)

    local check = box:CreateTexture(nil, "OVERLAY")
    check:SetColorTexture(unpack(ACCENT))
    check:SetPoint("TOPLEFT", 3, -3)
    check:SetPoint("BOTTOMRIGHT", -3, 3)

    local fs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("LEFT", box, "RIGHT", 8, 0)
    fs:SetText(label)

    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetColorTexture(1, 1, 1, 0.04)
    hl:SetAllPoints()

    row:SetScript("OnClick", function() set(not get()) end)
    table.insert(refreshers, function() check:SetShown(get() and true or false) end)
    return y - 24
end

local function Slider(parent, y, label, key, minV, maxV, step, fmt)
    local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("TOPLEFT", PAD, y)
    fs:SetText(label)

    local val = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    val:SetPoint("TOPRIGHT", -PAD, y)
    val:SetTextColor(unpack(LIGHT))

    local s = CreateFrame("Slider", nil, parent, "BackdropTemplate")
    s:SetOrientation("HORIZONTAL")
    s:SetSize(INNER_W, 10)
    s:SetPoint("TOPLEFT", PAD, y - 16)
    Flat(s, 0.12, 0.12, 0.13, 1)
    s:SetMinMaxValues(minV, maxV)
    s:SetValueStep(step)
    s:SetObeyStepOnDrag(true)
    s:EnableMouseWheel(false) -- the wheel scrolls the page instead

    local thumb = s:CreateTexture(nil, "OVERLAY")
    thumb:SetColorTexture(0.95, 0.95, 0.95)
    thumb:SetSize(6, 14)
    s:SetThumbTexture(thumb)

    local fill = s:CreateTexture(nil, "ARTWORK")
    fill:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 0.85)
    fill:SetPoint("TOPLEFT", 1, -1)
    fill:SetPoint("BOTTOMLEFT", 1, 1)
    fill:SetPoint("RIGHT", thumb, "CENTER")

    local function show(v) val:SetText(type(fmt) == "function" and fmt(v) or string.format(fmt, v)) end

    s:SetScript("OnValueChanged", function(self, v)
        v = math.floor(v / step + 0.5) * step
        show(v)
        if not refreshing and db()[key] ~= v then Set(key, v) end
    end)
    table.insert(refreshers, function()
        s:SetValue(db()[key])
        show(db()[key])
    end)
    return y - 38
end

local function Choice(parent, y, label, key, options)
    local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("TOPLEFT", PAD, y)
    fs:SetText(label)

    local w = (INNER_W - 4 * (#options - 1)) / #options
    local buttons = {}
    for i, opt in ipairs(options) do
        local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
        b:SetSize(w, 20)
        b:SetPoint("TOPLEFT", PAD + (i - 1) * (w + 4), y - 16)
        local t = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        t:SetPoint("CENTER")
        t:SetText(opt.text)
        b:SetScript("OnClick", function() Set(key, opt.value) end)
        buttons[i] = { b = b, value = opt.value }
    end
    table.insert(refreshers, function()
        for _, e in ipairs(buttons) do
            if db()[key] == e.value then
                Flat(e.b, FILL[1], FILL[2], FILL[3], 0.9)
            else
                Flat(e.b, 0.12, 0.12, 0.13, 1)
            end
        end
    end)
    return y - 44
end

local function OpenColorPicker(key)
    local r, g, b = unpack(db()[key])
    local function apply()
        local nr, ng, nb = ColorPickerFrame:GetColorRGB()
        if key == "color" then db().colorMode = "custom" end -- picking a ring colour means custom
        Set(key, { nr, ng, nb })
    end
    local function cancel() Set(key, { r, g, b }) end
    if ColorPickerFrame.SetupColorPickerAndShow then
        ColorPickerFrame:SetupColorPickerAndShow({
            r = r, g = g, b = b, hasOpacity = false,
            swatchFunc = apply, cancelFunc = cancel,
        })
    else
        ColorPickerFrame.hasOpacity = false
        ColorPickerFrame.func = apply
        ColorPickerFrame.cancelFunc = cancel
        ColorPickerFrame.previousValues = { r, g, b }
        ColorPickerFrame:SetColorRGB(r, g, b)
        ColorPickerFrame:Hide()
        ColorPickerFrame:Show()
    end
end

local function ColorSwatch(parent, y, label, key)
    local row = CreateFrame("Button", nil, parent)
    row:SetSize(INNER_W, 18)
    row:SetPoint("TOPLEFT", PAD, y)

    local sw = CreateFrame("Frame", nil, row, "BackdropTemplate")
    sw:SetSize(28, 14)
    sw:SetPoint("LEFT")
    Flat(sw, 1, 1, 1, 1)

    local fs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("LEFT", sw, "RIGHT", 8, 0)
    fs:SetText(label)

    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetColorTexture(1, 1, 1, 0.04)
    hl:SetAllPoints()

    row:SetScript("OnClick", function() OpenColorPicker(key) end)
    table.insert(refreshers, function() sw:SetBackdropColor(unpack(db()[key])) end)
    return y - 24
end

local function FlatButton(parent, text, w)
    local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
    b:SetSize(w, 22)
    Flat(b, 0.14, 0.14, 0.15, 1)
    local t = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    t:SetPoint("CENTER")
    t:SetText(text)
    b:SetScript("OnEnter", function(self) self:SetBackdropBorderColor(unpack(ACCENT)) end)
    b:SetScript("OnLeave", function(self) self:SetBackdropBorderColor(0, 0, 0, 1) end)
    return b
end

----------------------------------------------------------------------
-- Tracked-cooldown list: add box, drop target, rows with reorder/remove
----------------------------------------------------------------------
local LIST_ROWS = 12

local function SpellList(parent, y)
    -- separate lists per specialisation / talent group
    y = Checkbox(parent, y, "Separate lists per specialisation",
        function() return db().cdPerSpec end,
        function(v) db().cdPerSpec = v; ns.ReloadCooldowns(); ns.RefreshConfig() end)

    -- which list is being edited: Always, No form, or a stance/form
    local hint = parent:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    hint:SetPoint("TOPLEFT", PAD, y - 2)
    hint:SetWidth(INNER_W)
    hint:SetJustifyH("LEFT")
    y = y - 30
    local rowY = y
    local setButtons = {}
    local function SetButton(i)
        if setButtons[i] then return setButtons[i] end
        local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
        b:SetHeight(24)
        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.icon:SetSize(18, 18)
        b.icon:SetPoint("CENTER")
        b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        b.text:SetPoint("CENTER")
        -- underline marks the stance/form you're in right now
        b.cur = b:CreateTexture(nil, "OVERLAY")
        b.cur:SetColorTexture(1, 1, 1, 0.9)
        b.cur:SetHeight(2)
        b.cur:SetPoint("BOTTOMLEFT", 3, 2)
        b.cur:SetPoint("BOTTOMRIGHT", -3, 2)
        b:SetScript("OnClick", function(self) ns.SetCooldownEditSet(self.key); ns.RefreshConfig() end)
        b:SetScript("OnEnter", function(self)
            self:SetBackdropBorderColor(unpack(ACCENT))
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine(self.label)
            GameTooltip:AddLine(self.tip, 0.8, 0.8, 0.8, true)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function(self)
            self:SetBackdropBorderColor(0, 0, 0, 1)
            GameTooltip:Hide()
        end)
        setButtons[i] = b
        return b
    end
    table.insert(refreshers, function()
        local sets = ns.CooldownSets()
        local editing, current = ns.CooldownEditSet(), ns.CurrentFormKey()
        local x, label = PAD, "Always"
        for i, s in ipairs(sets) do
            local b = SetButton(i)
            b.key, b.label, b.tip = s.key, s.label, s.tip
            local w = s.icon and 28 or 64
            b:SetWidth(w)
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", x, rowY)
            x = x + w + 4
            b.icon:SetShown(s.icon ~= nil)
            if s.icon then b.icon:SetTexture(s.icon) end
            b.text:SetText(s.icon and "" or s.label)
            b.cur:SetShown(s.key ~= "always" and s.key == current)
            if s.key == editing then
                Flat(b, FILL[1], FILL[2], FILL[3], 0.9)
                label = s.label
            else
                Flat(b, 0.12, 0.12, 0.13, 1)
            end
            b:Show()
        end
        for i = #sets + 1, #setButtons do setButtons[i]:Hide() end
        local spec = ns.CooldownSpecLabel()
        local where = spec and (" (" .. spec .. ")") or ""
        if #sets == 1 then
            hint:SetText("Editing: |cffffffffAlways|r" .. where .. ". This class has no stances or forms.")
        elseif editing == "always" then
            hint:SetText("Editing: |cffffffffAlways|r" .. where .. " - shown in every stance/form."
                .. " Pick a stance/form to add spells only shown there.")
        else
            hint:SetText("Editing: |cffffffff" .. label .. "|r" .. where
                .. " - added to Always while in it. Underline = where you are now.")
        end
    end)
    y = y - 32

    -- add by name / ID
    local box = CreateFrame("EditBox", nil, parent, "BackdropTemplate")
    box:SetSize(INNER_W - 70, 22)
    box:SetPoint("TOPLEFT", PAD, y)
    Flat(box, 0.12, 0.12, 0.13, 1)
    box:SetFontObject("GameFontHighlightSmall")
    box:SetTextInsets(6, 6, 0, 0)
    box:SetAutoFocus(false)
    local ph = box:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    ph:SetPoint("LEFT", 6, 0)
    ph:SetText("Spell name or ID, e.g. Overpower")
    box:SetScript("OnTextChanged", function(self) ph:SetShown(self:GetText() == "") end)
    box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)

    local add = FlatButton(parent, "Add", 62)
    add:SetPoint("LEFT", box, "RIGHT", 8, 0)
    local function DoAdd(input)
        local ok, msg = ns.AddCooldown(input)
        ns.Print(ok and ("now tracking " .. msg .. ".") or msg)
        if ok then box:SetText("") end
        ns.RefreshConfig()
    end
    add:SetScript("OnClick", function() DoAdd(strtrim(box:GetText())) end)
    box:SetScript("OnEnterPressed", function(self) DoAdd(strtrim(self:GetText())); self:ClearFocus() end)
    y = y - 28

    -- drop a spell from the spellbook / action bar
    local drop = CreateFrame("Button", nil, parent, "BackdropTemplate")
    drop:SetSize(INNER_W, 24)
    drop:SetPoint("TOPLEFT", PAD, y)
    Flat(drop, 0.09, 0.09, 0.1, 1, 0.25, 0.25, 0.27, 1)
    local dt = drop:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    dt:SetPoint("CENTER")
    dt:SetText("...or drag a spell from your spellbook and drop it here")
    local function Receive()
        local kind, a1, a2, a3 = GetCursorInfo()
        if kind == "spell" then
            -- modern clients put the spell ID 3rd or 4th depending on version
            local id = (type(a3) == "number" and a3) or (type(a2) == "number" and a2 > 100 and a2) or a1
            ClearCursor()
            DoAdd(id)
        end
    end
    drop:SetScript("OnReceiveDrag", Receive)
    drop:SetScript("OnClick", Receive)
    drop:SetScript("OnEnter", function(self) self:SetBackdropBorderColor(unpack(ACCENT)) end)
    drop:SetScript("OnLeave", function(self) self:SetBackdropBorderColor(0.25, 0.25, 0.27, 1) end)
    y = y - 32

    -- rows
    local rows = {}
    for i = 1, LIST_ROWS do
        local r = CreateFrame("Frame", nil, parent)
        r:SetSize(INNER_W, 20)
        r:SetPoint("TOPLEFT", PAD, y - (i - 1) * 22)
        local bg = r:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetColorTexture(1, 1, 1, i % 2 == 0 and 0.03 or 0.015)

        r.icon = r:CreateTexture(nil, "ARTWORK")
        r.icon:SetSize(16, 16)
        r.icon:SetPoint("LEFT", 2, 0)
        r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        r.name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        r.name:SetPoint("LEFT", r.icon, "RIGHT", 6, 0)
        r.name:SetJustifyH("LEFT")

        local function Small(text, xoff, fn)
            local b = CreateFrame("Button", nil, r)
            b:SetSize(18, 18)
            b:SetPoint("RIGHT", xoff, 0)
            local t = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            t:SetPoint("CENTER")
            t:SetText(text)
            b:SetScript("OnClick", function() fn(r.index) ns.RefreshConfig() end)
            b:SetScript("OnEnter", function() t:SetTextColor(unpack(ACCENT)) end)
            b:SetScript("OnLeave", function() t:SetTextColor(1, 1, 1) end)
            return b
        end
        Small("x", -2, ns.RemoveCooldown)
        Small("v", -24, function(idx) ns.MoveCooldown(idx, 1) end)
        Small("^", -44, function(idx) ns.MoveCooldown(idx, -1) end)

        -- glow toggle: a dot lit in the glow colour when this spell glows
        local gb = CreateFrame("Button", nil, r)
        gb:SetSize(18, 18)
        gb:SetPoint("RIGHT", -68, 0)
        r.glowDot = gb:CreateTexture(nil, "ARTWORK")
        r.glowDot:SetTexture("Interface\\AddOns\\" .. ADDON .. "\\media\\disc")
        r.glowDot:SetSize(10, 10)
        r.glowDot:SetPoint("CENTER")
        gb:SetScript("OnClick", function() ns.ToggleCooldownGlow(r.index) ns.RefreshConfig() end)
        gb:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine("Glow when usable")
            GameTooltip:AddLine("Click to toggle for this spell.", 0.8, 0.8, 0.8)
            GameTooltip:Show()
        end)
        gb:SetScript("OnLeave", function() GameTooltip:Hide() end)
        rows[i] = r
    end

    local empty = parent:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    empty:SetPoint("TOPLEFT", PAD + 4, y - 4)
    empty:SetText("Nothing tracked yet.")

    table.insert(refreshers, function()
        local list = ns.CooldownEntries()
        empty:SetShown(#list == 0)
        for i, r in ipairs(rows) do
            local e = list[i]
            if e then
                r.index = i
                r.icon:SetTexture(e.tex)
                if ns.CooldownGlows(e.id) then
                    r.glowDot:SetVertexColor(unpack(db().cdGlowColor))
                else
                    r.glowDot:SetVertexColor(0.25, 0.25, 0.27)
                end
                if e.spellID then
                    r.name:SetText(e.name or ("spell " .. e.id))
                    r.icon:SetDesaturated(false)
                else
                    r.name:SetText((e.name or ("spell " .. e.id)) .. "  |cff808080(not known)|r")
                    r.icon:SetDesaturated(true)
                end
                r:Show()
            else
                r:Hide()
            end
        end
    end)
    y = y - LIST_ROWS * 22 - 6

    local className = (UnitClass("player"))
    if issecretvalue and issecretvalue(className) then className = "class" end
    local defaults = FlatButton(parent, "Add known " .. (className or "class"):lower() .. " cooldowns", 190)
    defaults:SetPoint("TOPLEFT", PAD, y)
    defaults:SetScript("OnClick", function()
        local n = ns.AddClassDefaults()
        ns.Print(n > 0 and ("added " .. n .. " spells.") or "nothing new to add.")
        ns.RefreshConfig()
    end)
    local clear = FlatButton(parent, "Clear list", 100)
    clear:SetPoint("TOPRIGHT", -PAD, y)
    clear:SetScript("OnClick", function()
        if IsShiftKeyDown() then
            ns.ClearCooldowns()
            ns.RefreshConfig()
        else
            ns.Print("shift-click Clear list to confirm.")
        end
    end)
    return y - 30
end

----------------------------------------------------------------------
-- Font dropdown: one shared popup list, each name drawn in its own face
----------------------------------------------------------------------
local SAME = "(Same as main font)"
local popup

local function FontPopup()
    if popup then return popup end
    popup = CreateFrame("Frame", nil, panel, "BackdropTemplate")
    Flat(popup, 0.08, 0.08, 0.09, 0.98, ACCENT[1], ACCENT[2], ACCENT[3], 1)
    popup:SetFrameStrata("FULLSCREEN_DIALOG")
    popup:EnableMouse(true)
    popup:Hide()

    local sf = CreateFrame("ScrollFrame", nil, popup)
    sf:SetPoint("TOPLEFT", 1, -1)
    sf:SetPoint("BOTTOMRIGHT", -1, 1)
    local child = CreateFrame("Frame", nil, sf)
    sf:SetScrollChild(child)
    sf:EnableMouseWheel(true)
    sf:SetScript("OnMouseWheel", function(self, delta)
        local maxScroll = math.max(0, child:GetHeight() - self:GetHeight())
        self:SetVerticalScroll(math.min(maxScroll, math.max(0, self:GetVerticalScroll() - delta * 40)))
    end)
    popup.sf, popup.child, popup.rows = sf, child, {}
    return popup
end

local function OpenFontPopup(anchor, key, allowSame)
    local pp = FontPopup()
    if pp:IsShown() and pp.anchor == anchor then pp:Hide() return end
    pp.anchor = anchor

    local names = ns.FontList()
    if allowSame then table.insert(names, 1, SAME) end
    local ROW = 20
    pp.child:SetSize(INNER_W - 2, #names * ROW)
    for i, name in ipairs(names) do
        local r = pp.rows[i]
        if not r then
            r = CreateFrame("Button", nil, pp.child)
            r:SetHeight(ROW)
            r.text = r:CreateFontString(nil, "OVERLAY")
            r.text:SetPoint("LEFT", 8, 0)
            local hl = r:CreateTexture(nil, "HIGHLIGHT")
            hl:SetAllPoints()
            hl:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 0.35)
            r.sel = r:CreateTexture(nil, "BACKGROUND")
            r.sel:SetAllPoints()
            r.sel:SetColorTexture(1, 1, 1, 0.06)
            pp.rows[i] = r
        end
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", 0, -(i - 1) * ROW)
        r:SetPoint("TOPRIGHT", 0, -(i - 1) * ROW)
        local face = name == SAME and db().font or name
        if not r.text:SetFont(ns.FontPath(face), 12, "") then
            r.text:SetFont(STANDARD_TEXT_FONT, 12, "")
        end
        r.text:SetText(name)
        local value = name == SAME and "" or name
        r.sel:SetShown((db()[key] or "") == value)
        r:SetScript("OnClick", function()
            pp:Hide()
            Set(key, value)
        end)
        r:Show()
    end
    for i = #names + 1, #pp.rows do pp.rows[i]:Hide() end

    pp:ClearAllPoints()
    pp:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -2)
    pp:SetSize(INNER_W, math.min(#names * ROW, 260) + 2)
    pp.sf:SetVerticalScroll(0)
    pp:Show()
end

local function FontDropdown(parent, y, label, key, allowSame)
    local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("TOPLEFT", PAD, y)
    fs:SetText(label)

    local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
    b:SetSize(INNER_W, 22)
    b:SetPoint("TOPLEFT", PAD, y - 16)
    Flat(b, 0.12, 0.12, 0.13, 1)
    local t = b:CreateFontString(nil, "OVERLAY")
    t:SetPoint("LEFT", 8, 0)
    local arrow = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    arrow:SetPoint("RIGHT", -8, 0)
    arrow:SetText("v")
    b:SetScript("OnClick", function(self) OpenFontPopup(self, key, allowSame) end)
    b:SetScript("OnEnter", function(self) self:SetBackdropBorderColor(unpack(ACCENT)) end)
    b:SetScript("OnLeave", function(self) self:SetBackdropBorderColor(0, 0, 0, 1) end)

    table.insert(refreshers, function()
        local v = db()[key]
        local shown = (v == nil or v == "") and (allowSame and SAME or "Default") or v
        local face = (v == nil or v == "") and db().font or v
        if not t:SetFont(ns.FontPath(face), 12, "") then t:SetFont(STANDARD_TEXT_FONT, 12, "") end
        t:SetText(shown)
    end)
    return y - 44
end

----------------------------------------------------------------------
-- Panel
----------------------------------------------------------------------
local function ClockLabel(v)
    local names = { [12] = "top", [3] = "right", [6] = "bottom", [9] = "left" }
    return v .. " o'clock" .. (names[v] and (" (" .. names[v] .. ")") or "")
end

local function BuildPanel()
    SetAccent()
    panel = CreateFrame("Frame", "SpudConfigFrame", UIParent, "BackdropTemplate")
    Flat(panel, 0.06, 0.06, 0.07, 0.96)
    panel:SetFrameStrata("DIALOG")
    panel:SetPoint("CENTER", 0, 60)
    panel:SetMovable(true)
    panel:SetClampedToScreen(true)
    panel:EnableMouse(true)
    panel:RegisterForDrag("LeftButton")
    panel:SetScript("OnDragStart", panel.StartMoving)
    panel:SetScript("OnDragStop", panel.StopMovingOrSizing)
    -- ApplyStyle also refreshes the controls; configOpen drives the queue-icon preview
    panel:SetScript("OnShow", function() ns.configOpen = true; ns.ApplyStyle() end)
    panel:SetScript("OnHide", function() ns.configOpen = false; ns.ApplyStyle() end)
    table.insert(UISpecialFrames, "SpudConfigFrame") -- Esc closes it

    -- title bar
    local bar = panel:CreateTexture(nil, "ARTWORK")
    bar:SetColorTexture(FILL[1], FILL[2], FILL[3], 0.9)
    bar:SetPoint("TOPLEFT", 1, -1)
    bar:SetPoint("TOPRIGHT", -1, -1)
    bar:SetHeight(24)

    local icon = panel:CreateTexture(nil, "OVERLAY")
    icon:SetTexture(ICON) -- white on the class-coloured title bar
    icon:SetSize(18, 18)
    icon:SetPoint("LEFT", bar, "LEFT", 5, 0)

    local title = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    title:SetPoint("LEFT", icon, "RIGHT", 6, 0)
    title:SetText("Spud")

    local close = CreateFrame("Button", nil, panel)
    close:SetSize(24, 24)
    close:SetPoint("TOPRIGHT", -1, -1)
    local x = close:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    x:SetPoint("CENTER")
    x:SetText("x")
    close:SetScript("OnClick", function() panel:Hide() end)
    close:SetScript("OnEnter", function() x:SetTextColor(1, 0.8, 0.3) end)
    close:SetScript("OnLeave", function() x:SetTextColor(1, 1, 1) end)

    -- Tabs: each page is the scroll child of its own scroll frame; widgets lay
    -- out from the page's top, and the mouse wheel scrolls long pages.
    local tabNames = { "General", "Ring", "Swing", "Queue", "Fonts", "Spells", "Look", "Glow", "Units", "Auras", "Bars" }
    local PER_ROW = 6
    local tabRows = math.ceil(#tabNames / PER_ROW)
    local TAB_TOP, VIEW_MAX = -32, 470
    local PAGE_TOP = TAB_TOP - tabRows * 26 - 4
    local pages, scrolls, tabs = {}, {}, {}
    local tabW = (INNER_W - 4 * (PER_ROW - 1)) / PER_ROW

    local builders = {} -- page name -> function that builds it (run once, on first open)

    local function SelectTab(name)
        if not pages[name] then name = "General" end
        if popup then popup:Hide() end
        ns.configTab = name
        local build = builders[name]
        if build then
            builders[name] = nil
            ns.Measure("options: build " .. name .. " tab", build)
            scrolls[name]:UpdateThumb()
            if ns.RefreshConfig then ns.RefreshConfig() end -- give the new widgets their values
        end
        for n, sf in pairs(scrolls) do sf:SetShown(n == name) end
        for n, t in pairs(tabs) do
            if n == name then
                Flat(t, FILL[1], FILL[2], FILL[3], 0.9)
            else
                Flat(t, 0.12, 0.12, 0.13, 1)
            end
        end
    end

    for i, name in ipairs(tabNames) do
        local t = CreateFrame("Button", nil, panel, "BackdropTemplate")
        t:SetSize(tabW, 22)
        local col, row = (i - 1) % PER_ROW, math.floor((i - 1) / PER_ROW)
        t:SetPoint("TOPLEFT", PAD + col * (tabW + 4), TAB_TOP - row * 26)
        local fs = t:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        fs:SetPoint("CENTER")
        fs:SetText(name)
        t:SetScript("OnClick", function() SelectTab(name) end)
        tabs[name] = t

        local sf = CreateFrame("ScrollFrame", nil, panel)
        sf:SetPoint("TOPLEFT", 0, PAGE_TOP)
        sf:SetPoint("TOPRIGHT", 0, PAGE_TOP)
        sf:EnableMouseWheel(true)
        local p = CreateFrame("Frame", nil, sf)
        p:SetSize(WIDTH, 1)
        sf:SetScrollChild(p)

        -- thin scroll indicator on the right edge
        local thumb = sf:CreateTexture(nil, "OVERLAY")
        thumb:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 0.7)
        thumb:SetWidth(3)
        sf.thumb = thumb
        function sf:UpdateThumb()
            local view, content = self:GetHeight(), p.contentH or 0
            if content <= view + 1 then thumb:Hide() return end
            local h = math.max(20, view * view / content)
            local frac = self:GetVerticalScroll() / (content - view)
            thumb:ClearAllPoints()
            thumb:SetPoint("TOPRIGHT", -4, -(view - h) * frac)
            thumb:SetHeight(h)
            thumb:Show()
        end
        sf:SetScript("OnMouseWheel", function(self, delta)
            local maxScroll = math.max(0, (p.contentH or 0) - self:GetHeight())
            local v = math.min(maxScroll, math.max(0, self:GetVerticalScroll() - delta * 40))
            self:SetVerticalScroll(v)
            self:UpdateThumb()
        end)

        pages[name], scrolls[name] = p, sf
    end

    local function Pct(v) return math.floor(v * 100 + 0.5) .. "%" end
    local function AngleLabel(v)
        v = math.floor(v + 0.5) % 360
        local t = v .. "\194\176"
        if v % 30 == 0 then
            t = t .. "  (" .. ClockLabel(v == 0 and 12 or v / 30) .. ")"
        end
        return t
    end
    local function Done(page, y)
        page.contentH = -y + 8
        page:SetHeight(page.contentH)
    end

    -- General
    builders.General = function()
    local p, y = pages.General, -4
    y = Checkbox(p, y, "Lock position (click-through)",
        function() return db().locked end, function(v) Set("locked", v) end)
    y = Checkbox(p, y, "Show power number",
        function() return db().showText end, function(v) Set("showText", v) end)
    y = Checkbox(p, y, "Hide when idle out of combat (empty rage, full mana/energy)",
        function() return db().hideWhenIdle end, function(v) Set("hideWhenIdle", v) end)
    y = Checkbox(p, y, "Show minimap button",
        function() return db().minimap end,
        function(v) db().minimap = v; ns.UpdateMinimapButton(); ns.RefreshConfig() end)
    y = Slider(p, y - 4, "Overall opacity", "alpha", 0.05, 1, 0.05, Pct)

    -- per-class profiles: copy the layout from another class
    y = Header(p, y - 6, "Profiles")
    local ph = p:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    ph:SetPoint("TOPLEFT", PAD, y)
    ph:SetWidth(WIDTH - 2 * PAD)
    ph:SetJustifyH("LEFT")
    ph:SetText("Each class keeps its own settings. Copy another class's layout and look here"
        .. " (this class keeps its own spells and power choice). Shift-click to confirm.")
    y = y - 30
    local others = ns.OtherProfiles()
    if #others == 0 then
        local none = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        none:SetPoint("TOPLEFT", PAD, y)
        none:SetText("No other class has Spud settings yet.")
        y = y - 18
    else
        local x = PAD
        for _, class in ipairs(others) do
            local label = (LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[class]) or class
            local w = math.max(70, #label * 7 + 16)
            if x + w > WIDTH - PAD then x = PAD; y = y - 26 end
            local btn = FlatButton(p, label, w)
            btn:SetPoint("TOPLEFT", x, y)
            btn:SetScript("OnClick", function()
                if not IsShiftKeyDown() then return ns.Print("shift-click to copy " .. label .. "'s layout.") end
                if ns.CopyProfileFrom(class) then
                    ns.ApplyStyle()
                    ns.Print("copied layout from " .. label .. ".")
                end
            end)
            x = x + w + 6
        end
        y = y - 28
    end
    Done(p, y)

    -- Power ring
    end
    builders.Ring = function()
    local p, y = pages.Ring, -4
    local powerOpts = {}
    for _, k in ipairs({ "auto", "mana", "rage", "energy", "focus", "runic" }) do
        powerOpts[#powerOpts + 1] = { text = ns.POWER_NAMES[k], value = k }
    end
    y = Choice(p, y, "Power (Auto follows forms and stances)", "power", powerOpts)
    y = Choice(p, y, "Number", "powerText", {
        { text = "Auto", value = "auto" }, { text = "Value", value = "value" }, { text = "Percent", value = "percent" },
    })
    y = Slider(p, y, "Size", "size", 40, 400, 1, "%d px")
    y = Choice(p, y, "Thickness", "thickness", {
        { text = "Thin", value = "thin" }, { text = "Medium", value = "medium" }, { text = "Thick", value = "thick" },
    })
    y = Slider(p, y, "Start position", "start", 1, 12, 1, ClockLabel)
    y = Slider(p, y, "Arc", "arc", 90, 360, 10, "%d\194\176")
    y = Choice(p, y, "Direction", "clockwise", {
        { text = "Clockwise", value = true }, { text = "Counter-clockwise", value = false },
    })
    y = Choice(p, y, "Colour", "colorMode", {
        { text = "By power type", value = "power" }, { text = "Custom", value = "custom" },
    })
    y = ColorSwatch(p, y, "Custom colour", "color")
    Done(p, y)

    -- Swing timer
    end
    builders.Swing = function()
    local p, y = pages.Swing, -4
    y = Checkbox(p, y, "Show swing timer ring",
        function() return db().swing end, function(v) Set("swing", v) end)
    y = Slider(p, y - 4, "Gap from power ring", "swingPad", 0, 20, 1, "%d px")
    y = ColorSwatch(p, y, "Swing colour", "swingColor")
    Done(p, y)

    -- Tracked cooldowns: the list
    end
    builders.Spells = function()
    local p, y = pages.Spells, -4
    y = SpellList(p, y)
    Done(p, y)

    -- Tracked cooldowns: layout and look
    end
    builders.Look = function()
    local p, y = pages.Look, -4
    y = Checkbox(p, y, "Show tracked cooldowns",
        function() return db().cdEnabled end, function(v) Set("cdEnabled", v) end)
    y = Choice(p, y - 2, "Layout", "cdLayout", {
        { text = "Arc", value = "arc" }, { text = "Below", value = "below" }, { text = "Above", value = "above" },
        { text = "Left", value = "left" }, { text = "Right", value = "right" },
    })
    y = Slider(p, y, "Arc centre (Arc layout)", "cdAngle", 0, 355, 5, AngleLabel)
    y = Slider(p, y, "Gap from ring", "cdGap", -10, 40, 1, "%d px")
    y = Slider(p, y, "Icon size", "cdSize", 14, 64, 1, "%d px")
    y = Slider(p, y, "Spacing", "cdSpacing", 0, 20, 1, "%d px")
    y = Slider(p, y, "Opacity", "cdAlpha", 0.1, 1, 0.05, Pct)
    y = Choice(p, y, "Shape", "cdShape", {
        { text = "Round", value = "round" }, { text = "Square", value = "square" }, { text = "Diamond", value = "diamond" },
    })
    y = Choice(p, y, "Border", "cdBorder", {
        { text = "None", value = "none" }, { text = "Dark", value = "dark" },
        { text = "Ring", value = "rage" }, { text = "Swing", value = "swing" },
    })
    y = Checkbox(p, y, "Show cooldown numbers",
        function() return db().cdNumbers end, function(v) Set("cdNumbers", v) end)
    y = Checkbox(p, y, "Only show while on cooldown",
        function() return db().cdOnlyActive end, function(v) Set("cdOnlyActive", v) end)
    Done(p, y)

    -- Tracked cooldowns: glow + usability
    end
    builders.Glow = function()
    local p, y = pages.Glow, -4
    y = Header(p, y, "Glow when usable")
    y = Choice(p, y, "Style", "cdGlowStyle", {
        { text = "None", value = "none" }, { text = "Halo", value = "halo" },
        { text = "Outline", value = "outline" }, { text = "Both", value = "both" },
    })
    y = ColorSwatch(p, y, "Glow colour", "cdGlowColor")
    y = Slider(p, y - 4, "Intensity", "cdGlowAlpha", 0.1, 1, 0.05, Pct)
    y = Checkbox(p, y, "Pulse while glowing",
        function() return db().cdGlowPulse end, function(v) Set("cdGlowPulse", v) end)
    y = Checkbox(p, y, "Pop when it becomes usable",
        function() return db().cdGlowPop end, function(v) Set("cdGlowPop", v) end)
    local gh = p:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    gh:SetPoint("TOPLEFT", PAD, y - 2)
    gh:SetText("Pick which spells glow with the dot on the Spells tab.")
    y = y - 22

    y = Header(p, y - 4, "Usability")
    y = Checkbox(p, y, "Greyscale while on cooldown",
        function() return db().cdDesat end, function(v) Set("cdDesat", v) end)
    y = Choice(p, y - 2, "Not enough power", "cdNoRage", {
        { text = "Tint", value = "tint" }, { text = "Fade", value = "fade" }, { text = "Off", value = "off" },
    })
    y = ColorSwatch(p, y, "Not enough power colour", "cdNoRageColor")
    y = Choice(p, y - 2, "Unusable (e.g. Overpower with no dodge)", "cdUnusable", {
        { text = "Dim", value = "dim" }, { text = "Fade", value = "fade" },
        { text = "Hide", value = "hide" }, { text = "Off", value = "off" },
    })
    y = Checkbox(p, y, "Tint when target is out of range",
        function() return db().cdRange end, function(v) Set("cdRange", v) end)
    y = ColorSwatch(p, y, "Out of range colour", "cdRangeColor")
    Done(p, y)

    -- Queue icon
    end
    builders.Queue = function()
    local p, y = pages.Queue, -4
    y = Checkbox(p, y, "Show icon when " .. (ns.QueueLabel or "an on-next-swing attack") .. " is queued",
        function() return db().queueIcon end, function(v) Set("queueIcon", v) end)
    y = Choice(p, y - 2, "Placement", "queueIconPlace", {
        { text = "Around the ring", value = "ring" }, { text = "Centre of the circle", value = "centre" },
    })
    y = Slider(p, y, "Centre: size (of the inner circle)", "queueCentreScale", 0.3, 1, 0.05, Pct)
    y = Slider(p, y, "Centre: opacity", "queueCentreAlpha", 0.05, 1, 0.05, Pct)
    y = Slider(p, y, "Ring: position around the circle", "queueIconAngle", 0, 355, 5, AngleLabel)
    y = Slider(p, y, "Ring: gap from ring", "queueIconGap", -10, 30, 1, "%d px")
    y = Slider(p, y, "Ring: size", "queueIconSize", 12, 64, 1, "%d px")
    y = Slider(p, y, "Ring: opacity", "queueIconAlpha", 0.1, 1, 0.05, Pct)
    y = Choice(p, y, "Shape", "queueIconShape", {
        { text = "Round", value = "round" }, { text = "Square", value = "square" }, { text = "Diamond", value = "diamond" },
    })
    y = Choice(p, y, "Border", "queueIconBorder", {
        { text = "None", value = "none" }, { text = "Dark", value = "dark" },
        { text = "Ring", value = "rage" }, { text = "Swing", value = "swing" },
    })
    y = Checkbox(p, y, "Greyscale",
        function() return db().queueIconGrey end, function(v) Set("queueIconGrey", v) end)
    y = Checkbox(p, y, "Pulse while queued",
        function() return db().queueIconPulse end, function(v) Set("queueIconPulse", v) end)
    local hint = p:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    hint:SetPoint("TOPLEFT", PAD, y - 2)
    hint:SetText("A preview shows while this window is open.")
    Done(p, y - 16)

    -- Fonts
    end
    builders.Fonts = function()
    local p, y = pages.Fonts, -4
    y = FontDropdown(p, y, "Main font", "font", false)
    y = Choice(p, y, "Outline", "fontOutline", {
        { text = "None", value = "none" }, { text = "Outline", value = "outline" }, { text = "Thick", value = "thick" },
    })
    y = Checkbox(p, y, "Drop shadow",
        function() return db().fontShadow end, function(v) Set("fontShadow", v) end)

    y = Header(p, y - 6, "Power number")
    y = FontDropdown(p, y, "Font", "fontRage", true)
    y = Slider(p, y, "Size (0 = scale with the ring)", "rageTextSize", 0, 72, 1,
        function(v) return v == 0 and "auto" or (v .. "") end)
    y = ColorSwatch(p, y, "Colour", "rageTextColor")

    y = Header(p, y - 6, "Unit line text")
    y = FontDropdown(p, y, "Font", "fontUnits", true)
    y = Slider(p, y, "Size", "ufFontSize", 6, 24, 1, "%d")
    y = ColorSwatch(p, y, "Colour", "unitTextColor")

    y = Header(p, y - 6, "Cooldown numbers")
    y = FontDropdown(p, y, "Font", "fontCD", true)
    y = Slider(p, y, "Size (0 = scale with the icon)", "cdTextSize", 0, 40, 1,
        function(v) return v == 0 and "auto" or (v .. "") end)
    y = ColorSwatch(p, y, "Colour", "cdTextColor")

    y = Header(p, y - 6, "Cast bar text")
    y = FontDropdown(p, y, "Font", "fontCast", true)
    y = Slider(p, y, "Size", "cbFontSize", 6, 20, 1, "%d")
    y = ColorSwatch(p, y, "Colour", "castTextColor")

    y = Header(p, y - 6, "Aura text (player and target)")
    y = FontDropdown(p, y, "Font", "fontAuras", true)
    y = ColorSwatch(p, y, "Colour", "auraTextColor")
    Done(p, y)

    -- Unit lines
    end
    builders.Units = function()
    local p, y = pages.Units, -4
    y = Checkbox(p, y, "Show unit lines",
        function() return db().ufEnabled end, function(v) Set("ufEnabled", v) end)
    y = Checkbox(p, y, "Clickable (left: target, right: menu)",
        function() return db().ufClickable end, function(v) Set("ufClickable", v) end)
    y = Checkbox(p, y, "Show unit tooltip on hover",
        function() return db().ufTooltip end, function(v) Set("ufTooltip", v) end)
    y = Choice(p, y - 2, "Orientation", "ufOrient", {
        { text = "Horizontal", value = "horizontal" }, { text = "Vertical", value = "vertical" },
    })
    y = Checkbox(p, y, "Swap sides (player right, target left)",
        function() return db().ufSwap end, function(v) Set("ufSwap", v) end)
    y = Checkbox(p, y, "Fill from the ring outward",
        function() return db().ufFillFromRing end, function(v) Set("ufFillFromRing", v) end)
    y = Checkbox(p, y, "Dark border",
        function() return db().ufBorder end, function(v) Set("ufBorder", v) end)
    y = Slider(p, y - 4, "Length", "ufLength", 30, 400, 1, "%d px")
    y = Slider(p, y, "Thickness", "ufThickness", 1, 30, 1, "%d px")
    y = Slider(p, y, "Gap from ring", "ufGap", 0, 200, 1, "%d px")
    y = Slider(p, y, "Vertical offset", "ufOffset", -200, 200, 1, "%d px")
    y = Slider(p, y, "Background opacity", "ufBgAlpha", 0, 1, 0.05, Pct)

    y = Header(p, y - 4, "Text")
    y = Choice(p, y, "Text position (horizontal lines)", "ufTextPos", {
        { text = "Above", value = "above" }, { text = "Below", value = "below" },
    })
    y = Slider(p, y, "Font size", "ufFontSize", 6, 24, 1, "%d")

    local TEXT_OPTS = {
        { text = "None", value = "none" }, { text = "%", value = "percent" }, { text = "Current", value = "current" },
        { text = "Cur / Max", value = "curmax" }, { text = "Cur + %", value = "both" },
    }

    y = Header(p, y - 4, "Player")
    y = Checkbox(p, y, "Show player line",
        function() return db().ufPlayer end, function(v) Set("ufPlayer", v) end)
    y = Choice(p, y - 2, "Colour", "ufPlayerColorMode", {
        { text = "Class", value = "class" }, { text = "Gradient", value = "gradient" }, { text = "Custom", value = "custom" },
    })
    y = ColorSwatch(p, y, "Custom colour", "ufPlayerColor")
    y = Choice(p, y - 2, "Health text", "ufPlayerText", TEXT_OPTS)
    y = Checkbox(p, y, "Show name",
        function() return db().ufPlayerName end, function(v) Set("ufPlayerName", v) end)
    y = Checkbox(p, y, "Show level",
        function() return db().ufPlayerLevel end, function(v) Set("ufPlayerLevel", v) end)

    y = Header(p, y - 4, "Target")
    y = Checkbox(p, y, "Show target line",
        function() return db().ufTarget end, function(v) Set("ufTarget", v) end)
    y = Choice(p, y - 2, "Colour", "ufTargetColorMode", {
        { text = "Reaction", value = "reaction" }, { text = "Class", value = "class" },
        { text = "Gradient", value = "gradient" }, { text = "Custom", value = "custom" },
    })
    y = ColorSwatch(p, y, "Custom colour", "ufTargetColor")
    y = Choice(p, y - 2, "Health text", "ufTargetText", TEXT_OPTS)
    y = Checkbox(p, y, "Show name",
        function() return db().ufTargetName end, function(v) Set("ufTargetName", v) end)
    y = Checkbox(p, y, "Show level",
        function() return db().ufTargetLevel end, function(v) Set("ufTargetLevel", v) end)

    local REACTION_OPTS = {
        { text = "Reaction", value = "reaction" }, { text = "Class", value = "class" },
        { text = "Gradient", value = "gradient" }, { text = "Custom", value = "custom" },
    }
    y = Header(p, y - 4, "Target of target and focus")
    local mh = p:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    mh:SetPoint("TOPLEFT", PAD, y - 2)
    mh:SetWidth(INNER_W)
    mh:SetJustifyH("LEFT")
    mh:SetText("Smaller lines: target of target by the target line, focus by the player line.")
    y = y - 18
    y = Choice(p, y, "Position", "ufMiniSide", {
        { text = "Above the line", value = "above" }, { text = "Below the line", value = "below" },
    })
    y = Slider(p, y, "Length", "ufMiniLength", 20, 400, 1, "%d px")
    y = Slider(p, y, "Thickness", "ufMiniThickness", 1, 30, 1, "%d px")
    y = Slider(p, y, "Gap", "ufMiniGap", 0, 40, 1, "%d px")

    for _, u in ipairs({ { "ufToT", "Target of target" }, { "ufFocus", "Focus" } }) do
        local k, label = u[1], u[2]
        y = Header(p, y - 4, label)
        y = Checkbox(p, y, "Show " .. label:lower() .. " line",
            function() return db()[k] end, function(v) Set(k, v) end)
        y = Choice(p, y - 2, "Colour", k .. "ColorMode", REACTION_OPTS)
        y = ColorSwatch(p, y, "Custom colour", k .. "Color")
        y = Choice(p, y - 2, "Health text", k .. "Text", TEXT_OPTS)
        y = Checkbox(p, y, "Show name",
            function() return db()[k .. "Name"] end, function(v) Set(k .. "Name", v) end)
        y = Checkbox(p, y, "Show level",
            function() return db()[k .. "Level"] end, function(v) Set(k .. "Level", v) end)
    end

    y = Header(p, y - 6, "Cast bars")
    y = Checkbox(p, y, "Player cast bar",
        function() return db().cbPlayer end, function(v) Set("cbPlayer", v) end)
    y = Checkbox(p, y, "Target cast bar",
        function() return db().cbTarget end, function(v) Set("cbTarget", v) end)
    y = Choice(p, y - 2, "Position", "cbSide", {
        { text = "Below the line", value = "below" }, { text = "Above the line", value = "above" },
    })
    y = Slider(p, y, "Gap from line", "cbGap", 0, 40, 1, "%d px")
    y = Slider(p, y, "Height", "cbHeight", 4, 30, 1, "%d px")
    y = Slider(p, y, "Width (0 = match the line)", "cbWidth", 0, 400, 1,
        function(v) return v == 0 and "match" or (v .. " px") end)
    y = Checkbox(p, y, "Spell icon",
        function() return db().cbIcon end, function(v) Set("cbIcon", v) end)
    y = Checkbox(p, y, "Spell name",
        function() return db().cbName end, function(v) Set("cbName", v) end)
    y = Checkbox(p, y, "Time remaining",
        function() return db().cbTime end, function(v) Set("cbTime", v) end)
    y = ColorSwatch(p, y - 4, "Cast colour", "cbColor")
    y = ColorSwatch(p, y, "Channel colour", "cbChannelColor")
    y = ColorSwatch(p, y, "Can't be interrupted colour", "cbNoIntColor")
    y = ColorSwatch(p, y, "Interrupted / failed colour", "cbFailColor")
    local ch = p:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    ch:SetPoint("TOPLEFT", PAD, y - 2)
    ch:SetText("A preview shows while this window is open.")
    y = y - 18

    Done(p, y)

    -- Auras: player or target, one section each (only the chosen one shows)
    end
    builders.Auras = function()
    local p, y = pages.Auras, -4
    local ah = p:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    ah:SetPoint("TOPLEFT", PAD, y)
    ah:SetWidth(INNER_W)
    ah:SetJustifyH("LEFT")
    ah:SetText("Beside each unit line: buffs sit on a thin divider, debuffs hang under it,"
        .. " and the cast bar sits under the divider. Font and colour are on the Fonts tab.")
    y = y - 30
    y = Choice(p, y, "Editing", "auraEdit", {
        { text = "Player", value = "player" }, { text = "Target", value = "target" },
    })
    local auTop, auH = y, 0
    local auSections = {}
    for _, u in ipairs({ { "player", "auP", "player" }, { "target", "au", "target" } }) do
        local unit, pre, word = u[1], u[2], u[3]
        local s = CreateFrame("Frame", nil, p)
        s:SetPoint("TOPLEFT", 0, auTop)
        s:SetWidth(WIDTH)
        local function key(k) return pre .. k end
        local function Check(sy, label, k)
            return Checkbox(s, sy, label, function() return db()[key(k)] end, function(v) Set(key(k), v) end)
        end
        local sy = 0
        sy = Check(sy, "Show " .. word .. " auras", "Enabled")
        sy = Check(sy, "Buffs", "Buffs")
        sy = Check(sy, "Only buffs I cast", "BuffMine")
        sy = Check(sy, "Debuffs", "Debuffs")
        sy = Check(sy, "Only debuffs I cast", "DebuffMine")
        sy = Slider(s, sy - 4, "Max buffs", key("BuffMax"), 1, 40, 1, "%d")
        sy = Slider(s, sy, "Max debuffs", key("DebuffMax"), 1, 40, 1, "%d")
        sy = Slider(s, sy, "Rows each", key("Rows"), 1, 3, 1, "%d")
        sy = Slider(s, sy, "Icon size", key("Size"), 10, 40, 1, "%d px")
        sy = Slider(s, sy, "Spacing", key("Spacing"), 0, 10, 1, "%d px")
        sy = Slider(s, sy, "Divider gap below the line", key("Gap"), 0, 30, 1, "%d px")
        sy = Check(sy, "Line up with the health and cast bars", "Match")
        sy = Slider(s, sy - 4, "Gap from divider (when not lined up)", key("Pad"), 0, 10, 1, "%d px")
        sy = Slider(s, sy, "Gap after the line", key("ColGap"), 0, 40, 1, "%d px")
        sy = Slider(s, sy, "Aura area width (max)", key("Width"), 40, 400, 1, "%d px")
        sy = ColorSwatch(s, sy, "Divider colour", key("LineColor"))
        sy = Slider(s, sy - 4, "Divider opacity", key("LineAlpha"), 0, 1, 0.05, Pct)
        sy = Check(sy, "Duration swipe", "Swipe")
        sy = Check(sy, "Duration text", "Duration")
        s:SetHeight(-sy)
        auH = math.max(auH, -sy)
        auSections[unit] = s
    end
    table.insert(refreshers, function()
        for unit, s in pairs(auSections) do s:SetShown(db().auraEdit == unit) end
    end)
    y = auTop - auH
    Done(p, y)

    -- Action bars: shared look, then one section per bar (only the chosen one shows)
    end
    builders.Bars = function()
    local p, y = pages.Bars, -4
    local bh = p:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    bh:SetPoint("TOPLEFT", PAD, y)
    bh:SetWidth(INNER_W)
    bh:SetJustifyH("LEFT")
    bh:SetText("Bars can only move or appear/disappear out of combat - changes made in combat apply"
        .. " when it ends. Drag spells on from the spellbook; shift-drag to take them off.")
    y = y - 30
    local barOpts = {}
    local ids = {}
    for n = 1, ns.MAX_ACTION_BARS do
        barOpts[n] = { text = "Bar " .. n, value = n }
        ids[n] = n
    end
    barOpts[#barOpts + 1] = { text = "Stance", value = "S" }
    ids[#ids + 1] = "S"
    y = Choice(p, y, "Editing", "abEdit", barOpts)

    local sectionTop, sectionH = y, 0
    local sections = {}
    for _, n in ipairs(ids) do
        local stance = n == "S"
        local s = CreateFrame("Frame", nil, p)
        s:SetPoint("TOPLEFT", 0, sectionTop)
        s:SetWidth(WIDTH)
        local function key(k) return "ab" .. n .. k end
        local sy = 0
        sy = Checkbox(s, sy, stance and "Show stance / form bar (one button per form you know)" or ("Show bar " .. n),
            function() return db()[key("Enabled")] end, function(v) Set(key("Enabled"), v) end)
        if not stance then
            sy = Choice(s, sy - 2, "Buttons", key("Source"), {
                { text = "Action page", value = "slots" }, { text = "Main bar (follows stance/form)", value = "stance" },
            })
            sy = Slider(s, sy, "Action page (Action page mode)", key("Page"), 1, 10, 1,
                function(v) return ("page %d  (slots %d-%d)"):format(v, (v - 1) * 12 + 1, v * 12) end)
            sy = Slider(s, sy, "Buttons", key("Count"), 1, 12, 1, "%d")
        end
        sy = Slider(s, sy - (stance and 4 or 0), "Buttons per row", key("PerRow"), 1, stance and 10 or 12, 1, "%d")
        sy = Slider(s, sy, "Button size", key("Size"), 14, 64, 1, "%d px")
        sy = Slider(s, sy, "Spacing", key("Spacing"), 0, 20, 1, "%d px")
        sy = Choice(s, sy, "Anchor to", key("Anchor"), {
            { text = "Ring", value = "ring" }, { text = "Player", value = "player" },
            { text = "Target", value = "target" },
            { text = "Screen top", value = "screenTop" }, { text = "Screen bottom", value = "screenBottom" },
        })
        sy = Choice(s, sy, "Side (ring / unit line anchors; screen bars are centred)", key("Side"), {
            { text = "Below", value = "below" }, { text = "Above", value = "above" },
            { text = "Left", value = "left" }, { text = "Right", value = "right" },
        })
        sy = Slider(s, sy, "Gap (from the anchor, or in from the screen edge)", key("Gap"), 0, 200, 1, "%d px")
        sy = Slider(s, sy, "Nudge X", key("X"), -300, 300, 1, "%d px")
        sy = Slider(s, sy, "Nudge Y", key("Y"), -300, 300, 1, "%d px")
        sy = Choice(s, sy, "Show", key("Show"), {
            { text = "Always", value = "always" }, { text = "In combat", value = "combat" },
            { text = "With target", value = "target" }, { text = "Either", value = "either" },
        })
        sy = Slider(s, sy, "Opacity", key("Alpha"), 0.1, 1, 0.05, Pct)
        s:SetHeight(-sy)
        sectionH = math.max(sectionH, -sy)
        sections[n] = s
    end
    table.insert(refreshers, function()
        for n, s in pairs(sections) do s:SetShown(db().abEdit == n) end
    end)
    y = sectionTop - sectionH

    y = Header(p, y - 6, "All bars")
    y = Choice(p, y, "Shape", "abShape", {
        { text = "Square", value = "square" }, { text = "Round", value = "round" }, { text = "Diamond", value = "diamond" },
    })
    y = Checkbox(p, y, "Dark border",
        function() return db().abBorder end, function(v) Set("abBorder", v) end)
    y = Checkbox(p, y, "Show empty slots",
        function() return db().abShowEmpty end, function(v) Set("abShowEmpty", v) end)
    y = Checkbox(p, y, "Show keybinds (of the Blizzard bar that owns the slot)",
        function() return db().abHotkeys end, function(v) Set("abHotkeys", v) end)
    y = Checkbox(p, y, "Show cooldown numbers",
        function() return db().abNumbers end, function(v) Set("abNumbers", v) end)
    y = Checkbox(p, y, "Show global cooldown",
        function() return db().abShowGCD end, function(v) Set("abShowGCD", v) end)
    y = Checkbox(p, y, "Tint when out of range",
        function() return db().abRange end,
        function(v) Set("abRange", v); if ns.UpdateActionRangeTicker then ns.UpdateActionRangeTicker() end end)
    y = Checkbox(p, y, "Tooltips",
        function() return db().abTooltips end, function(v) Set("abTooltips", v) end)
    y = Checkbox(p, y, "Lock buttons (shift-drag to remove spells)",
        function() return db().abLocked end, function(v) Set("abLocked", v) end)
    Done(p, y)
    end

    -- Pages are built the first time their tab is opened (SelectTab), so the
    -- window no longer builds all eleven at once. The viewport is the max height.
    local viewH = VIEW_MAX
    for _, sf in pairs(scrolls) do sf:SetHeight(viewH) end

    SelectTab(ns.configTab or "General")

    local y = PAGE_TOP - viewH
    local reset = FlatButton(panel, "Reset to defaults", 130)
    reset:SetPoint("TOPLEFT", PAD, y - 8)
    reset:SetScript("OnClick", function()
        if IsShiftKeyDown() then
            ns.Reset()
        else
            ns.Print("shift-click Reset to confirm.")
        end
    end)

    local done = FlatButton(panel, "Done", 80)
    done:SetPoint("TOPRIGHT", -PAD, y - 8)
    done:SetScript("OnClick", function() panel:Hide() end)

    panel:SetSize(WIDTH, -(y - 8 - 22 - PAD))
    panel:Hide()
end

function ns.RefreshConfig()
    if not (panel and panel:IsShown()) then return end
    refreshing = true
    for _, fn in ipairs(refreshers) do fn() end
    refreshing = false
end

function ns.ToggleConfig()
    if not ns.db then return end
    if not panel then ns.Measure("options: open window (first time)", BuildPanel) end
    panel:SetShown(not panel:IsShown())
end

-- Addon compartment (the addons dropdown by the minimap, where the client has one)
function Spud_OnAddonCompartmentClick()
    ns.ToggleConfig()
end

----------------------------------------------------------------------
-- Minimap button
----------------------------------------------------------------------
local mmButton

local function PlaceMinimapButton()
    local angle = math.rad(db().minimapAngle)
    local x, y = math.cos(angle), math.sin(angle)
    local w, h = Minimap:GetWidth() / 2 + 6, Minimap:GetHeight() / 2 + 6
    local shape = GetMinimapShape and GetMinimapShape() or "ROUND"
    if shape == "SQUARE" then
        -- push out to the square's edge
        local m = math.max(math.abs(x), math.abs(y))
        x, y = x / m, y / m
    end
    mmButton:ClearAllPoints()
    mmButton:SetPoint("CENTER", Minimap, "CENTER", x * w, y * h)
end

function ns.UpdateMinimapButton()
    if not mmButton then return end
    mmButton:SetShown(db().minimap)
    PlaceMinimapButton()
end

function ns.CreateMinimapButton()
    mmButton = CreateFrame("Button", "SpudMinimapButton", Minimap)
    mmButton:SetSize(31, 31)
    mmButton:SetFrameStrata("MEDIUM")
    mmButton:SetFrameLevel(8)
    mmButton:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    mmButton:RegisterForDrag("LeftButton")
    mmButton:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

    local bg = mmButton:CreateTexture(nil, "BACKGROUND")
    bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    bg:SetSize(20, 20)
    bg:SetPoint("TOPLEFT", 7, -5)

    local icon = mmButton:CreateTexture(nil, "ARTWORK")
    icon:SetTexture(ICON)
    icon:SetSize(19, 19)
    icon:SetPoint("TOPLEFT", 6, -5)
    SetAccent()
    icon:SetVertexColor(LIGHT[1], LIGHT[2], LIGHT[3]) -- arc in a light class colour

    local border = mmButton:CreateTexture(nil, "OVERLAY")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    border:SetSize(53, 53)
    border:SetPoint("TOPLEFT")

    mmButton:SetScript("OnClick", function(_, button)
        if button == "RightButton" then
            Set("locked", not db().locked)
            ns.Print(db().locked and "locked." or "unlocked - drag to move, scroll to resize.")
        else
            ns.ToggleConfig()
        end
    end)

    mmButton:SetScript("OnDragStart", function(self)
        self:SetScript("OnUpdate", function()
            local mx, my = Minimap:GetCenter()
            local cx, cy = GetCursorPosition()
            local scale = Minimap:GetEffectiveScale()
            db().minimapAngle = math.deg(math.atan2(cy / scale - my, cx / scale - mx))
            PlaceMinimapButton()
        end)
    end)
    mmButton:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)

    mmButton:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine("Spud")
        GameTooltip:AddLine("|cffffffffLeft-click|r options", 0.8, 0.8, 0.8)
        GameTooltip:AddLine("|cffffffffRight-click|r lock / unlock ring", 0.8, 0.8, 0.8)
        GameTooltip:AddLine("|cffffffffDrag|r move this button", 0.8, 0.8, 0.8)
        GameTooltip:Show()
    end)
    mmButton:SetScript("OnLeave", function() GameTooltip:Hide() end)

    ns.UpdateMinimapButton()
end
