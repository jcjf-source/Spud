# Spud

Spud is a World of Warcraft addon that puts your power, cooldowns, health, casts, auras and action bars around one flat ring you can place anywhere on screen.

## Features

- **Power ring:** shows mana, rage, energy, focus or runic power, and follows your stance or form automatically. Size, thickness, arc, colour and fill direction are adjustable.
- **Swing timer:** a thin main-hand swing ring around the outside, with an optional icon when an on-next-swing attack (such as Heroic Strike or Maul) is queued.
- **Cooldown tracker:** icons arranged along the ring or beside it, with class defaults, per-form lists, optional per-spec lists and glows for chosen spells.
- **Unit lines:** slim, clickable player and target health bars on either side of the ring, with smaller target-of-target and focus lines beside them.
- **Cast bars:** player and target cast bars beside the unit lines.
- **Auras:** player and target buffs and debuffs, with filters for your own.
- **Action bars:** optional bars, including a stance/form bar, with keybind support.
- **Fonts:** four built-in game fonts plus the client default, and any fonts other addons provide through LibSharedMedia.

Settings are saved per class.

## Installation

1. On GitHub, choose **Code > Download ZIP** and extract it.
2. Rename the extracted folder from `Spud-main` to `Spud`.
3. Move it into your client's `Interface/AddOns` folder, so that `Interface/AddOns/Spud/Spud.toc` exists.
4. Restart the game, or type `/reload` if it was already installed.

Spud has no required dependencies. EllesmereUI and LibSharedMedia-3.0 are optional, and only add more fonts.

The supported interface versions are listed in [Spud.toc](Spud.toc).

## Getting started

Type `/spud` to open the options window. Type `/spud unlock` to drag the ring into place (scroll over it to resize), then `/spud lock` when you're done.

## Commands

| Command | Action |
| --- | --- |
| `/spud` | Open the options window |
| `/spud lock` / `/spud unlock` | Lock the ring, or unlock it to drag |
| `/spud size <40-400>` | Ring diameter |
| `/spud thickness thin\|medium\|thick` | Ring thickness |
| `/spud start <1-12>` | Clock position the fill starts from |
| `/spud arc <90-360>` | Degrees of the circle the ring covers |
| `/spud direction` | Flip the fill direction |
| `/spud power auto\|mana\|rage\|energy\|focus\|runic` | Which power the ring shows |
| `/spud color <r> <g> <b>` | Ring colour (0-1 or 0-255) |
| `/spud alpha <0-1>` | Opacity |
| `/spud text` | Toggle the power number |
| `/spud hide` | Toggle hiding when idle out of combat |
| `/spud swing` | Toggle the swing timer ring |
| `/spud swingpad <0-20>` | Gap between the swing and power rings |
| `/spud swingcolor <r> <g> <b>` | Swing ring colour |
| `/spud queue` | Toggle the queued-attack icon |
| `/spud minimap` | Toggle the minimap button |
| `/spud keybind` | Bind keys to Spud's action bar buttons |
| `/spud perf` | Show Spud's CPU use |
| `/spud reset` | Restore all defaults and position |

## License

[MIT](LICENSE)
