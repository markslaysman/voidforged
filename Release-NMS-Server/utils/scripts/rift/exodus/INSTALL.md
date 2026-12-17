# Exodus: install and hand-off guide

> **VF changes (2026-12-16), read first.** On Voidforged, Exodus has **no NPC of its own**: the **Herald of Events**
> (npc 1210100, The Void, installed with Seb siege) is the hub for every event. Where this guide says "Shade of the
> Seal" or "Keeper", read "Herald of Events".
> - The Shade's script became `lua_modules/exodus_hub.lua`. The Herald's script
>   (`seb_siege/quests/thevoida/1210100.lua`) loads it with `pcall(require, "exodus_hub")`, so without the Exodus
>   files the Herald runs Seb alone. Its hail menu lists each event open to the player: [Siege of Sebilis] (Seb's
>   `min_status`) and [Exodus] (`exo_mode`). Exodus links are "exodus preview / launch normal / launch heroic /
>   records / return / retire"; GM commands `exo open | gm | test | status`, `exo gm help`, `exo gm stats` are said
>   to the Herald. Any hail pays a pending Exodus claim.
> - The SQL no longer creates npc 1210200 or its Void spawn (19 npc types now). `cfg.npc.hub` = 1210100.
> - Exodus answers in tells (VF Void NPC rule). The Herald's own hail line stays /say.
> - Deploy together: `lua_modules/exodus_*.lua` (incl. exodus_hub), `quests/karnor/v62/`, the new Herald script;
>   then repop the Herald once (it sets Exodus's claim-greeting box on spawn). `deploy_exodus.sh` is the author's dev
>   machine only; on VF the ops session installs.
> - Fixed: the hub's "Your best" always said none (the record has four fields, was read as two).
> - Tests: `test/run.py` also puts `../seb_siege/lua_modules` on the path, and the mock loads the real Herald script.

> Naming: the hub NPC is called **Shade of the Seal** in game (the four-headed dragon model, race 304, size 9). These notes use that name; the code calls the role "the Keeper" (`keeper_greet_radius`, `exo gm visit keeper`, the npc_types id 1210200 is the same NPC).

## Start here

**What it is.** Exodus ("Escape from Karnor's Castle") is a scripted raid event for 6-72 players in a private
instance of Karnor's Castle. The Shade of the Seal, an NPC in The Void, launches it. The raid fights from Venril's chamber through six
stages (captains, lock, towers, winch, gate, exit) against one 40-minute clock. Enemy health is sized from the raid's
own measured damage, and pay (Chronal Marks) is banked at checkpoints and settled at the end, with a rating, records
and two titles. It is Lua quest scripts, one SQL file and data buckets: no C++ or client changes.

**Files.** Everything lives in `utils/scripts/exodus/` (`$EXO`): `lua_modules/exodus_*.lua` (the engine of the event),
`quests/thevoida/1210200.lua` (the Shade of the Seal), `quests/karnor/v62/*.lua` (thin per-NPC and player scripts), `sql/` (install
and undo), `deploy_exodus.sh` (dev-machine helper), `test/` (offline harness, not installed) and four documents:
this file, `GM-TESTING.md` (commands and the live test plan), `CONFIG-GUIDE.md` (every knob) and `SPEC.md` (the full
design and engine facts). Section 2 has the file-by-file table.

**Install** (section 3): back up the database; apply `sql/2026_12_14_01_exodus.sql` (one transaction; its last SELECT
shows the expected counts); copy `lua_modules/` and `quests/` into the server's runtime folder; restart the server.
Check the ranges listed in section 3 are free first: install and undo delete by range.

**Undo** (section 4): say `exo gm` at the Shade of the Seal, let runs end (or `exo gm reset`), apply
`sql/2026_12_14_01_exodus_undo.sql`, remove the Lua files, restart. Decide what to do with unpaid `exo_claim_*` first.

**Start GM-only** (section 5): an unset `exo_mode` bucket already means GM only. A GM launches; the GM's group or raid
comes along. Say `exo open` at the Shade of the Seal only after the checklist below; `exo gm` closes it again.

**First-trial checklist**
- [ ] Repop the Shade of the Seal once after install (its greeting box is set when it spawns).
- [ ] As a lone GM, run the smoke test (section 7). No Lua errors in the server log or GM chat.
- [ ] GM-led small group: GM-TESTING.md sessions 1 and 2.
- [ ] GM-led full raid with `exo gm pay on` (GM-TESTING.md session 3). Read the report bucket. Confirm everyone who
      escaped is paid the same, including anyone who left early (claim at the Shade of the Seal, once).
- [ ] Set `sample.reference_dps_per_char` for that size bracket from the run's `ref_suggest=` (section 8). Until it is
      set, runs of that bracket bank nothing without `exo gm pay on`.
- [ ] Prop and vantage sign-off (GM-TESTING.md).
- [ ] Watch the items in section 11 on every trial; write down what you see.
- [ ] Only then `exo open`, with `text.hints = "vague"` and `pay.heroic_enabled` as wanted.

---

For the server developer who has not seen Exodus before. Everything here is taken from the files in this folder
(`SPEC.md`, `GM-TESTING.md`, `test/README.md`, `deploy_exodus.sh`, `sql/`, `lua_modules/`, `quests/`). Where a thing is
not in those files, this guide says "not specified". Tuning numbers are in `CONFIG-GUIDE.md`.

## 1. What Exodus is

1. "Exodus: Escape from Karnor's Castle" is a scripted raid event for 6-72 players (open mode) in a private instance of
   Karnor's Castle (zone id 102, instance version 62).
2. The Shade of the Seal, an NPC in The Void, (zone id 459) launches the raid's instance. The raid fights from Venril Sathir's chamber to
   the Way Out against one 40-minute clock (`run_seconds` 2400) that starts when the leader touches the seal.
3. Enemy health is sized from the raid's own measured damage (Captain Veyr's 20 s sample, then a ratchet), and every hit
   on a member is a fixed share of that member's own max HP (see SPEC "Scale").
