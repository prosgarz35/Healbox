<p align="center">
  <picture>
    <source type="image/svg+xml" srcset="logo.svg">
    <img src="logo.png" alt="Healbox logo" width="128" height="128">
  </picture>
</p>

# Healbox

Lightweight, single-file 5-player party healing addon for **World of Warcraft 3.3.5a (`30300`)**.

## Features

- **5-player party frames** (`SecureGroupHeaderTemplate`) with solo, party, and pre-allocated combat-safe unit buttons (`startingIndex = -4`).
- **Auto-refresh** on roster changes, zone changes, and login (`PARTY_MEMBERS_CHANGED`, `RAID_ROSTER_UPDATE`, `PLAYER_ENTERING_WORLD`, `ZONE_CHANGED_NEW_AREA`, deferred safely during combat until `PLAYER_REGEN_ENABLED`).
- **Click-to-target** on unit health bars (`type1 = "target"`), **dungeon role icons** (Shield / Healer Cross / Sword via `UnitGroupRolesAssigned` + `MAINTANK` fallback, updated on `PLAYER_ROLES_ASSIGNED`), and **raid target icons** (`14×14`, centered, updates on `RAID_TARGET_UPDATE`).
- **Health & power bars** with color thresholds (green / yellow / red), percentage display, `Dead` / `Offline` states (`UNIT_CONNECTION`), and `UNIT_NAME_UPDATE` support.
- **Incoming heal prediction** via bundled `LibHealComm-4.0`:
  - Shows active direct & channeled casts with no time cutoff (`CASTED_HEALS`).
  - Shows HoT and bomb heals within a 4-second window (`HOT_HEALS + BOMB_HEALS`).
  - Applies healing-received modifiers (`GetHealModifier`) for Mortal Strike, Wound Poison, Guardian Spirit, etc.
  - Handles `HealStarted`, `HealUpdated`, `HealDelayed`, `HealStopped`, `ModifierChanged`, and `GUIDDisappeared`.
- **Up to 15 drag-and-drop spell & macro buttons** per party member:
  - Supports spells and macros (saved by name with `GetMacroIndexByName` lookup so re-sorting macros does not break buttons; safe tooltip fallback for deleted macros; in 3.3.5a macros must specify their own target, e.g. `[@mouseover]`, and indicators rely on `GetMacroSpell`).
  - Inline macro tooltip icons (`|T...|t`), main spell link, target name, and live range indicator.
  - Cooldown spirals (`CooldownFrameTemplate`), button highlight/pushed textures, and cached range/mana/usability vertex coloring.
  - Hold **Shift** to drag off or swap an existing spell/macro back onto your cursor.
- **Curable debuff highlighting** on both the party bar border and the matching dispel button (Curse, Disease, Magic, Poison).
- **Player buff tracking**: up to 4 active buffs cast by you that match assigned spells, with stack count and reverse cooldown spirals.
- **Per-character settings** (`SavedVariablesPerCharacter: HealboxDB`): button count (`1–15`), frame scale (`0.5–2.0`), predicted heal toggle, role icon toggle, and saved anchor position.
- **Low overhead**: flat spell caches, cached `SetVertexColor` state, `OnUpdate` timer (0.15s) sleeps automatically when no unit frames are visible.

## Install

Copy `Healbox` into `Interface\AddOns\`.

## Usage

- **Move frame**: drag the `Party` header bar (outside combat).
- **Assign spells / macros**: drag from your Spellbook or Macro UI onto any slot button (outside combat).
- **Swap / remove**: hold **Shift** while dropping a new spell or dragging a slot out.
- **Settings**: `/healbox`, `/hb`, or **Esc → Interface → AddOns → Healbox**.

## Known Limitations (WotLK 3.3.5a)

- **Macros & targets**: `SecureActionButtonTemplate` (`type1 = "macro"`) does not inject the party frame's unit into macro text; macros must specify their own target (e.g. `[@mouseover]`), while tooltips and range checks always evaluate against the frame's unit.
- **Macro indicators**: usability, range, cooldown, buff, and dispel indicators rely on `GetMacroSpell` and the first `/cast` line (no custom condition/`/castsequence` parser).
- **Macro names**: 3.3.5a has no stable macro GUID; macros are saved by name (re-drag if renamed; missing macros show `?`).
- **Frame clamping**: `SetClampedToScreen` clamps the `Party` drag handle (`120×16`); wide button rows (up to 15 buttons / scale `2.0`) can extend past the screen edge if dragged right against it.
- **Combat lockdown**: changes to `ButtonCount` and `Scale` apply to protected frames once combat ends (`PLAYER_REGEN_ENABLED`).
- **Heal prediction**: `LibHealComm-4.0` always shows your own casts/HoTs; incoming casts from other healers require them to also have `LibHealComm-4.0`.
- **Role icons**: relies on Dungeon Finder roles (`UnitGroupRolesAssigned`); in manual walk-in groups formed without Dungeon Finder, WotLK 3.3.5a only exposes an explicitly promoted `Main Tank`.

## Bundled Libraries

- `LibStub` (r2)
- `CallbackHandler-1.0` (r6)
- `LibHealComm-4.0` (r66) with `ChatThrottleLib` (v21)

## License

MIT © [prosgarz35](LICENSE) — attribution required. Bundled libraries keep their own licenses.
