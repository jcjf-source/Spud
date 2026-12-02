-- Spud fonts: one place that resolves font names to files and styles text.
-- Uses LibSharedMedia when another addon provides it,
-- so every font registered there shows up; the built-in fonts always work.

local ADDON, ns = ...

local DEFAULT = "Default" -- the client's standard font
local BUILTIN = {
    ["Friz Quadrata"] = "Fonts\\FRIZQT__.TTF",
    ["Arial Narrow"]  = "Fonts\\ARIALN.TTF",
    ["Skurri"]        = "Fonts\\skurri.ttf",
    ["Morpheus"]      = "Fonts\\MORPHEUS.ttf",
}

local function LSM()
    return LibStub and LibStub("LibSharedMedia-3.0", true)
end

-- Sorted list of selectable font names (Default first).
function ns.FontList()
    local seen, list = {}, {}
    local lsm = LSM()
    if lsm then
        for _, name in ipairs(lsm:List("font")) do
            if not seen[name] then seen[name] = true; list[#list + 1] = name end
        end
    end
    for name in pairs(BUILTIN) do
        if not seen[name] then seen[name] = true; list[#list + 1] = name end
    end
    table.sort(list, function(a, b) return a:lower() < b:lower() end)
    table.insert(list, 1, DEFAULT)
    return list
end

function ns.FontPath(name)
    if not name or name == "" or name == DEFAULT then return STANDARD_TEXT_FONT end
    local lsm = LSM()
    local path = lsm and lsm:Fetch("font", name, true)
    return path or BUILTIN[name] or STANDARD_TEXT_FONT
end

local OUTLINE = { none = "", outline = "OUTLINE", thick = "THICKOUTLINE" }

-- element: "Rage" | "Units" | "CD" -> per-element face override, else the main font.
function ns.ApplyFont(fs, element, size, color)
    local db = ns.db
    local face = db["font" .. element]
    if not face or face == "" then face = db.font end
    local flags = OUTLINE[db.fontOutline] or "OUTLINE"
    size = math.max(6, math.floor(size + 0.5))
    -- every restyle re-applies fonts to every string: skip it when nothing changed
    local key = face .. "|" .. size .. "|" .. flags .. "|" .. (db.fontShadow and "s" or "")
    if fs.spudFontKey ~= key then
        if not fs:SetFont(ns.FontPath(face), size, flags) then
            fs:SetFont(STANDARD_TEXT_FONT, size, flags) -- missing file: fall back
        end
        if db.fontShadow then
            fs:SetShadowColor(0, 0, 0, 1)
            fs:SetShadowOffset(1, -1)
        else
            fs:SetShadowOffset(0, 0)
        end
        fs.spudFontKey = key
    end
    if color then fs:SetTextColor(color[1], color[2], color[3]) end
end