4. Venril Sathir (an invulnerable prop NPC) watches every stage and hunts any route section the raid is too slow to leave.
5. Pay is Chronal Marks (alternate currency id 4), banked at checkpoints, with rating, records and two titles.
   It is built only from Lua quest scripts, one SQL file and data buckets.

## 2. File inventory

Source root: `utils/scripts/exodus/` (called `$EXO`). `deploy_exodus.sh` copies `$EXO/lua_modules/` and `$EXO/quests/`
into the server's runtime folder (`~/Games/VoidforgedLocal/runtime/` on the dev machine), keeping the relative paths. On
another server, copy the same relative paths into that server's `lua_modules/` and `quests/` folders.

| File in `$EXO` | Copy to (relative to the server's runtime/quest root) | Purpose |
|---|---|---|
| `lua_modules/exodus_config.lua` | `lua_modules/exodus_config.lua` | Every number and coordinate (see CONFIG-GUIDE.md) |
| `lua_modules/exodus_core.lua` | `lua_modules/exodus_core.lua` | Run state, 1 s tick, roster, persistence, deaths/rescues, finish/fail, GM commands |
| `lua_modules/exodus_director.lua` | `lua_modules/exodus_director.lua` | Alarm, heralds, reinforcements, Venril, scripted specials |
| `lua_modules/exodus_stages.lua` | `lua_modules/exodus_stages.lua` | Stage objectives: captains, lock, towers, winch, gate, exit |
| `lua_modules/exodus_scale.lua` | `lua_modules/exodus_scale.lua` | Veyr's damage sample, ratchet, guaranteed damage to members |
| `lua_modules/exodus_pay.lua` | `lua_modules/exodus_pay.lua` | Equivalent tier, banking, settlement, claims, records, titles |
| `lua_modules/exodus_riddle.lua` | `lua_modules/exodus_riddle.lua` | Oath riddle and Heroic bell generators (pure) |
| `lua_modules/exodus_report.lua` | `lua_modules/exodus_report.lua` | Run log and the daily scoreboard |
| `lua_modules/exodus_text.lua` | `lua_modules/exodus_text.lua` | Every player-facing mechanic line (vague and explicit) and `GM_HELP` |
| `quests/thevoida/1210200.lua` | `quests/thevoida/1210200.lua` | Shade of the Seal (hub): mode switch, preview, launch, return, retire, records, claim |
| `quests/karnor/v62/player.lua` | `quests/karnor/v62/player.lua` | Player events for the instance only (versioned folder) |
| `quests/karnor/v62/1210201.lua` | `quests/karnor/v62/1210201.lua` | Controller (invisible, ticks the run once a second) |
| `quests/karnor/v62/1210202.lua` ... `1210207.lua` | same path | Props: seal, oath post, standard, the Gate Pikes (winch), the Warding Ring (lever), the Way Out (exit portal) |
| `quests/karnor/v62/1210210.lua`, `1210211.lua` | same path | Captain Veyr, Captain Orra |
| `quests/karnor/v62/1210212.lua` ... `1210219.lua` | same path | Ashen Sentry, Jailer Vor, Ash Cantor, Signal Herald, Hollow Patrol, Huntmaster Iven, Oathguard, Wake Hound |
| `quests/karnor/v62/1210220.lua`, `1210221.lua` | same path | Marshal Thane, Venril Sathir |
| `sql/2026_12_14_01_exodus.sql` | not copied; applied to the database | Install SQL |
| `sql/2026_12_14_01_exodus_undo.sql` | not copied; applied to the database | Undo SQL |
| `deploy_exodus.sh` | not copied | Dev helper (see section 3) |
| `SPEC.md`, `GM-TESTING.md`, `CONFIG-GUIDE.md`, `INSTALL.md` | not copied | Documentation |
| `test/` (`run.py`, `mock_eq.lua`, `scenarios.lua`, `test_*.lua`, `README.md`) | not copied | Offline harness; not part of the install |

The 20 files under `quests/karnor/v62/` (player.lua, the controller, 6 props, 11 fighters and Venril) are thin: each
forwards its events to `exodus_core`. One exists for every event NPC type the SQL creates except the Shade of the Seal (1210200),
whose script is `quests/thevoida/1210200.lua`.

`deploy_exodus.sh` is specific to the dev machine: it uses `rsync -a` (no `--delete`, so a file removed from `$EXO` is not
removed from the runtime), and for SQL it runs `docker compose exec -T db sh -c 'mariadb -uroot -p"$MARIADB_ROOT_PASSWORD" peq'`
from `src/Release-NMS-Server/docker` (compose service `db`, database `peq`). On another server, do the equivalent by hand.

## 3. Install steps

Prerequisites the SQL reads (it copies from them; it does not create them): npc_types 1200000 (rift controller),
1200020 (rift archetype) and 1200050 (Chronal Artificer); npc_faction 829; the `karnor` version 0 rows of `zone`,
`doors` (26 expected) and `zone_points` (2 expected). Alternate currency 4 ("Chronal Marks" in the config) must exist: the
SQL does not create it and nothing in these files checks it.
The pre-existing zone `thevoida` (id 459) must exist: the Shade of the Seal spawns there.

1. Take your normal database backup first (not covered by these scripts).
2. SQL. Either `sh deploy_exodus.sh --sql` (dev machine: copies the Lua and applies the SQL), or run
   `sql/2026_12_14_01_exodus.sql` against the game database by hand. It runs in one transaction and ends with a
   SELECT that should show: `npc_types_19=19`, `zone_row_1=1`, `doors_26=26`, `zone_points_2=2`, `hub_spawn_1=1`,
   `controller_spawn_1=1`, `titles_2=2` (the column names carry the expected numbers). The SQL is safe to re-run: it deletes
   its own rows first.
3. Lua. `sh deploy_exodus.sh` (Lua only) or copy `lua_modules/` and `quests/` as in section 2.
4. Restart or reload.
   - The SQL header says: restart the server after applying it (zone rows load at world start).
   - `deploy_exodus.sh` and GM-TESTING.md say only `#reload quest` after a Lua deploy. For a Lua-only update that is
     what is specified. For the first install, do both (restart after the SQL, `#reload quest` after later Lua changes).
     (GM-TESTING.md step 1 does not mention the restart; the SQL header does.)
5. Check: in The Void a "Shade of the Seal" NPC stands at x 215.2, y -76.6, z -61.28. As a GM, say `exo status` to it.
   Expected: "Exodus is GM ONLY ..." (an unset `exo_mode` means GM only).

### What the SQL adds (ids and rows)

| Table | Rows added |
|---|---|
| `npc_types` | 20 rows: 1210200 Shade_of_the_Seal, 1210201 Exodus_Controller, 1210202-1210207 props (Seal_of_Sathir, an_oath_post, a_watch_standard, the_Gate_Pikes, the_Warding_Ring, the_Way_Out: race 329 size 12 like the rift's Rift_Portal), 1210210 Captain_Veyr, 1210211 Captain_Orra, 1210212-1210219 (sentry, Vor, cantor, herald, patrol, Iven, Oathguard, hound), 1210220 Marshal_Thane, 1210221 Venril_Sathir |
| `npc_faction` | 1 row: id 12102 `Exodus_Garrison` (copy of faction 829's primary faction; no `npc_faction_entries`, so kills change no faction) |
| `zone` | 1 row: `karnor` version 62, id = MAX(id)+1 at install time, no flag/level/status requirement |
| `doors` | 26 rows: copies of `karnor` version 0 doors with `version` 62, `keyitem` 0, `lockpick` 0 |
| `zone_points` | 2 rows: copies of `karnor` version 0 with `version` 62 |
| `spawngroup` / `spawnentry` | ids 1210200 (`exodus_keeper`) and 1210201 (`exodus_controller`), chance 100 |
| `spawn2` | Shade of the Seal in `thevoida` version 0 at 215.2, -76.6, -61.28, h 292.75, respawn 30 s; controller in `karnor` version 62 at -739, -111, 12.6, respawn 86400 s |
| `titles` | 2 rows: title sets 300206 "the Escapee" (any clear) and 300207 "the Unseen" (Heroic Gold) |

Reserved ranges: npc_types and spawngroups 1210200-1210299, npc_faction 12102, title sets 300206-300299, `karnor`
instance version 62. Lua-side keys: bucket prefix `exo_` (section 6).

### Existing rows the SQL touches (verified from the SQL file)

- It only INSERTs new rows into existing tables; it never UPDATEs a pre-existing row. The "templates" above are read
  (copied through temporary tables), not changed.
- Install and undo both DELETE by range, so any row that already sits in these ranges is removed, whether or not Exodus
  made it: `spawn2/spawnentry` by `spawngroupID` 1210200-1210299, `spawngroup` and `npc_types` id 1210200-1210299, all
  `zone`/`doors`/`zone_points` rows of `karnor` version 62, `titles` with `title_set` 300206-300299, and
  `npc_faction` 12102 with its `npc_faction_entries`. Check those ranges are free on your server first.
- The install and the undo also delete saved zone-state rows (`zone_state_spawns`) for Exodus's own spawn groups
  and NPCs only (ids 1210200-1210299, any zone). Without that, a saved state could bring back a second Shade of the Seal at
  an old spot. The rest of The Void's saved state is left alone.

## 4. Undo

1. Close new launches: at the Shade of the Seal say `exo gm` (GM only), and let running runs end or run `exo gm reset` in each
   instance (it despawns everything and sends members to the hub).
2. Database: `sh deploy_exodus.sh --undo`, or run `sql/2026_12_14_01_exodus_undo.sql`. It deletes the ranges listed above
   (section 3) and ends with a SELECT whose six counts should all be 0.    A restart after the undo is not specified (the install needs one); doing one is the consistent choice.
3. Data buckets: all keys start with `exo_` (list in section 6; `data_buckets` table, `key LIKE 'exo\_%'`). Run-scoped
   keys expire on their own. Decide what to do with `exo_claim_*` (unpaid marks) before deleting those.
4. Lua: remove `quests/karnor/v62/`, `quests/thevoida/1210200.lua` and `lua_modules/exodus_*.lua` from the runtime,
   then `#reload quest`.

## 5. Launching GM-only first (`exo_mode`)

Mode lives in the data bucket `exo_mode`, set by the Shade of the Seal. Unset, or any value other than `on` or `test`, means GM only.

| Say to the Shade of the Seal (exact words, GM status >= `gm_status` 100) | Stores | Behaviour |
|---|---|---|
| `exo gm` | `gm` | Only a GM can launch. The GM's raid or group within `party_range` (150) of the Shade of the Seal comes along, whether GM or not. A run needs at least `gm_min_roster` (1) members. Non-GM members of a run can still hail to `return`, `retire`, `claim`, and use every player `exo` command in the instance; they cannot use `exo gm ...`. A GM leader may launch Heroic here even while `pay.heroic_enabled` is false (GM trials; no Heroic pay multiplier until it is true). |
| `exo test` | `test` | GM-only launch with test rules: minimum 1 (`test.min_roster`), time scale 0.25 (`test.time_scale`), Venril slack 2.0, a clock of at least 15 minutes, at least 2 rescues, one character may hold both standards and pull and confirm the lever alone. Heroic can be launched. |
| `exo open` | `on` | Public: anyone can hail and launch. 6 to 72 members (`min_roster`, `max_roster`). Heroic still refused unless `pay.heroic_enabled`. |
| `exo status` | nothing | Prints the current mode. |

Details from the hub script (`quests/thevoida/1210200.lua`):
- Only exact words switch the mode (case and surrounding spaces ignored); `exo gm stats` and other `exo gm ...` commands
  never switch it. `exo gm help` and `exo gm stats` work at the Shade of the Seal too.
- A non-GM who is not in a run and hails in `gm`/`test` mode hears "The seal is not yet mine to give. Return another day."
- The launch record (mode included) is written per instance; a run keeps the mode it launched with, so switching the mode
  does not change runs already going ("Runs already going keep going", GM-TESTING.md section 5).
- `exo_mode` has no expiry (set without a TTL).

In a run, `exo gm ...` commands answer GMs only, in any mode (full table: GM-TESTING.md section 3). A GM command other than
`state`, `riddle`, `report`, `stats`, `help`, `pay` marks the run assisted, and an assisted run sets no best times or titles.

## 6. Data buckets (key prefixes)

Values are not listed here. Keys written by the event:

| Key | Written by | Lifetime (from the code) |
|---|---|---|
| `exo_mode` | hub | none (no TTL) |
| `exo_run_<instance id>` | hub at launch | `instance_seconds` (7200); deleted at the run's end |
| `exo_state_<instance id>` | core | `instance_seconds`; deleted at the run's end |
| `exo_active_<char id>` | hub | `instance_seconds`; deleted on retire and at the end |
| `exo_report_<run key>`, `exo_report_last`, older pages `exo_report_<run key>_p1`... | report | 7 days |
| `exo_stats_<yyyymmdd>` (UTC date) | core, one row per run | `stats.keep_days` (14) days |
| `exo_paid_<run key>_<char id>` | pay (claim-before-pay marker) | `instance_seconds` |
| `exo_claim_<char id>` | pay (marks owed to a member not in the zone at settlement: `amount|text`, texts of several runs joined with ` + `) | none: waits until claimed |
| `exo_titles_<char id>` | pay (title sets owed to a finisher not in the zone at settlement) | none: granted with the claim |
| `exo_daily_<char id>` | pay | `daily_seconds` (86400) |
| `exo_best_<difficulty>_<bracket>`, `exo_mybest_<difficulty>_<bracket>_<char id>` | pay (records) | no TTL set |
| `exo_passport_karnor_<char id>` | pay | no TTL set |
| `exo_last_<char id>` | pay and core (last-run summary line, shown at the Shade of the Seal) | `pay.last_seconds` (30 days) |

The run key is `<instance id>-<epoch>`. Instance ids are reused by the server; the code deletes stale `exo_state_` and
`exo_run_` keys so a new run never loads an old one (SPEC "Buckets").

## 7. First-run smoke test (one GM, about 10 minutes)

Uses only commands from GM-TESTING.md. Needs a character with GM status >= 100, standing in The Void near the Shade of the Seal,
ungrouped. Mode `exo gm` (default). The run is assisted and unpaid, so it sets no records or titles.

1. Target the Shade of the Seal, say `exo status`. Expect "GM ONLY". Say `hail`, click `preview`: expect "1 would go (minimum 1,
   maximum 72): within the limits" and the five rules.
2. Click `launch normal`. You arrive in Karnor's Castle at the chamber (-739, -111, 12.6). Say `exo gm help`.
3. Before the seal: `exo gm scale 0.25`, `exo gm pay off`, `exo gm hints explicit`, `exo gm state` (expect a `VENRIL`
   line, a `KNOBS` line, and `STATE` as the last line).
4. `exo gm visit seal` then `exo seal` (stand within 25 units; only the leader, which is you). Expect the seal marquee, Captain
   Veyr spawns, stage `captains`.
5. `exo gm dps 40000` (locks the damage sample without fighting). `exo status` shows the objective.
6. `exo gm skip` repeatedly (each skip completes the current stage and starts the next: captains, lock, towers, winch,
   gate). Between skips glance at `exo status` and `exo gm state`.
7. At the gate stage, `exo gm cast judgment` and `exo gm cast shockwave` (Thane must be up; `exo gm goto gate` first
   if you skipped past), confirm each shows its line and mark icon and the icon fades.
8. At the exit stage `exo gm skip` once more: the escape succeeds (result, summary line). Or `exo gm end failed` to
   test the failure path.
9. `exo gm report` and `exo gm stats`: expect one row for today. `exo gm reset` returns you to the Shade of the Seal.
10. Pass if no Lua error appears in the server log or in GM chat and the run ends cleanly. What counts as a passing log
    is not specified beyond that.

## 8. Staged rollout

Taken from GM-TESTING.md sections 2 and 5. Stay in `exo gm` mode until the last step.

1. Lone GM: the smoke test above, then GM-TESTING Session 1 (1-3 people, about 30 minutes: `exo gm scale 0.25`,
   `exo gm hints explicit`, `exo gm pay off`, `exo gm dps 40000`, each `exo gm cast ...`).
2. Small group (3-6 people): Session 2: `launch normal`, `exo gm size 18`, `exo gm scale 0.5`, play honestly. HP still
   follows your real damage.
3. Full raid: Session 3: the real group, no knobs, `launch normal` (optionally `exo gm pay on` so the run can count for
   records and titles). Use only `state`, `riddle`, `report`, `stats`, `help`. Read the report (bucket `exo_report_<run key>`).
4. Prop and vantage sign-off: the checklist in GM-TESTING.md ("Prop and vantage sign-off"), done in a gm-mode run in staging.
5. Open: before `exo open`, GM-TESTING.md requires at least one unassisted Session 3 run with its report read,
   `cfg.text.hints = "vague"`, and `cfg.pay.heroic_enabled` set as you want. Also check the pay prerequisite
   below. Then say `exo open` at the Shade of the Seal. To close, say `exo gm`.

Pay prerequisite (from the code, not mentioned in GM-TESTING.md): `sample.reference_dps_per_char` is `nil` for all
three brackets in the shipped config. With no reference, every run's sample is unclamped and the run is marked calibration,
and `pay.bank` banks 0 marks for a calibration run unless it is a test-mode run (`exodus_pay.lua` line 115,
`exodus_scale.lua` lines 206-213). So until reference values are filled in from clean pilot runs, open-mode and gm-mode
runs pay nothing. Whether that is intended for the pilot is not specified beyond the config comment ("pays only when
exo_mode is test").

GM-only start: test mode takes only GM characters, and a gm-mode run with ordinary members is a calibration
run that banks 0 (`KNOBS ... marks=no why=no_reference_12-23`). To verify pay once on the real server:
1. In the instance, before or during the run, say `exo gm pay on`. `exo gm state` then shows `marks=yes why=gm_pay
   records=no`: the calibration run banks at every checkpoint and pays at the end like a test run. Best times and
   titles stay off for it. The setting belongs to that run only and is gone when it ends.
2. Play it out. Members who left early through the Way Out collect the same amount by hailing the Shade of the Seal (an
   ordinary member's hail pays their claim even while the Shade of the Seal will not start a run for them). A second hail pays
   nothing.
3. Read `ref_suggest=<bracket>:<dps per character>` on the run's `result` line (report bucket) or at the end of the
   KNOBS line, and set `cfg.sample.reference_dps_per_char[<bracket>]` to it (the run's highest confirmed D per
   member). Runs of that bracket are then no longer calibration runs and pay without `exo gm pay on`.

## 9. Constraints and engine facts the scripts rely on

From SPEC.md "Hard rules" and "Engine facts (verified in source)". The engine source is the NMS fork's `zone/` folder.

- Lua 5.1 (LuaJIT). Lua, SQL and data buckets only: no C++ changes, no client file changes. No edits outside `$EXO`.
- Every engine call used exists in the `zone/lua_*.cpp` bindings of this fork. Run state is kept as entity ids, never as
  Lua objects across ticks. Nothing uses per-NPC timers; the controller's 1 s tick drives everything.
- The runtime folder is mounted read-only in the server: Lua cannot write files. Reports and stats go to data buckets.
- Player script for the instance is `quests/karnor/v62/player.lua`; a non-zero return from the zone player script wins over
  `global_player.pl`'s. NPC scripts may be versioned the same way.
- `event_death` (player): a non-zero return cancels the death; the script then restores HP and moves the character.
  A client only dies at HP <= -(DelayDeath + 11), so lethal hits are returned as HP + max HP to avoid unconscious,
  unrescued members.
- `event_damage_taken` (player and NPC) runs after mitigation with `entity_id`, `damage`, `spell_id`, `skill_id`,
  `is_damage_shield`, `is_avoidable`, `buff_slot`, `is_buff_tic`; a return > 0 replaces the damage, < 0 makes it 0.
  Avoided hits never reach it; rune-absorbed hits do.
- `event_zone` returning a negative value cancels zoning; `event_click_door` returning non-zero blocks the click.
- There is no emote event: answers are silent say-links handled in the zone player script's `event_say`.
- A real charm of a player is not possible (the engine's charm effect skips clients), so Turncoat's Brand is a scripted aura.
- `ModifyNPCStat("max_hp")` does not raise current HP; scripts call `SetHP` after raising.
- Instances: `eq.create_instance`, `assign_to_instance_by_char_id`, `MovePCInstance`, `update_instance_timer`,
  `get_characters_in_instance`, `remove_from_instance_by_char_id`. Each instance is its own zone process (core comment).
- Player-facing text is printf-formatted by the client call: scripts escape `%` (`exo.msg`).
- Not checked against builds other than this fork: SPEC states these facts were verified in this fork's source.

## 9b. Who gets what

Who is paid what when a run ends, wherever they are. Proven by the scenarios "who gets what"
(test/scenarios.lua, one run each: success, success with a member linkdead at Thane's death, failure; pay on) and
the `away` group of test/test_pay.lua. "Finished" = not retired at the end (`pay.finished`).

| Case | Success: amount | Titles, passport | Failure: amount | How it reaches them |
|---|---|---|---|---|
| (a) in the castle, the last one out | bank x rating (x daily) | yes, in person | bank | in person |
| (b) out early through the Way Out, in the hub | bank x rating (x daily) | yes, with the claim | bank | claim; the line arrives where they stand; the Shade of the Seal greets them by name as they come near and pays |
| (c) out early, logged off | bank x rating (x daily) | yes, with the claim | bank | claim; on their next visit, the Shade of the Seal (near or hail) |
| (d) linkdead within the 90 s grace when Thane falls, never back | bank x rating (x daily); banks every checkpoint while linkdead, the exit included (carried out) | yes, with the claim | bank | claim; the line if logged in elsewhere; the Shade of the Seal |
| (e) linkdead, grace ran out before the exit | bank of the checkpoints they were there for | no | bank | claim, text says "ended before the end (did not return in time) ... no rating bonus" |
| (f) withdrew (`exo retire`) after two checkpoints | the two checkpoints' bank | no | bank | claim (sent to the hub), text says why |
| (g) fell for good after three checkpoints | the three checkpoints' bank | no | bank | in person if still in the zone, else claim |
| (h) out early, in another zone at the end | bank x rating (x daily) | yes, with the claim | bank | claim; the line reaches them in that zone |

Rules behind it:
- Banking: every checkpoint banks for everyone in the castle, everyone linkdead inside the grace and everyone already
  out (`pay.bankers`); nobody banks a checkpoint twice; a retired member banks nothing more. The settle's top-up
  raises every bank to (checkpoints banked x the final tier).
- The return grace stops counting once Thane falls (the exit stage): a member linkdead then is carried out with the
  raid when the Way Out closes, never left behind.
- Rating multiplier, daily bonus, titles and the passport: finished members only, in the zone or not (titles wait in
  `exo_titles_<char>` and are granted with the claim). Retired members keep their checkpoint banks only; their line
  says so ("no rating bonus") and why.
- A failed run pays everyone their bank only; the line says "banked at the checkpoints you reached".
- Claims: `exo_claim_<char>` and `exo_titles_<char>` have no TTL and wait for ever. Two runs' claims add up; both
  texts are kept. The claim is deleted before it is paid and the settle's paid marker is set before paying: nothing
  pays twice. The marker (TTL `instance_seconds`) outlives any saved run state (same TTL, saved earlier), and a
  finished run deletes its state: no reload can settle a run again.
- Telling absent members: `eq.cross_zone_message_player_by_char_id` (present in this fork) at the settle; a logged-off
  member gets nothing until they visit the Shade of the Seal, who greets them by name inside `keeper_greet_radius` (NPC
  proximity, `event_enter`) or on any hail, and pays. The Shade's npc row needs no change: the script sets the
  proximity itself on spawn (a running Shade of the Seal must be repopped once to pick it up).

## 10. Test evidence

| Check | Result |
|---|---|
| Offline (`test/`) | All unit suites and scenarios pass (EXO_FUZZ=3). |
| Solo GM checks | All pass. |
| Normal, 18 (1 GM + 17) | Escaped in 36:04, no deaths. Pay and the end-of-run rules for members outside the castle were checked against the database. |
| Heroic, 18 (1 GM + 17) | Escaped in 27:47, Gold, bell answered, one death (rescued). |

Elite fight times (engaged seconds against design):
- Normal: Veyr 124/120, Orra 117/120, Vor 439/150, Iven 83/90, Thane 340/360.
- Heroic: Veyr 121/120, Orra 101/120, Vor 338/150, Thane 358/360.

## 11. Known limits and open questions

What the GM trials should watch. Tick each one once a live run has shown it.

Coverage
- [ ] Nothing above 18 members has been run live: up to 72 is by design, untested.
- [ ] Headless members had no healer judgement and no tanking. Real raids will play differently: first trials should
      be GM-led with `exo gm pay on`, then `sample.reference_dps_per_char` set from `ref_suggest`.
- [ ] The oath riddle is solved by script in tests (3-5 s). Real solving time is unknown; the lock budget is 120 s.

Scaling
- [ ] The opening damage sample assumes everyone attacks Captain Veyr from the first second. A slow start reads low;
      catch-up and the ratchet correct it within the first fight. Watch the `sample`, `catchup` and `ratchet` lines.
- [ ] From about 24 members elites need more than 2^31-1 HP (Thane about 5B at 36, 10B at 72). Checked on the
      local server with one GM: max HP of 2.25B, 3.9B, 5.4B and 10.2B set and read back, the health bar fell
      smoothly, the bosses died normally, no script errors. The engine rounds max HP to float precision
      (`Mob::CalcMaxHP`, zone/mob.cpp: off by up to 512 at 10B), which is harmless. Not yet seen with a real
      raid of 24 or more: in the first such trial check the kill lines show `max_hp=` above 2147483647.

Engine and design
- [ ] Vor's fight runs 370-476 s against a 150 s design: the standards, the tower waves and the brand keep about 40%
      of the raid off him. The owner chose to leave it. If it proves a problem, change one of:
      `mobs.vor.focus` (150: his HP is D x focus; lower it to shorten the fight), `stage_budgets.towers` (360: the
      towers' pace, which also sets when section C is due), or `venril.sections.C.slack` (1.2: how long after the
      budgets Venril comes for C; raise it to give a slow Vor fight more time).
- [ ] Finishing Blow fires on any NPC under 10% health, event elites included (`zone/attack.cpp` TryFinishingBlow;
      its only-when-fleeing condition looks inverted). The scripts tolerate it. Recommended: make event elites
      immune, or fix the rule in the engine.
- [ ] Vor's brand is lethal on purpose if the branded pair stay grouped (owner's decision). The server never moves a
      branded player.
- [ ] A member still in the castle (alive, not linkdead) when the Way Out closes is left behind: they keep their
      checkpoint banks but lose the clear, the rating bonus and the titles. This is by design.
- [ ] Personal and server best times list members whose status is active at the end. Members out through the Way
      Out are listed, but a member carried out while linkdead is not.

Install and operations
- [ ] The Shade of the Seal must be repopped once after install for its greeting box.
- [ ] The Shade of the Seal's model and position and Venril's opening-chamber position are being finalised in the SQL/config.
      Recheck them in the prop sign-off.
- [ ] The install and undo delete saved zone-state spawn rows for Exodus's own ids only (section 3); confirm no second Shade of the Seal appears after a restart.
- [ ] `deploy_exodus.sh` copies with `rsync` without `--delete`: a file removed from `$EXO` stays in the runtime.
- [ ] The run log is capped (2000 lines / 60000 bytes per page, older pages in `exo_report_<run key>_p1`...).
      Very long runs keep the important lines and drop routine ones.
- [ ] `exo_claim_*` and `exo_titles_*` never expire. Over months they accumulate for players who never come back.

Client
- [ ] Prop NPCs show their level and class on the nameplate. This is a client option, not a server flag:

  Every prop (seal, posts, standards, the Gate Pikes, the Warding Ring, the Way Out, Venril) shows "[56 WAR]" after
  its name in Hailstone. That tag is the client's own QoL nameplate option (NPC level / NPC class: client
  src/app/client_app_draw.cpp, game::append_npc_tag in src/game/qol_options.cpp), not a server flag. It prints the
  level and class of any NPC whose class is 1-16 (or a registered extra class 17-19); it leaves "service" classes
  (above 16, not a player class: bankers, merchants, GM trainers) without a tag. The props copy the Chronal
  Artificer (level 56, class 1 Warrior), as the rift's Rift_Portal does (it shows the same). No bodytype hides it
  while keeping the NPC targetable and hailable (bodytype 11 / `untargetable` make it unhailable). Options: leave
  it; turn the two QoL options off; or (not done, needs a decision) give the props a non-player class, which in
  stock clients and the server can carry class behaviour (40 banker and 41 merchant open windows on right-click).
