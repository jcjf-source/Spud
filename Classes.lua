-- Spud per-class data: default cooldown lists, glowing procs and on-next-swing
-- attacks. Spell IDs only supply a name; the spellbook scan then picks the
-- highest rank the character knows, and spells it doesn't know are skipped,
-- so an ID missing from this client is harmless.

local ADDON, ns = ...

ns.CLASS = {
    -- cds = the Always list; forms[formSpellID] = extra spells in that stance/form
    WARRIOR = {
        cds = { 12294, 23881, 5308, 2687 },
        -- Mortal Strike, Bloodthirst, Execute, Bloodrage
        forms = {
            [2457] = { 7384, 100, 694 },              -- Battle: Overpower, Charge, Mocking Blow
            [71]   = { 6572, 23922, 72, 871, 355 },   -- Defensive: Revenge, Shield Slam, Shield Bash, Shield Wall, Taunt
            [2458] = { 1680, 6552, 18499, 20252, 1719 }, -- Berserker: Whirlwind, Pummel, Berserker Rage, Intercept, Recklessness
        },
        glow = { 7384, 6572, 5308 },
        queue = { 78, 845 },            -- Heroic Strike, Cleave
    },
    ROGUE = {
        cds = { 1766, 1776, 408, 2094, 5277, 1856, 2983, 13750, 13877, 14177, 14251 },
        -- Kick, Gouge, Kidney Shot, Blind, Evasion, Vanish, Sprint,
        -- Adrenaline Rush, Blade Flurry, Cold Blood, Riposte
        glow = { 14251 },
    },
    DRUID = {
        cds = { 22812, 29166 },
        -- Barkskin, Innervate
        forms = {
            [0]    = { 18562, 16689, 17116 },          -- No form: Swiftmend, Nature's Grasp, Nature's Swiftness
            [5487] = { 5211, 16979, 5229, 22842, 16857, 6795 },
            -- Bear: Bash, Feral Charge, Enrage, Frenzied Regeneration, Faerie Fire (Feral), Growl
            [768]  = { 5217, 1850, 16857, 9005 },      -- Cat: Tiger's Fury, Dash, Faerie Fire (Feral), Pounce
        },
        glow = {},
        queue = { 6807 },               -- Maul
    },
    HUNTER = {
        cds = { 19434, 2643, 3044, 3045, 5116, 1495, 19306, 19263, 5384, 1499, 19574 },
        -- Aimed Shot, Multi-Shot, Arcane Shot, Rapid Fire, Concussive Shot,
        -- Mongoose Bite, Counterattack, Deterrence, Feign Death, Freezing Trap, Bestial Wrath
        glow = { 1495, 19306 },
        queue = { 2973 },               -- Raptor Strike
    },
    PALADIN = {
        cds = { 20271, 853, 26573, 20473, 24275, 20925, 20066, 20216, 1022, 642, 633 },
        -- Judgement, Hammer of Justice, Consecration, Holy Shock, Hammer of Wrath,
        -- Holy Shield, Repentance, Divine Favor, Blessing of Protection, Divine Shield, Lay on Hands
        glow = { 24275 },
    },
    SHAMAN = {
        cds = { 8042, 8050, 8056, 17364, 8177, 1535, 16166, 16188, 16190 },
        -- Earth Shock, Flame Shock, Frost Shock, Stormstrike, Grounding Totem,
        -- Fire Nova Totem, Elemental Mastery, Nature's Swiftness, Mana Tide Totem
        glow = {},
    },
    MAGE = {
        cds = { 2139, 2136, 122, 120, 1953, 12043, 12042, 11129, 12472, 11958, 12051 },
        -- Counterspell, Fire Blast, Frost Nova, Cone of Cold, Blink, Presence of Mind,
        -- Arcane Power, Combustion, Cold Snap, Ice Block, Evocation
        swing = false,                  -- casters start with the swing ring off
        glow = {},
    },
    PRIEST = {
        cds = { 8092, 17, 8122, 586, 15487, 14751, 10060, 13908 },
        -- Mind Blast, Power Word: Shield, Psychic Scream, Fade, Silence,
        -- Inner Focus, Power Infusion, Desperate Prayer
        swing = false,
        glow = {},
    },
    WARLOCK = {
        cds = { 17877, 17962, 6789, 5484, 6353, 6229, 18288, 18708 },
        -- Shadowburn, Conflagrate, Death Coil, Howl of Terror, Soul Fire,
        -- Shadow Ward, Amplify Curse, Fel Domination
        swing = false,
        glow = {},
    },
    DEATHKNIGHT = {
        cds = { 47528, 49576, 56815, 50842, 48982, 48792, 48707, 47568, 42650 },
        -- Mind Freeze, Death Grip, Rune Strike, Pestilence, Rune Tap,
        -- Icebound Fortitude, Anti-Magic Shell, Empower Rune Weapon, Army of the Dead
        glow = { 56815 },
        queue = { 56815 },              -- Rune Strike
    },
}

-- Forms that replace one another share a list (keyed by the first one).
ns.FORM_ALIAS = {
    [9634] = 5487, -- Dire Bear Form -> Bear Form
}

function ns.PlayerClass()
    local _, class = UnitClass("player")
    if issecretvalue and issecretvalue(class) then class = nil end
    return class or "WARRIOR"
end

function ns.ClassData(class)
    return ns.CLASS[class or ns.PlayerClass()] or { cds = {}, glow = {} }
end

-- Display names for the power choices.
ns.POWER_NAMES = {
    auto = "Auto", mana = "Mana", rage = "Rage", energy = "Energy",
    focus = "Focus", runic = "Runic Power",
}

-- Flat ring colours per power type (used when the colour mode is "power").
local PTE = Enum and Enum.PowerType or {}
ns.POWER_COLOR = {
    [PTE.Mana or 0]       = { 0.25, 0.52, 1 },
    [PTE.Rage or 1]       = { 0.86, 0.17, 0.17 },
    [PTE.Focus or 2]      = { 1, 0.55, 0.25 },
    [PTE.Energy or 3]     = { 1, 0.84, 0.2 },
    [PTE.RunicPower or 6] = { 0, 0.82, 1 },
}

-- Powers that sit at zero when idle (others sit full when idle).
ns.POWER_EMPTY_IDLE = {
    [PTE.Rage or 1] = true,
    [PTE.RunicPower or 6] = true,
}

-- power key -> Enum.PowerType value
local PT = Enum and Enum.PowerType or {}
ns.POWER_TYPE = {
    mana = PT.Mana or 0, rage = PT.Rage or 1, focus = PT.Focus or 2,
    energy = PT.Energy or 3, runic = PT.RunicPower or 6,
}
