# Stay a While and Misinterpret (Corpus) - ops handoff, 2026-12-17

A 30-quest comedy chain written by the player **Corpus** (Diablo parody names kept on purpose, user decision).
Staged GM-only. Nothing has touched the live box or the live DB. Wymsidale (the reward zone) stays disabled.

- Source: `utils/scripts/saw/` (Corpus's package 0.1.0-dev, plus Voidforged changes below; his notes in `docs/`).
- Release candidate: `utils/scripts/saw/build/release-0.1.0-vf1/` (gitignored; rebuild with the command in "Rebuild").
  Fingerprint `f6c38525c4e1ebe02afea50c6420e6d0bbcdd8cd4d621b4e0825cdc43d852664`.
- Tests: `python tools/check.py --perl perl` passes (179 progress, 189 runtime, 8 package, 113 scripts syntax-checked).
  These are mocked tests: no live server, DB import, pathing or client check has been done.

## What Voidforged changed in the package

| Change | Where |
| --- | --- |
| GM-only gate: contacts answer non-GMs with "This tale is not ready to be told yet." while `min_status` > 0 (now 100). Set `min_status` to 0 at go-live and rebuild. | `runtime/runtime.pl` say(), `config/local.json`, check in `tools/build.py`, test in `tests/runtime.t` |
| Min level 60; minor 65 / 120k HP / 300-900; boss 67 / 1.2M HP / 700-2100; telegraph (mechanic) hit 3500. First guess for 65-cap rift-era gear: tune on the walkthrough. | `config/local.json` |
| Looks: all stock races (no new races, nothing for custom_looks.tsv). Every one is drawn in all five zones by the RoF2 reference client (`rift/client_models.py`), except Minotaur 53 (nro/nektulos only, used only in nro). No cow or sheep model exists in stock RoF2: bovines are Mammoth (528) in commons, Minotaur in nro. Imps 46, Dreadablo Fiend 300, Mephistmoo Soul Devourer 286, Baal Dark Lord 466, Uncrowned King Undead Knight 297, Rift-Touched Herald Shade 373, Wardbreaker Animated Armor 323, retainers Skeleton 60, totems/stones Totem 514, crates/notes Wicker Basket 516, banner/standard 553, rack 534, Infernal Summons Portal 329. Bandits/farmers/etc. stay human. | `config/local.json` npc_overrides |
| 71 placements filled, all marked **needs GM /loc check** (best guesses from the 2026-11-02 content dump: flat spots 100-200 units from every spawn point and patrol grid). | `config/placements.csv` |
| Quest mobs give no rare drop and no Slayer credit. | `Release-NMS-Quests/global/global_npc.pl` (`saw_quest_npc()`, ids 1900100001-1900100999) |
| Id block logged. | `utils/scripts/rift/CUSTOM_REGISTRY.md` |
| Removed `preview/` (generated output). | |

Sites (centre; event controllers on a 70-unit ring, contacts/markers inside it):

| Site | Zone | x, y, z | Holds |
| --- | --- | --- | --- |
| H | freportw | -594, -451, -26.6 | Deckard_Cant only |
| F | ecommons | 4210, 100, -51.5 | farmers, Mara, quartermaster, Hatred event, page thief |
| R | commons | 3081, -390, -50.0 | road clues, bandits, merchant, Wanderer, Infernal Summons, banner |
| S | commons | 1881, 949, -33.6 | altar + 5 stones, trial, Challenge Stone + wards, Ward Stabilizer, rustlers, ash |
| T | nektulos | -573, -2171, -4.9 | Terror event + scouts/noises |
| D | nro | 770, 300, 0.8 | Destruction event, envoy, jailer, waystones |

## Reserved ids (check on the live DB first)

`voidforged/precheck_ids.sql` is read-only: every count must be 0. The Nov 2 dump has nothing at 1900100000+
(max npc_types 1120001300, max titles 4100), and no repo SQL uses the range.

| Table | Ids |
| --- | --- |
| npc_types | 1900100001-1900100111 (block reserved to 1900100999) |
| spawn2, spawngroup, spawnentry | 1900100001-1900100071 |
| titles (id and title_set) | 1900100001-1900100005 |
| new table | `saw_package_receipt` |
| data buckets | `saw:progress:v1`, `saw:wymsidale:access:v1` |

`install.sql` is one transaction that also refuses to overwrite: it aborts on any collision. **Never run it with `--force`.**

## Deploy (ops session only)

1. Back up the content DB. Run `voidforged/precheck_ids.sql`: all zeros.
2. Files, from the RC folder (the package's own installer is a dry run unless `--apply`; it refuses to overwrite a different file):
   `python tools/install_files.py --package build/release-0.1.0-vf1 --server-root <runtime root>`, then `--apply`.
   It writes 111 `quests/global/19001000NN.pl` (one per npc id, 1900100001-1900100111), `quests/saw/runtime.pl`,
   `quests/saw/data.json`, `quests/saw/lib/SAW/Progress.pm`. Or copy those by hand into the runtime's `quests/`.
3. Also deploy `Release-NMS-Quests/global/global_npc.pl` (the exclusion). Do this **before** the SAW NPCs can spawn.
4. `mysql <content db> < build/release-0.1.0-vf1/sql/install.sql` (no `--force`). Check the receipt row's fingerprint matches above.
5. Load: no C++ build. Needs quest reload + titles + new spawn2 rows in five zones. Simplest is to ride a reboot
   (Sunday 12-20). If doing it hot: `#reload quest`, `#reload titles`, and repop/restart freportw, ecommons, commons, nektulos, nro.
6. Things to check on the box, not checkable here:
   - `runtime.pl` is loaded as `require './quests/saw/runtime.pl'`: zone processes must run from the server root (same as other relative quest requires). Check the first zone log after load for a "Can't locate" error.
   - Perl `JSON::PP` present in the zone image (core module, should be).
   - nektulos has `expansion 1` and nro `shard_at_player_count 50` in the Nov 2 dump: make sure the SAW spawns land in the normal (non-instanced) zone.
7. Remove/restore: `sql/remove-world.sql` / `sql/restore-world.sql` (keep players' titles and progress). Rows changed by hand make them abort on purpose: fix placements in `config/placements.csv` and rebuild instead.

Rebuild (after moving any placement or changing balance/gate):
`python tools/configure.py --config config/local.json --placements config/placements.csv`
then `python tools/build.py --config config/local.json --release --out build/release-0.1.0-vfN` (new folder each time).
A changed build has a new fingerprint: if an older one is installed, run its remove-world.sql first.

## GM walkthrough: Act I (needs a GM account, status 100, level 60+)

Also try a non-GM character once: every contact must answer "This tale is not ready to be told yet."
At every NPC: `/loc`, check it stands on the ground, is not in a wall or on a road, and record the real loc in `placements.csv`.

1. **A1.1 Stay a While** - freportw, Deckard_Cant: say `saw_journal` (or click the links). Talk through the manuscript, polearms and Wymsidale lines.
   Then ecommons, Mara_the_Butcher (gets the delivery ledger).
2. **A1.2 Fresh Meat, Old Paper** - ecommons: Farm_cart, Farm_shed, Farm_fence (Wicker Baskets), back to Mara.
3. **A1.3 The Scroll of Inconvenience** - commons (R): Paper_Merchant; Bandit_Supply_Camp event: `saw_join`, then `saw_begin`.
   4 Bandit_Scavengers spawn on a 20-unit ring round the camp: check all spawn on the ground, nothing ordinary gets pulled. Then Wanderers_documents.
4. **A1.4 Witnesses to the Moo** - Caravan_Guard (commons), Farmer_Till and Feed_Seller (ecommons), then Deckard_Cant.
5. **A1.5 Five Stones, One Footnote** - commons (S): Horadric_Altar, then use the stones in order Calf, Pasture, Milk, Pail, Crown (try a wrong order once: it must reset), back to the altar.
6. **A1.6 A Very Bovine Omen** - Disturbed_Seal event: 3 Rustlers, then Rustler_Foreman (boss). Note kill time and damage taken for balance. Read the dispatch at the seal, report to Deckard_Cant.
7. Check the first suffix ", Stayed a While and Listened" is selectable, and still there after a relog.
8. Kill a quest mob and confirm: no Box of Abu Kar roll, no Slayer credit, no XP, no normal loot.
9. Abandon an event mid-fight (walk away > 180 units): it must reset, with no free credit.
10. Report back: real locs, kill times, any Dougs (wrong models), anything clipping.

## Hold the Line effect

None. Nothing in rift code, rift zones or thevoida changes; the Warden and HtL mode are untouched. Only overlap is a name:
Corpus's Act IV event is called "hold_line" (Ward_Stabilizer, Corrupted_Retainers) - it is his own open-world event in commons,
not our Hold the Line mode. Suggestion for both: if players confuse them, rename his event text to "Hold the Ward" at go-live.

## Not done / follow-ups

- **Paragon Echoes** (staged in another session): `NmsParagonEchoOnKill` in `zone/attack.cpp` fires on every client kill, so SAW quest mobs would roll echoes. If that matters, the paragon session should skip npc ids 1900100001-1900100999 (or `skip_global_loot` NPCs).
- Placements and balance are unreviewed guesses (the build flags say "reviewed" only so the builder makes an RC; the GM gate covers it).
- Go-live: set `min_status` 0, rebuild, swap files + remove-world/install (new fingerprint), patch notes credit **Corpus**.
- Wymsidale: disabled; needs a real zone id + entry guard before it can open (see `docs/INSTALL.md`).
