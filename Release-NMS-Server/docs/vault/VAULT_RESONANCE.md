# Vault Resonance

One buff slot for every vault clicky. Agreed with the owner 2026-11-22.

## Today

Each usable clicky in vault slots 61-80 (and the bags in them) is its own permanent buff
(`zone/nms_vault.cpp`: `ApplyVaultClicky`, `KeepVaultClickyBuff`, re-checked every 60 s by
`NmsVaultKeepClickies`). A full bag of 20 clickies can take 20 of the 42 buff slots.

## Decisions

| Question | Answer |
|---|---|
| Name | **Vault Resonance** |
| Icon | spell icon 11 (blue face, glowing eyes, `spells01.tga`); no new art |
| Stacking | only the strongest applies, the same rules as real buffs |
| Dispel | cannot be dispelled |

## Design

### The buff

- New spell **Vault Resonance** (custom spell id, `new_icon` 11), beneficial, permanent, with
  no effects of its own. It goes in a long buff slot and is never dispellable or clickable off.
  It exists only to show the icon and carry the folded spells.
- It is present while at least one clicky is folded in, and removed when none are.
- Its description lists the folded spells; the Hailstone add-on and `#dyninfo`-style tools can
  read the list from the server.

### What folds in

A vault clicky folds into Vault Resonance when every effect in its spell is a **stat effect**:
one that works entirely through `Mob::ApplySpellsBonuses` and that the client does not need to
see as a buff.

- Folds: HP / mana / endurance max, AC, ATK, stats and heroic stats, resists, haste (all three
  tiers), damage shield, spell/melee crit and similar bonuses, skill mods, regen (see below).
- Stays a separate buff (today's behaviour), because the effect needs a real buff slot:
  - client-side: movement speed, levitate, see invisible, ultravision / infravision, illusions,
    size changes, mounts;
  - tied to one buff instance: runes and spell absorbs (`melee_rune`, `magic_rune`, `dot_rune`),
    hit counters (`numhits`), weapon and defensive procs (`AddProcToWeapon` on apply), spell
    focus effects (`GetFocusEffect` walks the buff slots);
  - anything else not on the stat list. The list is an allow-list, so an unknown effect never
    folds by accident.
- One-shot clickies (not `IsPermanentVaultClicky`) are untouched: they still fire once on zone-in.

**Regen** (`SE_CurrentHP`, `SE_CurrentMana`, `SE_CurrentEndurance` with a positive value) is
applied per tick by `DoBuffTic`, not by bonuses. Vault Resonance's own tick runs the regen part
of each folded spell, so a mana regen clicky still regenerates.

### Bonuses

- `Mob::CalcSpellBonuses` (`zone/bonuses.cpp`) skips the Vault Resonance slot's own (empty)
  spell and instead calls `ApplySpellsBonuses` once per **active** folded spell, at the item's
  caster level, into the same spell bonus struct. Stats therefore count exactly as if each
  spell were its own buff.
- With `Custom:ServerAuthStats` the client DLL shows the server's numbers, so the stats window
  matches.

### Stacking: only the strongest applies

Each folded spell is treated as a virtual worn buff for stacking, using the stock
`Mob::CheckStackConflict` (`zone/spells.cpp`):

1. **Vault against vault.** Folded spells are checked against each other; where two conflict,
   only the one that wins `CheckStackConflict` is active. Two HP clickies of the same type
   therefore give the stronger one, not both.
2. **Real buff landing on the player.** `Mob::AddBuff` also checks the active folded spells:
   - a weaker or equal conflicting buff does not take hold (the normal "did not take hold");
   - a stronger one lands, and the folded spell it beats becomes inactive until that buff
     fades, then comes back on the next recalculation.
3. **Real buff already on the player when the vault refreshes.** The folded spell is inactive
   if an existing buff beats it.

Inactive folded spells are kept in the list, so nothing has to be re-cast when the stronger
buff ends.

### Lifecycle

- Built on zone-in (`NmsVaultOnZoneIn`), after deposit or withdraw (`AfterVaultMutation`), on
  the 60 s keep-alive, and when a real buff fades.
- The class and level gate (`CanUseVaultClicky`) is unchanged: a clicky the character cannot use
  never folds.
- Changeover: the first refresh after the change fades the old separate permanent copies of any
  clicky that now folds (only the vault's permanent copies, as `DropVaultClickyBuff` does today),
  freeing those slots.
- Dispel effects and `BuffFadeBySlot` skip the Vault Resonance slot. Death keeps it (it is
  rebuilt on revive like today's clickies).

### Rule

`Custom:VaultResonance` (bool, default true) turns folding off, falling back to one buff per
clicky. It is the rollback switch; it is not a balance setting.

## Pieces

| Piece | Where |
|---|---|
| Folding, stat allow-list, stacking set | `zone/nms_vault.cpp` (per-character list in the existing locker cache) |
| Bonus hook | `zone/bonuses.cpp` `CalcSpellBonuses` |
| Stacking hook | `zone/spells.cpp` `AddBuff` |
| Regen tick | `zone/spell_effects.cpp` `BuffProcess` / `DoBuffTic` for the Vault Resonance slot |
| Dispel / fade guard | `zone/spell_effects.cpp` |
| Spell row + rule | SQL migration (spell row, `Custom:VaultResonance`) |
| Client | `spells_us.txt` + `dbstr_us.txt` entries for the name and description: Sunday patch |

## Testing

1. Vault with 3 stat clickies (HP, AC, mana regen): one Vault Resonance icon; stats equal the
   sum of the three separate buffs today; mana regen ticks.
2. Two clickies of the same HP type: only the stronger counts.
3. Cleric casts a stronger HP buff: it lands, the vault HP folds out; it fades, the vault HP
   folds back. A weaker one does not take hold.
4. Movement speed / see invisible clicky: stays its own buff.
5. Dispel: Vault Resonance stays.
6. Zone, die, revive, deposit, withdraw: the list rebuilds each time.
7. `Custom:VaultResonance` false: back to one buff per clicky.

## As built (2026-11-22)

- Code: `zone/nms_vault.cpp` (allow-list `IsResonanceStatEffect`, `BuildFolded` in the locker cache,
  `ResonanceActive`, `ResonanceSync`, `NmsVaultResonanceBonuses`, `NmsVaultResonanceBlocks`),
  hooks in `bonuses.cpp` `CalcSpellBonuses` and `spells.cpp` `AddBuff` / `CanBuffStack`.
- Regen needed no tick of its own: positive `SE_CurrentHP` / `SE_CurrentMana` / `SE_CurrentEndurance`
  already work through bonuses in this engine.
- Rules: `Custom:VaultResonance` (true) and `Custom:VaultResonanceSpell` (44690). Folding stays off while
  spell 44690 isn't in the database, so the server build is safe before the client has the spell.
- Going live takes three things together: `utils/scripts/vault/sql/2026_11_22_01_vault_resonance.sql`
  (spell row, no effects, icon 11, permanent, no dispel, no click-off), the client spell
  (`python utils/scripts/rift/client/add_spells.py <spells_us.txt> utils/scripts/vault/vault_spells.json`)
  in a patch, and a restart.
- No in-game list of folded spells yet (the buff has no description of its own).
