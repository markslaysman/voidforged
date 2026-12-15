# Seb: reverse camp-hold in Sebilis

Concept by TaurusEQ (credit at go-live). A party starts a siege from the Herald of Sebilis in The Void and is sent into a
private, fully populated copy of Sebilis (instance version 61). A Battlefield flag appears at a random classic camp; the
party fights there, clears the camp, holds it through 3 waves, and the flag moves to a camp not used yet. After 4 camps
Trakanon wakes in his lair. Kill him within 50 minutes of arriving. Zone mobs and Sebilis froglok raiders are plain
Sebilis mobs rescaled to level 75; Trakanon is scaled as a level 75 raid boss and has his raid
portal mechanics (one random: energy waves, adds at 50%, or hate wipes; leash; enrage 5 min after the pull), no affixes. No rift tiers, no affixes. Lua and SQL only: no C++, no client files.

## Files

| Here | Live location |
|---|---|
| `lua_modules/seb_config.lua` (every number: camps, waves, timer, level, rewards) | `lua_modules/` |
| `lua_modules/seb_core.lua` (run state, camps, capture, waves, Trakanon, end) | `lua_modules/` |
| `quests/sebilis/1210101.lua` controller, `1210102.lua` flag, `1210103.lua` Way Home portal, `1210110-1210114.lua` raiders, `1210120.lua` Trakanon | `quests/sebilis/` |
| `quests/thevoida/1210100.lua` (the Herald: begin, return, how it works, records) | `quests/thevoida/` |
| `sql/2026_12_10_01_seb_siege.sql` (npc types, zone row, spawns + doors copied to v61; rerunnable) | apply once |
| `patches/global_player.pl.patch` (no progression bounce, rift spell-hit cap inside the siege) | `quests/global/global_player.pl` |

## Install

1. Back up the database.
2. Apply the SQL. The last statement prints a check: 9 npcs, 1 zone row, spawns_v61 = Sebilis's own spawns + 1, 1 herald.
3. Apply the patch to `global_player.pl`.
4. Copy `lua_modules/` and `quests/` into the live runtime folder.
5. Restart the server (the zone row is read at world start).
6. The Herald of Events (the Void event hub; Seb is its first event) stands at 214.28, -72.35, -59.19 in The Void, beside Hold the Line's Warden. Move it in the SQL's spawn2 row
   and `hub` in the config if you want it elsewhere.

Tuning afterwards is config only: edit `seb_config.lua`, then `#reload quest`.

## IDs and buckets

- npc_types 1210100-1210199 (1210100 Herald, 1210101 controller, 1210102 flag, 1210103 Way Home portal, 1210110-1210114 raiders, 1210120 Trakanon).
  spawngroups 1210100-1210101. Zone row sebilis version 61 (rifts 1, raid portal 50).
- Buckets: `seb_run_<inst>` (players|leader), `seb_state_<inst>` (progress, resumes after a reload), `seb_active_<char>`,
  `seb_best_<solo|group|raid>` (fastest clear: seconds|names).

## Rules

- Capture: a living player within 40 of the flag and no zone mob within 70, for 3 s.
- Hold: 3 waves of 4 + 1 per player raiders (cap 20), 6 s between waves.
- Nobody alive within 100 of the flag for 30 s: that camp's waves reset (the run goes on). Only the clock ends a run.
- The zone's own Trakanon never spawns inside. Nothing in Seb drops loot: zone mobs, raiders and Trakanon have their items and coin cleared on spawn.
- Chronal Marks to every player inside: 200 per camp taken, 200 for Trakanon + 500 for killing him in time (full clear
  1500), + 100 for every full 5 minutes left on the clock. Fastest clears per bracket
  are kept and a clear is announced server-wide. When the run ends a Way Home portal opens (Trakanon's lair, else the last camp, else the zone-in): hail -> [return]. Anyone left is sent to The Void 180 s after the end.

## Closing a run

- Herald `[abandon]` (shown while your siege is open): the run's leader ends it. No rewards; anyone inside is sent to The Void; the instance shuts in `close_seconds` (30).
- GM (status `gm_status`, 100) says to the Herald: `seb runs` lists open runs, `seb close <inst>` or `seb close all` ends them the same way.
- Buckets: `seb_run_<inst>` is now `players|leader_char_id`; `seb_runs` lists open run instances; `seb_close_<inst>` tells the controller to end the run.
