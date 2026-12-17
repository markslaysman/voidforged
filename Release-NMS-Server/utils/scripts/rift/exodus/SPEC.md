# Exodus build spec (for implementers)

Exodus: Escape from Karnor's Castle. Design: `Exodus-Karnor-v1-Design-Review.pdf` text is summarised here; where
this file and the PDF differ, this file wins. All numbers and coordinates live in `lua_modules/exodus_config.lua`
(already written; read it first; do not hard-code a number that exists there; add new keys there only via the
orchestrator, i.e. list them in your report).

Root: `~/Games/VoidforgedLocal/src/Release-NMS-Server/utils/scripts/exodus/` (called `$EXO`). Runtime copy
(read-only reference): `~/Games/VoidforgedLocal/runtime/`. Engine source: `~/Games/VoidforgedLocal/src/Release-NMS-Server/zone/`.
House reference implementation: `utils/scripts/rift/hold_the_line/` (same author; copy its style and patterns).

## Reader's note: the learnable wall (2026-12-14)

The run is a 40-minute clock (`run_seconds` 2400) built from stage budgets (`stage_budgets`: captains 420, lock 120 (the captains hold 375 s of fighting),
towers 360, winch 420, gate 420, exit 60 = 1800 s); a drilled raid clears Normal in about 27-32 minutes. The wall
is Venril Sathir: he watches every stage, and each route section is due at its budget × slack (± 5 percent, 18
percent earlier on Heroic); a section still occupied when due gets 25 percent of max HP every 3 s. One mechanic
per stage punishes not knowing it (unanswered chants heal 25 percent; an escaped herald brings 1 patrol per 6;
a lone judgment is 100 percent; Thane enrages at 9 minutes; Vor's brand). D is measured by Veyr's sample and then
ratcheted by every fight (sandbagging the sample gains nothing). `difficulty_dial` (default 1.0) scales every
guaranteed share and Venril's times; each run appends one line to the scoreboard bucket `exo_stats_<yyyymmdd>`
(`exo gm stats`), fields in `report.STATS_FIELDS` order: run, size, difficulty, dial, result, stage, seconds,
deaths, rescues, alarm, heralds, venril (caught by Venril, yes/no), enrage, cause (escaped | clock | venril | wipe |
too_few | withdrawn | void), ratchets, assisted, mode (on | gm | test; `pay off` is always test). Test mode runs at `test.time_scale` (0.25): focus, holds, budgets and
Venril's schedule shrink with it (`exo gm scale`), the clock is at least `test.min_run_seconds`.
Time scale audit: × time_scale: the clock, stage budgets, every focus (HP), tower hold, winch segment, lock and
towers wave intervals, the Way Out's `exit.open_seconds`, Venril's schedule and `alarm_hurry`, Thane's `enrage.at` (1.5 × his focus), catch-up
start (a percent of the scaled focus), the trash pool's `ratchet.min_seconds`, the floor (a percent of the scaled focus). Not scaled (reaction
windows and cadences a person must meet): every special's first/every/warn/durations, burns, bleeds, brands,
Dominion's cadence and reset, Venril's warning and straggler seconds, herald and bell windows, the riddle's
lockout/hint/guided, tower sync and decay (decay is per second of fill: already proportional), ring/last-pike window,
exit hold, the sample (20 s) and its grace, catch-up `min_seconds`/`every`/`min_engaged`, disconnect,
arrival grace. Winch cantor and far-sentry times are in winch progress (segments × segment_seconds), not seconds.

## Hard rules

- Lua 5.1 (LuaJIT). Lua + SQL + data buckets only. No C++, no client files, no edits outside `$EXO`.
- Do not touch the running server, the database (SELECT only, via
  `docker exec -i docker-db-1 sh -c 'mariadb -uroot -p"$MARIADB_ROOT_PASSWORD" peq -t'`), `runtime/`, or any git state.
- **Every engine call must exist.** Before using `eq.x`, `client:X`, `npc:X`, `mob:X`, `entity_list:X`, grep its
  binding in `zone/lua_general.cpp`, `lua_client.cpp`, `lua_npc.cpp`, `lua_mob.cpp`, `lua_entity_list.cpp`,
  `lua_raid.cpp`, `lua_group.cpp` (the `.def("Name", ...)` lists at the bottom). Prefer calls Hold the Line already uses.
- **Never keep a Lua client/NPC object across ticks.** Store entity ids / character ids; look the object up each
  time (`eq.get_entity_list():GetMobID(id)`, `GetClientByCharID(id)`) and check `.valid`.
- **Player-visible text is printf-formatted by the client call.** Never pass text containing a raw `%` to
  `client:Message`. Use `exo.msg(client, color, text)` / `exo.tell_all(color, text)`, which escape it.
- No per-NPC timers. Everything runs from the controller's 1 s tick using `exo.now()` timestamps.
- Pets never satisfy a player check. Dead, linkdead and retired members never count as living.
- Module state lives in one table `R` (below) owned by core. Other modules are stateless: they read/write `R`.
- Anything random goes through `exo.rand(a, b)` (so the simulation can seed it).
- Time is `exo.now()` (wraps `os.time()`; test commands add an offset). Never call `os.time()` directly.
- Comments: say what and why, briefly, like Hold the Line. No dead code, no TODO stubs: implement or list in report.

## Engine facts (verified in source)

- Player script for the instance: `quests/karnor/v62/player.lua` (versioned folder; never loads elsewhere).
  A non-zero return from the zone player script wins over `global_player.pl`'s return
  (`quest_parser_collection.cpp` EventPlayer). NPC scripts may also be versioned: `quests/karnor/v62/<npc id>.lua`.
- `event_death(e)` (player): return non-zero cancels the death (`attack.cpp` ~1875). After cancelling, the
  script must itself restore HP (`SetHP`) and move the character. `event_death_complete` fires for real deaths.
- A client dies only at HP <= -(DelayDeath + 11) (`Mob::HasDied` attack.cpp:6195, `Client::GetDelayDeath`
  client.h:762); between 0 and that it lies unconscious and `event_death` has not fired. So every guaranteed hit
  that empties a member (melee, a spell, a burn or bleed tick) is returned as HP + max HP (otherwise a solo bled
  to 0 by Hunter's Mark lay unconscious, and the wipe rule failed the run with no death and rescues unused); the wipe
  waits `wipe_dying_ticks` (15) while anyone lies unconscious. Hunter's Mark: one mark bleeds at most
  `bleed.max_total_pct` (40) in all, and stops when Iven is out of the fight or beyond `bleed.range` (250).
- `event_damage_taken(e)` (player and NPC): `e.entity_id` (attacker entity id, 0 if none), `e.damage`, `e.spell_id`
  (0 or 65535 = melee), `e.skill_id`, `e.is_damage_shield`, `e.is_avoidable`, `e.buff_slot`, `e.is_buff_tic`.
  Runs after mitigation. Return > 0 replaces the damage; return < 0 makes it 0; return 0 leaves it.
- `event_zone(e)` (player): a negative return cancels zoning. `event_click_door(e)`: non-zero blocks the click
  (`e.door:GetDoorID()`).
- There is no emote event. Answers are silent saylinks: `eq.say_link(text, true, label)`; clicking makes the
  player say `text`, which arrives in the zone player script's `event_say(e)` (`e.message`, `e.self` = client).
- `npc:ModifyNPCStat("max_hp" | "min_hit" | "max_hit" | "attack_delay" | "see_invis" ..., string)`; `max_hp`
  lowers current HP if above it but does not raise it: call `npc:SetHP(npc:GetMaxHP())` after raising.
- Instances: see the Warden (`hold_the_line/quests/thevoida/1210000.lua` `begin`): `eq.create_instance`,
  `eq.assign_to_instance_by_char_id`, `client:MovePCInstance`, `eq.update_instance_timer`,
  `eq.get_characters_in_instance`, `eq.remove_from_instance_by_char_id`.
- Data buckets: `eq.get_data(k)` returns `""` when unset; `eq.set_data(k, v [, seconds_string])`; `eq.delete_data(k)`.
- The runtime folder is mounted read-only in the server: Lua cannot write files. Reports go to data buckets.

## Files and owners

| File | What |
|---|---|
| `lua_modules/exodus_config.lua` | every number (done) |
| `lua_modules/exodus_core.lua` | `R`, lifecycle, tick, roster, messaging, persistence, deaths/rescues, disconnects, finish/fail, GM test commands, event entry points |
| `lua_modules/exodus_report.lua` | run log (in core's agent) |
| `lua_modules/exodus_scale.lua` | Veyr sample, HP lock, NPC hit stats, guaranteed damage to members |
| `lua_modules/exodus_riddle.lua` | pure: oath riddle + Heroic bell generators and checkers |
| `lua_modules/exodus_pay.lua` | equivalent tier, banking, settlement, claims, records, titles, passport |
| `lua_modules/exodus_stages.lua` | lock, towers, winch, gate, exit objectives |
| `lua_modules/exodus_director.lua` | alarm reactions, heralds, reinforcements, patrol/elite/oathguard, Venril Sathir, scripted specials |
| `lua_modules/exodus_text.lua` | every player-facing mechanic line, vague (live) and explicit wordings; `GM_HELP` |
| `GM-TESTING.md` | GM modes, small-group knobs, mid-run tools, test plan, rollback |
| `quests/karnor/v62/player.lua` | thin: forwards events to core |
| `quests/karnor/v62/<npc id>.lua` | thin: forward events to core (one per event npc id + controller) |
| `quests/thevoida/1210200.lua` | hub NPC: preview, confirm, launch, return, retire, claims, records, GM switch |
| `sql/2026_12_14_01_exodus.sql` (+ `_undo.sql`) | npc_types, zone row v62, doors v62, zone_points v62, spawns, titles |
| `test/` | offline simulation (mock world) and unit tests, run with lupa |

Module names: `require("exodus_core")` etc. Core requires the others; the others must NOT require core at load
time (circular): they receive `exo` (the core table) as the first argument of every function, e.g.
`stages.tick(exo, R, now)`. Pure modules (riddle, the math half of pay and scale) take plain values.

## Run state `R` (one per instance zone process; owned by core)

```lua
R = {
  run_key = "<instance id>-<epoch>",   -- unique per run; all per-run buckets use it, never the bare instance id
  instance_id, difficulty = "normal" | "heroic", test = bool,          -- test: exo_mode == "test" at launch
  leader_id,
  roster = { [char_id] = { name = "", status = "active" | "linkdead" | "retired", dc_at = nil, account_id = n } },
  start_n,                              -- roster size at launch (locked): rescues, records bracket, pay
  size_override = nil,                  -- test: pretend start_n for math (gm members N)
  stage = "staging" | "captains" | "lock" | "towers" | "winch" | "gate" | "exit" | "over",
  stage_at, started_at = nil, deadline = nil,      -- set when the seal is touched
  D = nil, D_raw = nil, H = nil, E = nil, calibration = false,   -- set once by scale after Veyr's sample
  sample = nil,                         -- scale's working table while sampling
  alarm = 0, alarm_fired = {},          -- thresholds already acted on
  rescues_left, rescues_used = 0,
  bank = { [char_id] = marks }, checkpoints = { lock = true, ... },
  flags = { guided = false, runner_escaped = false, bell = nil },   -- bell: true/false on Heroic
  rally = 1,                            -- index into cfg.rally
  mobs = { [entity_id] = { kind = "sentry", tag = "tower_west" } },   -- every live event NPC
  riddle = nil, towers = nil, winch = nil, gate = nil, exit = nil,    -- stages' working tables
  director = { heralds = {}, venril = {}, specials = {}, picks = {}, thane = nil },   -- venril: due, base, mode
                                        -- (watch|warn|hunt), section, floor, waves; thane: engaged_at, enraged
  time_scale = 1,                       -- test.time_scale in test mode (exo gm scale before the seal)
  first_leader_id,                      -- the launch's leader: takes the lead back on returning
  D_sample, D_living, ratchets = 0,     -- D at the lock, members at the lock (D's frame), times D was raised
  fights = {}, trash_pool = nil,        -- the ratchet's per-fight measures (transient)
  bank_cps = { [char_id] = n },         -- checkpoints each member banked (the top-up at settlement)
  warned = {}, dead_ticks = 0, over = false, result = nil,
}
```

Persistence: `exo.save()` serialises the durable part of `R` (everything except `mobs`, `sample` and transient
timestamps that can be rebuilt) to bucket `exo_state_<instance id>`. Saved on every stage change and bank.
On controller spawn / first tick with `R == nil`: load it. If the deadline has passed: void the run and pay what
is banked. Otherwise depop leftovers (npc ids 1210202-1210299) and re-enter the saved stage from its start
(`stages.enter`), keeping the clock, alarm, bank, rescues, D/H/E and riddle facts. Use a small serialiser
(`key=value;` pairs or a recursive table writer + `loadstring` in a sandboxed env); it must round-trip nested tables.

## Buckets (prefix `exo_`)

`exo_mode` (gm/on/test) · `exo_run_<inst>` (launch record written by the hub: see hub) ·
`exo_state_<inst>` · `exo_active_<char>` = inst · `exo_report_<run_key>` · `exo_report_last` = run_key ·
`exo_paid_<run_key>_<char>` · `exo_claim_<char>` (pending marks + text, for members not in zone at settlement) ·
`exo_daily_<char>` · `exo_best_<difficulty>_<bracket>` = "rating|seconds|names|epoch" ·
`exo_mybest_<difficulty>_<bracket>_<char>` · `exo_passport_karnor_<char>` · `exo_last_<char>` (summary line).
Run-scoped buckets get a TTL of `cfg.instance_seconds`; reports 7 days. Instance ids are reused by the server
(without these rules new runs loaded an old `stage=over`): a run's end deletes `exo_state_<inst>` and `exo_run_<inst>`
(and every member's `exo_active_`), `exo.save` never writes the state of an over run, the hub deletes
`exo_state_<inst>` before writing a new launch record, and `exo.load` ignores and deletes a state that is over
or whose `R.record` differs from `exo_run_<inst>`.

## Core API (`exo`), used by every other module

```lua
exo.cfg                       exo.R()                         exo.now()            exo.rand(a, b)
exo.in_event()                -- karnor, version 62, instance id > 0
exo.is_gm(client)             exo.mode()                      -- "gm" | "on" | "test"
exo.msg(client, color, text)  exo.tell_all(color, text)       exo.marquee_all(text)   -- escape %; marquee also echoes to chat
exo.link(say_text, label)     -- "[" .. silent saylink .. "]"
exo.members()                 -- list of { id, name, status, client = <client or nil> } for the roster (client only if in zone and valid)
exo.active_clients()          -- clients in zone whose roster status is "active"
exo.living_clients()          -- active, in zone, alive (HP > 0, not dead)
exo.n()                       -- R.size_override or R.start_n (use for all size math)
exo.near(client, spot, range) -- 2D distance <= range (default cfg.interact_range) and |dz| <= cfg.interact_z
exo.spawn(kind, spot, tag)    -- eq.spawn2 of cfg.npc[kind]; registers R.mobs[id] = {kind, tag}; applies scale.apply; returns npc
exo.mob(entity_id)            -- npc object if alive and valid, else nil (also drops it from R.mobs)
exo.mobs_of(kind_or_tag)      -- list of live npcs
exo.depop(kind_or_tag)
exo.aggro(npc, nearest)       -- every living member on its hate list (adds of adds.bring_kinds at spawn; Hold the Line)
exo.set_stage(name)           -- checkpoint + rally bookkeeping, save, report, then stages.enter / director.on_stage
exo.checkpoint(name)          -- pay.bank for the living, once per name
exo.add_alarm(n, reason)      -- caps at cfg.alarm.max; calls director.on_alarm(exo, R, old, new)
exo.log(event, fields)        -- report line (fields: flat table of numbers/strings)
exo.finish()                  -- success path (the exit settles before the deadline: all out, or the Way Out closed with someone out)
exo.fail(reason)              -- "time ran out" | "everyone fell" | "too few left" | "void: <why>"
```

Event entry points (called by the thin quest scripts; each returns what the engine event should return):

```lua
exo.npc_event(name, e)        -- name: "spawn" | "death_complete" | "damage_taken" | "combat" | "say"
exo.controller_spawn(e)       exo.controller_timer(e)         -- 1 s tick "exo_tick"
exo.player_event(name, e)     -- "say" | "death" | "death_complete" | "damage_taken" | "zone" | "click_door" | "enter_zone" | "disconnect"
```

Tick order (once per second while a run exists and is not over): disconnect/roster sweep → deadline and
warnings → wipe / roster-floor checks → `scale.tick` → `stages.tick` → `director.tick` → proximity prompts.

### Rules core implements

- **Seal**: `exo seal` in stage `staging`, by an active member standing near `spots.seal` who is the current leader,
  or, in test and gm-mode runs, any GM. Every member must be in the zone (none linkdead or still arriving),
  except in test runs; a gm-mode small-group test waits for its whole group. At least the minimum roster must
  remain. The report's `seal leader=` is who broke it. Sets `started_at`, `deadline = started_at + cfg.run_seconds`, spawns Veyr, stage
  `captains`. Veyr's sample starts on the first eligible hit (scale).
- **Deadline**: at `now >= deadline` and not finished → `fail("time ran out")`. On a tie the clock wins.
  Warnings at `cfg.warn_at` seconds left (marquee + chat), once each.
- **Deaths** (`player_event("death")`): if the run is live (stage not staging/over), the member is active and
  `R.rescues_left > 0`: but first, if this death would leave no living member, do not rescue (wipe rule). Otherwise
  spend one rescue, return 1 to cancel the death, then: `SetHP(cfg.rescue.hp_pct% of max)`, wipe the member from all
  event NPC hate lists (`npc:RemoveFromHateList(client)`; verify the binding name), move to the current rally pad
  (`client:MovePCInstance` to the same instance), tell the raid ("X falls and is dragged back. Rescues left: n").
  With no rescues left: the death is real (return 0); in `death_complete` mark them `retired` ("their escape ends";
  they keep banked marks, lose the clear, stop blocking the exit).
- **Wipe**: no living member for `cfg.wipe_ticks` consecutive ticks → `fail("everyone fell")`.
- **Withdrawn**: the last member still in the escape says `exo retire` (confirmed) → `fail("withdrawn")` at once
  (result `withdrawn`, stats cause `withdrawn`), not a wipe.
- **Death lines**: every lethal hit that reaches `event_death` logs `death who= rescue=used|none_left|last_standing|venril
  cause= by= amount=` (cause: the damage class or special of the last hit, `spell_<id>`, `engine`, or `unknown`
  when no hit was seen (a #kill); by: the event mob's kind, else the attacker's name, else `unknown`; from
  `R.last_hit`, kept by `scale.on_player_damage`); a rescue also logs its `rescue` line. A real death logs `death
  final=yes` at `death_complete`. The stats row's `deaths` counts every such lethal hit, rescued or not (`rescues`
  is the rescued part); `exo gm end failed` ends with stats cause `gm_end`.
- **Ground rays and the grounding gate.** Engine semantics
  (zone/lua_mob.cpp:1590, mob.cpp:5809, map.cpp:34): `mob:FindGroundZ(x, y, off)` starts at (x, y, the mob's OWN z +
  off), Map::FindBestZ adds Map:FindBestZHeightAdjust (1), casts DOWN and returns the first surface hit, and if
  nothing is below casts UP and returns the first surface ABOVE the start. So the floor under (x, y) nearest below
  height z is `mob:FindGroundZ(x, y, (z - 1) - mob:GetZ())`, and an answer above z is "no floor". An npc still at
  its spawn stands at the spawn's z (3.8); a ray started from its feet (z − 0.625 × size + 1) began 4.6 under the
  yard and met the surfaces above (14, 35) or below it (-38) (`regrounded floor=35.0 / 14.0 / -38.0 home_floor=0.0
  kind=vor z=3.8` while Vor stood idle at his spawn). So every ray starts at the given z (the elite's own z; a
  member's or a spot's standing z); an answer above the start, or more than
  `ground.max_plausible` (25) from it, is invalid: nothing is done, `ground_invalid` logged once per elite. Gate: no
  grounding action at all unless the elite is more than `ground.home_radius` (10) from its spawn point, has a living
  member on its hate list, and has gone `stuck_seconds` (12) with no member damage reaching it; each move restarts
  that wait. The same rule (no answer above the start) applies to visits; `add_brought` places the add on the floor
  under its spot (nearest below the member's z, + its own model offset), or on the member's spot when there is none.
  Adds (sentries, patrols) going for "the nearest member" pass over members holding a standard or turning the pikes.
- **Placements, members out, Venril's warnings, standards**: (1) placements: the stuck rule moves an elite onto its
  target only if that member stands within `ground.max_plausible` of the elite's spawn z (else home); `add_brought`
  never follows a member more than max_plausible off the add's spawn z (`add_bring_skipped`, once). Nothing moves an
  elite until it has gone `stuck_seconds` without member damage (the grounding gate above). (2) A member out through
  the Way Out is never made linkdead (a disconnect at the hub is away by design) and settles as finished: rating,
  daily bonus, titles, paid by claim at the Shade of the Seal equal to the in-person amount (`pay.settle`: escaped
  and not retired = finished). (3) Venril: a "time" warning needs the raid's section to have held
  `venril.warn_settle` (10) s; a warning on a section with no living member is skipped (`venril_skip section=
  why=empty`, once). (4) The standards' texts say a blazing standard burns on its own (full fill never decays or
  breaks).
- **Run log**: `report.CAP` 2000 lines and `report.BYTES` 60000 (the bucket is a TEXT column, 65535
  bytes; 2000 lines would not fit). Over either, it is trimmed to 90 %: events not in `report.KEEP` go first (oldest
  first, counted by event in a "(dropped by event: ...)" header line); KEEP events (launch, seal, stage, kill,
  correction, d_confirmed, ratchet*, floor*, venril_*, wave*, add_brought, winch_*, lever*, reinforce, checkpoint,
  error, towers_blocked, ground_invalid, regrounded, unstuck, leashed, channel_*, herald_*, alarm*, death, retire,
  result, stats, bank, pay*) are never dropped: if they alone overflow, the oldest move to a page bucket
  `exo_report_<run key>_p<n>` (header "(older pages: ...)"). The log is written to its bucket every
  `report_flush_seconds` (30) while a run is live, besides every save.
- **Stall lines** (every `blocked_log_seconds`, 20, while blocked): `winch_blocked why=wave_alive n=
  blockers=id@x,y/d,...` (d: distance to the nearest living member), or `why=nobody_turning|nobody_at_pikes
  at_pikes= segments= adds=`; `towers_blocked why=no_holders|one_holder|need_vor held= west= east= need= vor=
  n= blockers= breaks=`.
- **Ground rays: engine adjust and model offset**: the engine adds Map:FindBestZHeightAdjust (1,
  `ground.engine_adjust`) to every ray's start, and an npc's z is its feet + its model offset (0.2 × size × 3.125
  for race 133/161: Vor, size 15, stands at floor + 9.4); rays started above the asker's z met surfaces over it (a
  "floor" at z 17.8 for the door's spot at z 12.6, one 10 above Vor's yard). A member's and a spawn spot's floor
  are asked from exactly their (standing) z. Visits: see the visit paragraph.
- **Grounding: floors from the zone map** (a floor inferred from z alone read Vor, at z 3.8 on his own yard, on
  floors 23.4, -13.5 and -13.6: he was regrounded three times, leashed mid-fight, and ran 1.89x his design): no
  floor is inferred from z. Each floor is the engine's `Mob:FindGroundZ(x, y, offset)` (`Mob::GetGroundZ`,
  mob.cpp:5809: the zone map's best z under x, y), asked for the elite at its own x, y, for a member at theirs and
  for its spawn point (kept), each ray started as in Ground rays above. No answer (no map: BEST_Z_INVALID -99999)
  means nothing is done. Nothing (no reground, unstick or leash) happens while any member's damage reached it in
  the last `hit_seconds` (3); a member whose floor is unknown counts as on its floor; the leash never lowers a
  member within `melee` (25) or one whose floor is unknown. The rules below read these floors.
- **Grounding** (`cfg.ground`: max_dz 6, cooldown 10, near 60, melee 25, hit_seconds 3): an NPC's z is its floor +
  its model offset (`Mob::GetZOffset`, waypoints.cpp: 0.2 × size × 3.125 for our race 133), the spots are player
  /loc z (floor + 3.75). On an elite's first engagement and every tick: if its floor is more than 6 off its spawn
  floor and off the floor of every living member within 60, it is put back on its spawn point (`GMMove`, its hate
  list kept; `regrounded` log with z, floor, home_floor); at most once per 10 s; never while a member within 25 hit
  it in the last 3 s. The size is `GetSize()`, the value `GetZOffset` reads (npc_types.size: Vor 15; Exodus resizes
  nothing). Stuck (`stuck_seconds` 12, `stuck_dz` 3): an elite off its spawn floor holding a member as its target
  that long without taking any member's damage, its floor more than 3 off that member's, goes onto the member if the
  member stands on its spawn floor, else to its spawn point (`unstuck`), then the leash (otherwise Vor at z
  20.5-21.4 above a solo at z 3.8 hit him through the floor for 300 s). Vor's home is not rooted: a rooted melee
  boss breaks every pull and kite; stuck + leash cover it. The leash (`leash_seconds` 30): a second reground within
  30 s of the last one lowers every hate-list member whose floor is off its spawn floor to 1 hate, and wipes its
  hate list when nobody on it stands on that floor (`leashed lowered= wiped=`). A raid test (2026-12-15) measured
  Vor at z 51.3 at his own spawn x, y: floor 41.9 (51.3 - his 9.4 offset), where the leader stood (/loc z 45.7 =
  floor 41.95): an upper level the raid reached; the floor rule leaves him there (no reground). The engine's chase
  pathing / FixZ can put an elite on the level above: Vor stood at z 20.7 (floor ~11.3) over the yard (floor ~0)
  under the west tower, out of melee reach. Marshal Thane (size 16) at z 10.0 at his own spawn x, y is floor 0 +
  his 10.0 offset, a legitimate floor (comparing raw z with the spot's z regrounded him five to seven times at the
  start of the gate fight).
- **Yard tether** (`ground.tether`; live 2026-12-16: Vor, engaged, followed his target off his yard: 200 s in the
  basement under the thin yard floor east of x -234 at feet -28 with the raid straight above, then on the upper walk
  at z 51-55; nothing fired, a member in melee kept the stuck rule off): an elite of `tether.kinds` (Vor 48, Thane
  60, Veyr / Orra / Iven 0 = floor only) whose floor is more than `tether.dz` (5) off its spawn floor, either way,
  or farther than its radius from its spot, for `tether.seconds` (3), is `GMMove`d back on its spot (hate list
  and HP kept), whatever hits it: `tethered kind= from= floor= home_floor= why=floor|range times=`; a second within
  `leash_seconds` brings the leash. It runs first each tick; then the perch rule (which never puts a tethered elite
  on a floor off its own: home instead), the grounding (elites) and the return home.
- **Perched, ranged trickle, home** (live 2026-12-15: Vor stopped on a solid block by herald post 1, top 10-12
  over the yard, feet at 12.0; members on the yard beside it had no line to him and melee failed silently; any
  member damage, procs included, kept resetting the 12 s wait, so nothing fired). (1) Any fighter (`cfg.mobs`, not a
  runner) whose floor is more than `perch_dz` (4) above (or, live 2026-12-16, below) the floor of the nearest living member on its hate list
  within `near`, with no such member on its own floor, for `perch_seconds` (3), is put on that member's floor at
  his spot (its spawn point if he stands more than `max_plausible` off its spawn z); damage taken is not asked;
  logged `regrounded ... why=perched to=`, and a second move within `leash_seconds` brings the leash. (2) "Fought"
  (the `hit_seconds` exemption of the grounding, stuck and bring rules) counts only a hitter (member or pet) within
  `melee` (25) of it across the ground: a proc, DoT or bolt from further off never holds the guard. (3) A placed
  fighter (not of `adds.bring_kinds`) with an empty hate list, off its spawn point by more than `home_radius` for
  `return_seconds` (6), is put back on it (`returned_home kind= from=`), wherever it stopped.
- **Roster floor**: active members < min roster (cfg.min_roster, or cfg.test.min_roster in test) → `fail("too few left")`.
- **Disconnect / leaving**: an active member not in the zone becomes `linkdead` with `dc_at`; back in zone before
  `cfg.disconnect_seconds` → `active` again (moved to the rally pad on `enter_zone`); after it → `retired`.
  `exo retire` does it voluntarily. Leadership passes to another active member in zone if the leader is not active,
  and returns to the launch's leader (`first_leader_id`) when they are active and here again (log `leader why=returned`).
  **Arrival grace**: for `cfg.arrival_grace` (45) s after the launch a member never yet seen in the instance is
  "arriving": no linkdead sweep, no leadership change, no messages.
  A linkdead member is waited for at the exit until the Way Out closes (then left behind); a retired one is not.
- **Zone lines**: `player_event("zone")` returns -1 while the run is not over (message: withdraw through the
  status link `exo retire`, then the hub brings you out). After over: allow.
- **Doors**: `player_event("click_door")`: the lock door (`spots.lock_door`) is blocked until checkpoint `lock`.
- **Finish** (`exo.finish`, called by stages when the exit settles): rating via `pay.rating`, `pay.settle`,
  records, titles, summary to everyone, report flush, `over`. Instance timer set to 180 s; zone lines open.
- **Fail**: depop event NPCs, `pay.settle` (banked marks only, no multipliers), summary, report flush, `over`,
  instance timer 120 s.
- **Status** (`exo status`): objective for the stage (from `stages.status_lines`), time left, alarm, where Venril
  is and how long until he comes (from `director.status_lines`), rescues left, names of members who are dead/linkdead/missing from the exit
  circle, and the links currently usable by this character.
- **GM/test commands** (only `exo.is_gm(client)` and `R.test`): `exo gm stage <name>` (jump: kill/depop current stage
  mobs, set flags as if done, grant the checkpoints skipped), `exo gm alarm <n>` (set), `exo gm clock <seconds left>`,
  `exo gm dps <n>` (inject the sample result as raid DPS and lock), `exo gm members <n>` (size_override),
  `exo gm kill` (kill every live event NPC with `npc:Kill()` or lethal damage credited to the GM),
  `exo gm dc <name>` (mark a member linkdead now), `exo gm rescue <n>` (set rescues left), `exo gm save` / `exo gm load`
  (force a persistence round trip: `R = nil` then load), `exo gm report` (flush the report), `exo gm scale <x>`
  (staging only: the run's time scale, 0.05-4; STATE ends ` scale=<x>`), `exo gm venril slack <x>` (staging only:
  his schedule × x in any run, gm and live included (the command flags the run assisted); test runs start at
  `test.venril_slack` 2.0, an unassisted live run never has it), `exo gm venril off|on`
  (off: he only watches), `exo gm stats` (the scoreboard: any GM, no run needed; also at the hub's Shade of the Seal, where only
  the exact words `exo open`, `exo gm`, `exo test` switch `exo_mode`). `exo gm state` prints `VENRIL due=A:..,B:..,C:..,D:.. mode= floor=` before the STATE line, which
  ends ` venril=<watch|warn|hunt>:<section> next=<s or -> scale=<x>`.

### Report (`exodus_report.lua`)

`report.log(R, t, event, fields)` appends `"<seconds since launch> <event> k=v k=v"` to `R.report` (in memory, part
of saved state, capped at 400 lines); `report.flush(R)` writes it joined by `\n` to `exo_report_<run_key>` and sets
`exo_report_last`. Core logs at least: launch (roster, difficulty, mode), seal, sample (bins, D_raw, D, clamp, H, E,
calibration), every stage change with its duration, each alarm change with reason, each herald outcome, each
death/rescue/retire/linkdead, a `hits` line per stage and damage class (`hits`, `total_pct`, `avg_pct`,
`largest_pct` of the victims' max HP; scale keeps the counters in `R.capstats[stage][class]`), every special
(`special name=... `, `special_end name=... why=...`), each elite kill (`kill kind= tag= stage= fight=` seconds from
its first damage taken (its first engagement if it never took any), `fight_after_lock=` for Veyr (his `fight` includes the sample), `max_hp=` at death = D × focus,
`focus=` the design seconds, `dealt=` the raid's damage to it after the lock, `clock=` its fight seconds (from
its first damage taken), `active=`, `engaged=` its engaged time and `dps=` dealt / engaged, `aggro=`
seconds from its first engagement; dps is never max HP / time), each checkpoint bank, the result, rating and each
character's marks.

## Scale (`exodus_scale.lua`)

Pure: `scale.middle_two(bins, bin_seconds)` (sort, average the middle two, per second) ·
`scale.clamp(raw, ref_total, low_pct, high_pct)` · `scale.median(list)` · `scale.bracket(cfg, n)`.

Engine: `scale.begin(exo, R, veyr_npc)` sets Veyr `max_hp` to `sample.veyr_sample_hp` and full; `R.sample = { opened_at = nil, bins = {0,0,0,0} }`.
`scale.on_npc_damage(exo, R, e)` (Veyr only, while `R.D == nil`): attacker must be an active roster client or a pet
whose owner is one (`mob:GetOwner()` / `GetOwnerID()`; count once, to the owner); positive damage only; the first
eligible hit opens the window; damage goes to bin `floor((now - opened_at) / 5) + 1`. Because `now` has 1 s
resolution, bins are whole seconds [0,5) [5,10) [10,15) [15,20).
The sample's D is a raid dps: the 4 bins sorted, the middle two averaged (the median 5 s bin), / 5. The `sample`
log line shows the bins as `bins5s=`: each one a 5-SECOND TOTAL, not a dps, so a bin
reads 5x the D it gives.
`scale.tick(exo, R, now)`: when `now - opened_at >= sample.seconds` → compute `D_raw`; per character =
`D_raw / exo.n()`; below `floor_dps` → `exo.fail("void: no damage sample")`. Reference for the size bracket: if
set, `D = clamp(...)`, else `D = D_raw` and `R.calibration = true`. `H` = median `GetMaxHP()` of living members.
`R.E = pay.tier_for(cfg, D / exo.n())`. Then set Veyr `max_hp = D × focus` and full HP, apply his hit band, log,
tell the raid ("The castle has taken your measure."), `R.locked_at = now`. If Veyr is gone before the window
ends → `exo.fail("void: sample interrupted")` at once; if no member (or their pet) is on his hate list for
`sample.grace_seconds` (6) seconds in a row → the same void. During the sample (`R.D == nil`) a guaranteed hit on a
member never leaves them under `sample.min_hp_pct` (10) percent of max HP (clamped; at the floor it returns -1),
so the measurement can never cause a rescue.
`scale.apply(exo, R, npc, kind)`: `max_hp = D × mobs[kind].focus` (+ full HP), `min_hit/max_hit = H × band% ×
(heroic hit_mult)`, `attack_delay`; heralds get `min_hit = max_hit = 0`-equivalent (they never attack: also keep
them off hate-driven combat by making them flee along the lane, see director). Before `D` exists only Veyr spawns.
`scale.on_player_damage(exo, R, client, e)` → return value for `event_damage_taken` (player script). Damage
to members is GUARANTEED: a share of the victim's own max HP, whatever runes, AC, mitigation or resists made of
the hit. Engine facts it relies on (zone/attack.cpp, `Mob::CommonDamage` 4364+): an avoided hit (miss 0, block -1,
parry -2, riposte -3, dodge -4, invulnerable -5) never reaches the event (`if (damage > 0)` at 4423); a hit
fully absorbed by a melee rune arrives as DMG_RUNE -6 (ReduceDamage 4506) and by a spell rune as 0
(AffectMagicalDamage 4514), and both DO reach the event (4578); a return > 0 replaces the damage, < 0 zeroes it
(4596-4600), then SetHP and Death → `event_death` (the rescue path) as for any hit.
- Only for an active roster member; anything else returns 0 (the engine's number stands). Pets, mercs and
  non-members are never changed.
- Attacker in `R.mobs`: a damage shield → 0. A marked special (`R.special_hit[npc id]` with this member's char id,
  set by the director around its own `Damage()` call) → exactly its amount. An unmarked valid spell → 0. Otherwise
  melee: roll `cfg.damage.melee[mobs[kind].class]` (trash 4–7, elite 8–12, thane 10–15 percent, in basis points via
  `exo.rand`), × (1 + fixate bonus) for a Wake Hound's fixed member; heralds (`melee = false`) → 0.
- Attacker not an event mob, during Vor's Turncoat's Brand (see Specials): a member (or their pet) hitting another
  member — impossible in the engine outside PvP/duels (aggro.cpp:906-923), kept as a safety net: a branded member's
  hit → `charm.lash.pct` of the victim's max HP (share rules); a hit ON a branded member → -1.
- `scale.share(cfg, difficulty, max_hp, pct)` = `floor(max_hp × pct × heroic hit_mult / 100)`, at least 1, at most
  `damage.ceiling` (60) percent × heroic hit_mult: one hit never kills a member from full HP. Specials' percentages
  are capped at `damage.spell_max` (25) before the multiplier. Every landed share is counted in `R.capstats`.
- `scale.apply` still sets the NPCs' `min_hit`/`max_hit` from `H` × band (median), so pets and the client's own
  numbers look sane; members never take those numbers.

**The ratchet and catch-up** (`cfg.ratchet`, `cfg.catchup`). The sample only sets the first D (`R.D_sample`).
- Per second (core's npc `event_damage_taken` → `scale.on_fight_damage`): members' damage to event mobs; a second's
  raid damage is everything on elites plus the most-hit trash mob (splash on a pack is not counted twice).
  A hit is credited at most the HP the mob had (the event fires before `SetHP`, attack.cpp:4578-4602), only
  from active roster members and their pets; a GM kill (`exo gm kill`, `#kill`: `Mob::Kill` is `Death(this, 0, ...)`,
  mob.cpp:4777, no damage event) credits nothing, its kill line says `how=gm` and it never ratchets
  (`ratchet_skipped why=gm_kill`). Live raid test 2026-12-15 (18, scale 0.5): Orra's `dealt=220845437` in 32 s was
  real: her HP removed through two floors sums to 220.63M (34.48M + 141.16M + 44.99M), the rest overkill; the 17
  members are copies of the leader's character and were not yet hitting during the sample (65 damage packets in the
  20 s window, 54 a second at Orra; the leader dealt 73 percent of Veyr after the lock, 9 percent of Orra).
- **Evidence**: every per-second series is read held at its SECOND-highest second (`ratchet.clip_k` 2 and
  `catchup.clip_k` 2; `scale.clip_k`): one giant second is still not a rate, but an uneven fighter's real big
  seconds count. (Held at the `ratchet.evidence_seconds`-th highest instead, a solo who held back for Veyr's sample
  and then fought unevenly, big seconds, small seconds, pauses, was read at about 40 percent of his real rate, so
  no ratchet followed and Orra died in about 0.6x her design time.) One ratchet raises D at most `ratchet.max_step`
  (2) × unless the sustained rate carries it further (`ratchet_bounded`). That support is the SUSTAINED rate
  (`scale.sustained_rate`): the best mean over `scale.ratchet_window` = max(`window_seconds` (10, × time scale in
  test runs), `window_pct` (25) % of the scaled focus) contiguous engaged seconds (each held as above), a fight
  shorter than one window its mean, under `evidence_seconds` (5) seconds none (the k-th highest second alone let a
  cluster of five burst seconds carry it). The peak path reads the same window (`ratchet_peak ... window=`). The
  floor's raise rate is the 5th-highest (`evidence_seconds`) offered second of its LAST window (a burst earlier in
  the fight does not size it).
- An elite fight (Veyr after the lock, Orra, Vor, Iven, Thane; `R.fights[id]`, `scale.fight_second`). The
  ratchet reads the raid's damage to THAT elite per ACTIVE second (a second it took at least `correction.
  active_rate_pct` of its design rate), its first `ratchet.skip_seconds` active seconds (the opener) left out when
  it had skip + min_engaged of them: `D = max(D, that × share)` (0.9). (Counting every second of his clock, Veyr's
  kill included the seconds on the two sentries he calls at 50 percent and read 456k dps while Orra (no adds, same
  npc_types row: AC, resists, avoidance, special abilities all equal across the five elites, only size and attack
  delay differ) read 690k and died at 0.58-0.67× design.)
  Trash fought while no elite is pools in `R.trash_pool` and is judged when no trash is up, after `min_seconds`
  (15) × time_scale, at `trash_share` (0.6: openers and burst cooldowns land on short fights).
- `per_living` (on): D is kept for `R.D_living` = members at the lock (not retired); a spawn uses
  `scale.d_now` = D × members left now / D_living; a measure is converted per member left during the fight.
  The stored D goes down only by the downward correction (below). (Chosen from the lab: a 36 that lost 12 at
  the towers fell to Venril with D for 36; per member it escapes.)
- **Fight clock and engaged time.** The clock starts at the first second the elite takes at least
  `active_rate_pct` (10) percent of its design rate (a stray hit while the raid fights sentries does not start it:
  a clock started by any hit once read Vor clock=138 active=77); if `reset_quiet` (10) seconds in a row pass
  without an active second before `reset_dealt_pct` (5) percent of its max HP was dealt, the clock goes back to zero
  (`fight_clock_reset`). Every measure reads its ENGAGED time: the clock minus every whole quiet stretch (seconds
  under the active floor) of `correction.gap_seconds` (3) or more. Short pauses between a bursty raid's hits are
  fighting; a stop, or time on its adds, is not. (Measured on strict active seconds instead, live solo fights' clocks
  ran ~1.7x active and fights came out 1.1-2.2x design on the wall clock.) The design ratio, floor, catch-up
  projection, ratchet rate (damage per engaged second, opener left out), the correction (slow when engaged >
  `slow_mult` x design; its rate per engaged second) and the peak path's mis-size test all use it. Kill line:
  `clock=`, `active=`, `engaged=` (engaged time), `aggro=` (since its first engagement), `dps=` (dealt / engaged).
- **No compounding** (multiplying the current max once took Veyr's max 4.0M → 75M → 1.35B): a floor or catch-up
  sets max HP to the damage the raid already dealt it + the HP it should have left (the bar shows what is left of
  that), never the current max multiplied; one raise at most `catchup.raise_cap` (4) × the current max, at most
  `max_mult` × spawn HP for a catch-up, never past INT_MAX.
- **Downward correction** (`cfg.correction`; a live sample of 677,862 against a sustained 410-520k made every elite
  1.4-1.8× design and the clock ran out): at an elite's death, if its engaged time ran over `slow_mult` (1.25) × its
  scaled design, no floor or catch-up touched it, and its damage per engaged second, per member standing in those
  seconds, × D_living is under D: D = max(that, `floor_of_peak` (0.75) × `scale.confirmed_base`). **Confirmed D**:
  every elite records the D it was spawned at (`info.D_at`); one that dies (not a GM kill) within
  `ratchet.confirm_mult` (1.25) × its design on engaged time confirms it (`d_confirmed` log, `R.D_confirmed` = the
  highest). `confirmed_base` = max(D_confirmed, the sample's D). An unconfirmed raise (`R.D_open`, the D in force
  before any elite was fought at it) that the next elite's fight refutes (slow, corrected) is corrected all the way
  to that elite's rate (a raid test measured Iven at 1.86M at an open 4.04M: a floor of 0.75 × the highest D would
  have held D at 3.03M; it goes to 1.86M).
  Stops and time on its adds are in neither the time nor the rate, so standing around never lowers D. Logs
  `correction from= to= measured= peak= secs= design= active= engaged=` (`peak=` is the confirmed base).
  Pay: E and `pay.top_up` use `scale.pay_d` = max(the highest confirmed D, the sample's D, the open D). A raise
  refuted by the next elite stops paying; marks banked at a checkpoint are never taken back. An honest raid whose
  raises hold (confirmed, or the last one, never tested) is paid on its highest D; one whose raise was an over-read
  is paid on what it confirmed. Exploit bound: fighting slowly on purpose after a burst lowers D to the confirmed
  level and pay with it, so the burst buys at most the checkpoints banked while the raise was open (one stage);
  fighting slowly at a confirmed D lowers D by at most 25 percent, pay unchanged. `R.D_peak` is kept for logs and
  labs.
- Everything reads cumulative evidence, never a short window (live 2026-12-14: an honest opener runs ~3.3× the
  sampled D for ~8 s, sample 439k vs 1.48M after the lock; a 1-3 s window read it as a sandbag, and a floor that
  raised HP at second 0 made Veyr last 109 s vs 30). An elite's own average `avg = own damage /
  max(engaged secs, min_engaged)`; its focus clock is its engaged seconds (Veyr: from the lock). D ratchets only at
  an elite's death (and for the trash pool), never mid-fight: over the fight after its first `ratchet.skip_seconds`
  (8: the opener, left out as the sample leaves out its first bin) when it lasted long enough; and when a floor or
  catch-up fired and the fight ran at `missize_mult` (3) × its design rate or more (a mis-sized mob: a sandbagged
  sample), at its peak: the best `max(window_seconds 10, window_pct 25 % of scaled focus)` contiguous seconds,
  read AFTER the opener (`ratchet.skip_seconds`) when the fight is at least skip_seconds + window long, and also
  the raid's offered damage (hits as made, before the floor cut them; `f.off_hist`, each second held at the
  second-highest, per engaged second); the highest of peak, cumulative and offered is taken (`ratchet_peak
  cumulative= peak= offered= window=` log). (Against a sandbagged sample the floor cuts the real hits, so the
  damage the elite took reads low; reading only that, the uneven solo of the Evidence paragraph got no ratchet.)
  The peak is taken at `ratchet.peak_share` (1.0): it stands in for the sandbagged sample, and a sample carries no
  share (a share of 0.9 left the mock sandbagger at 0.82× the honest D, live 0.67×). Unit: an honest 3.3× opener
  never ratchets (D stays at the sample at focus 30, 60 and 120); a slow-start sandbag (D 18.4k, 6 s at 30k, then
  595k) gives D 595k at focus 30, 60 and 120.
- Catch-up (the early projection): from max(`start_pct` (20) percent of its focus, `min_seconds` (5)) on its
  clock, at most once per `every` (5) s, while it is above `max_hp_pct` (35) of its HP, once it has `min_active`
  (5) active seconds past its opener (`ratchet.skip_seconds`, at most `opener_pct` (15) percent of its focus): rate
  = its own damage per active second after the opener, each of those seconds held at the second-highest of them
  (`catchup.clip_k` 2), × active/clock seconds; if `clock + HP / rate` < `fast_pct` (75) percent of focus, HP rises
  to `(target_pct (90) percent of focus - clock) × rate` (max HP = dealt + the new HP, see No compounding;
  raise_cap). It has no "not under 50 percent HP" or "not past 60 percent of focus" guard: such guards blocked it
  exactly when it was needed. Unit profiles (`test_scale`): honest 3.3× D for 8 s then 0.9× D lives 24 s of 30
  (one floor), 46 of 60, 112 of 120 (no raise); steady 1.0× D: untouched; 1.5× and 2× the design rate at focus 30,
  60, 120: one raise, 0.90× focus.
- Catch-down (after a raise only): at most once per `every` s, once its engaged time covers one ratchet window,
  the rate of its last window seconds (each held at the second-highest) projects the rest of the fight; if
  `clock + HP / rate` > `catchup.slow_pct` (125) percent of focus (the clock under target_pct of focus, and that
  rate at most slow_pct percent of its design rate: a raid still far above it, as after an under-read sample,
  earned its raise),
  its HP is lowered to `(target_pct of focus - clock) × rate`, but never under `(target_pct of focus - clock) ×
  its design rate` nor under the HP it would have had with no raise (spawn HP - its damage taken): a raid that
  goes idle after a burst gains nothing. Logged `catchdown hp_from= hp_to= engaged= rate= max_hp=`. Reason: a
  solo's 13 s burst at 2.4× D read as the raid's rate, the raise was sized for it, and the fight then ran at
  0.97× D: 1.77× its design. Unit profiles: that burst (10, 13, 20 s) at focus 60 and 120 lands 0.92-1.23×.
  Known limit: at time scale 0.25 (focus 30) a burst of 10 s or more removes over 65 percent of the HP before
  the first check, so no raise comes and the fight lands 0.53-0.67× (the floor still holds it to half its focus).
- The floor, lethal protection only: before `min_fight_pct` (50) percent of its scaled focus, a member's hit that
  would kill it or leave it under `floor_pct` (3) percent of its spawn HP first adds rate × the seconds to that
  point (at least 1), at most once a second; rate = max(its design rate, the sustained rate of the raid's
  hits as made in its clock seconds (`scale.sustained` over them; under 5 seconds: what it took per second, at most
  `max_step` × design)), never the size of the triggering hit; a hit still lethal after that is cut (the event's
  replacement) to leave it at `floor_pct` (`floor ... hit= cut_to=`). Any other hit is untouched, at second 0 too. Sandbag profile (D 7.6k,
  real 595k, focus 30): three floors, Veyr lives 17 s, D at his death 595k. Veyr's first `sample.check_seconds`
  (5) after the lock: a D_raw under `sample.min_share` (25) percent of that rate logs `sandbag_suspected`.
- Lab (`lab: sandbagging`): idle through the sample (1.5 percent dps until the lock; at 0 the run is void), the
  drilled 36 still gets Veyr at 78 percent and Orra, Vor, Thane at 95-100 percent of the honest fight lengths,
  D_final within 1 percent, equal pay. Logs: `ratchet from= to= by=<kind|trash> living=`,
  `catchup kind= max_from= max_to= hp_pct= secs= rate=`; the raid is told "The castle takes your measure anew."
- E follows pay's D (`pay.tier_for(scale.pay_d / n)`); at settlement `pay.top_up` recomputes E from it and raises every
  member's bank to `checkpoints they banked × per_checkpoint(final E)` (never lowers it). The result line carries
  `D_sample=` and `D_final=`, the scoreboard `ratchets`.

## Riddle (`exodus_riddle.lua`), pure, no engine calls

`riddle.generate(rand)` (`rand(a, b)` integer RNG) → table with: `posts[1..3] = { office, crest }`,
`gesture_of[crest]`, `ask` (office), `answer = { post = n, gesture = "bow" | "kneel" | "salute" }`,
`clue_a` (text for reader one: the order of the offices by post), `clue_b` (text for reader two: enough to place
all three crests), `oath` (text shown at the lock: which crest takes which gesture, and which office is asked),
`hint` (one true fact that narrows it), `guided` (the explicit answer text). Offices Captain/Scribe/Warden, crests
Wolf/Moon/Thorn, gestures bow/kneel/salute. Clue wording must vary by draw (several templates: "X before Y before
Z", "X is not first; Y stands after Z", "Wolf in the middle; Moon before Thorn", ...) and **each pair of clues +
oath must determine exactly one answer**: the unit test enumerates all 6×6×6×3 = 648 draws, parses nothing (it
re-solves from the structured constraints the generator also returns as `constraints_a/b`), and asserts a unique
solution equal to `answer`. `riddle.check(r, post, gesture)` → bool.
`riddle.bell_generate(rand)` → `{ beats = {"long","short","short"}, rule = "reverse" | "invert" | "rotate", rule_text,
answer = {...}, options = { four distinct sequences incl. the answer } }`; `riddle.bell_check(b, option_index)`.

## Pay (`exodus_pay.lua`)

**What pays when** (code: `pay.bank`, `pay.top_up`, `pay.settle`, core `end_run`). Calibration: the raid's size
bracket has no `sample.reference_dps_per_char` (all three are nil today), so the sample is unclamped and
`R.calibration = true`.

| run | reference set | marks banked / paid | best times, titles |
|---|---|---|---|
| test (`exo test`) | either | yes (calibration does not stop a test run) | never (`pay.record` skips test) |
| gm (`exo gm`), pay on (default) | no: calibration | **0** (a calibration run banks nothing outside test) | only with `exo gm pay on` said and nothing else assisted |
| gm, pay on | yes | yes | only with `exo gm pay on` said and nothing else assisted |
| open (`exo open`) | no: calibration | **0** | yes when unassisted (a success with 0 marks) |
| open | yes | yes | yes when unassisted |
| any, `exo gm pay off` | either | 0, no claim, no last-run line | never |

`exo gm state`'s KNOBS line ends `calibration=yes|no marks=yes|no why=<reason>`: `no_reference_<bracket>`,
`reference_<bracket>`, `test_run_pays_calibration` or `pay_off` (before the sample, calibration is predicted
from the bracket). The result line carries `calibration=`. The checkpoints are `pay.checkpoints` (core banks
only those; `pay.checkpoint_stage` says which stage's end completes each). `exo_last_<char>` (the hub's last-run
line) is written only through `pay.set_last`, kept `pay.last_seconds` (30 days).

Pure: `pay.trash_hp(cfg, tier)`, `pay.tier_for(cfg, dps_per_char)` (highest tier 0..500 with
`trash_hp(tier) <= dps_per_char × kill_seconds`; 0 if none), `pay.per_checkpoint(E)` = `1 + floor(E / 10)`,
`pay.rating_of(facts)` (facts: `{ full_roster, guided, rescues_used, runner_escaped, bell, difficulty }` →
"bronze" | "silver" | "gold": Bronze = a clear; Silver = full starting roster finished (nobody retired) and no
guided answer; Gold = Silver + rescues_used <= gold_max_rescues + optional objective (Normal: no runner escaped;
Heroic: bell answered right)), `pay.settle_amount(cfg, bank, rating, difficulty, daily)` =
`floor(bank × rating_mult × (heroic and heroic_enabled and pay_mult or 1) × (daily and daily_enabled and daily_mult or 1))`.
Expected table (unit test): E 0/75/250/500 → per checkpoint 1/8/26/51; five checkpoints Bronze 5/40/130/255;
Silver 6/50/162/318; Gold 7/60/195/382; Heroic Gold (flags on) 11/90/292/573; first daily Heroic Gold 22/180/585/1147.

Engine: `pay.bank(exo, R, checkpoint)`: every banker (`pay.bankers`: every living member in the castle,
every member linkdead inside the return grace, every member already out through the Way Out; never a retired one;
each once per checkpoint, `R.bank_got`) gets `per_checkpoint(R.E or 0)` added to `R.bank[id]`,
told once ("Checkpoint: lock. Banked n Chronal Marks (run total m)."). Calibration runs bank 0 unless `R.test`.
`pay.settle(exo, R, success, rating)`: for each roster member with bank > 0: amount = success and member finished
(`pay.finished`: not retired: active, linkdead inside the grace, or out through the Way Out) →
`settle_amount`, else the plain bank. House claim-before-pay: if `exo_paid_<run_key>_<char>`
is set, skip; else set it first, then pay: in zone → `AddAlternateCurrencyValue(cfg.pay.currency_id, amount)` + message;
not in zone → add to `exo_claim_<char>` ("amount|text", no expiry; summing with an existing claim, the texts joined
with " + "), and the line plus "Hail the Shade of the Seal in The Void to collect it." is sent wherever
they are logged in (`eq.cross_zone_message_player_by_char_id`, zone/lua_general.cpp:2545; logged out: nothing
arrives, the Shade of the Seal tells them). The paid marker's TTL is `instance_seconds`, set at the settle, after the last save
of the run's state (same TTL): no saved state can outlive it, and the run end deletes the state anyway. Daily: first qualifying
clear in a rolling 24 h (`exo_daily_<char>`), only when `daily_enabled`.
`pay.claim(exo, client)` → pays and clears `exo_claim_<char>` (delete before paying), "Claimed n Chronal Marks from
the Shade of the Seal: <text>"; called by the hub on any hail, by the Shade's proximity box (event_spawn
`eq.set_proximity` ± `keeper_greet_radius`; event_enter greets a member with a pending claim or titles by name and
pays) and by core on `enter_zone`. `pay.record(exo, R, rating, seconds)` → personal + server best per difficulty and size
bracket (rating first, then time), returns true on a new server best. `pay.titles(exo, R, client, rating)`:
`escapee` on any clear, `unseen` on Heroic Gold (`CheckTitle` / `EnableTitleSet`). `pay.passport(client)` sets
`exo_passport_karnor_<char>`.

## Stages (`exodus_stages.lua`)

`stages.enter(exo, R, stage)` · `stages.tick(exo, R, now)` · `stages.on_say(exo, R, client, msg)` → true if handled ·
`stages.on_npc_death(exo, R, info, npc)` (info = the `R.mobs` entry) · `stages.status_lines(exo, R, client)` →
list of strings (objective + this character's usable links) · `stages.prompts(exo, R, now)` (proximity prompts:
a member within range of a usable prop gets its link, at most once per 15 s per prop).

- **captains**: Veyr spawns at the seal touch (core). First every living member is made whole: `Heal()`
  (Mob::RestoreHealth), `SetMana(GetMaxMana())`, `SetEndurance(GetMaxEndurance())`, `BuffFadeDetrimental()`,
  and any Exodus effect left over ends (`director.end_effects`); logged `refresh members=n`. On Veyr's death (after `R.D` exists) the chamber guard, then Orra at
  `spots.orra`. Each captain's death gives one clue fragment: Veyr's `clue_a` to reader one, Orra's `clue_b` to
  reader two: the two living members highest on that captain's hate list who are different characters (fallback:
  any two living members; in a one-character test both go to the same character). On Orra's death →
  `exo.set_stage("lock")`.
- **lock**: `R.riddle` generated at stage `captains` entry (so facts survive a reload). Entering `lock`: spawn the
  three posts (named with their numeral), show the oath to everyone near, readers get their fragments again.
  The responder (any active member who is not a reader, when the roster has 3+; otherwise anyone) answers near any
  post with `exo answer <post> <gesture>` (links are offered as a 3×3 grid in the status and prompt). Wrong:
  `add_alarm(lock.wrong_alarm)`, 10 s lockout for everyone, facts unchanged. Free hint link after `hint_seconds`;
  after `guided_seconds` an `exo guide` link whose text states the cost ("caps the rating at Silver") and needs a
  second click to confirm. A reader who retires/linkdeads: their fragment is re-sent to another active member.
  Links are bound: `exo answer` carries a nonce stored in `R.riddle.nonce` (changes after each wrong answer);
  stale or repeated clicks are ignored without penalty. Right → open the lock door (find the door by id and open
  it: check `lua_door.cpp` / entity list for the binding; the click block lifts with checkpoint `lock`),
  `exo.set_stage("towers")`. Where the door is: door 26 stands at -599.55, -29.8, z 14.0 (heading 256),
  about 160 units east of the chamber (seal -745, -100; arrival -739, -111) through the walls, on the passage
  toward the post-lock rally pad (-514, -22, about 86 further east). It is NOT in the oath chamber. The player text
  says so: on the right answer "Far down the passage east of the chamber, the lock on the tower door turns"; a
  click on the shut door "the oath in Venril's chamber is still unanswered"; the lock-stage waves "burst into the
  chamber" (they spawn at post II, not at the door).
- **captains (between)**: Veyr's death brings the chamber guard (`waves.chamber`); Orra spawns when it is down.
- **lock (waves)**: every `waves.lock.every` s until the oath is answered, a sentry wave ("Sentries try the door").
  Small groups, the same rule as the towers and the winch: one member is reserved as the oath's reader, so a wave
  comes only when `stages.free_members(1) > 0` and is sized for those free members; a solo never gets one
  (`wave_skipped name=lock free=0` each time), a duo does.
- **towers**: entering: spawn two sentries (`tower_sentries`), Vor at `spots.vor`, two standards (props); a wave
  every `waves.towers.every` s until they burn. The standards are HELD: an operator near a standard says
  `exo channel west|east`; while held (still, unharmed, alive, present: a hit or a step breaks the hold) a standard's
  fill rises 1 per second, but only while the other side is held too or was held within `towers.sync_seconds` (5)
  (or is already full). A break keeps the fill; an unattended standard loses `decay_per_second` (0.2). Full at
  `hold_seconds` (90) × time scale. Both full and Jailer Vor dead (`need_vor`) → passed. Two different characters
  (test mode with one living character: one may hold both, `test.solo_channels`, sync `test.tower_sync_seconds`;
  test or gm mode under `min_roster` living: the wider sync only; a test run of a real roster plays the real
  rules: under the solo rules 18 in test mode filled each side on its own, one completing in 2 s from a fill of
  43/45 kept from eight broken channels). Heroic: then the bell riddle
  (`riddle.bell_generate`): any active member near a standard answers `exo bell <n>` within `bell.seconds`; a miss
  or expiry: `add_alarm(bell.alarm)` once and `flags.bell = false`; right: `flags.bell = true`. Then
  `set_stage("winch")`.
- **winch** (player-facing: **the Gate Pikes** and **the Warding Ring**; internal keys are the winch names): the
  props are named for their models, signed off in game: npc 1210205 `the_Gate_Pikes` (a spear rack, race 534) and
  1210206 `the_Warding_Ring` (red spiked ring, race 426). Story: twelve pikes bar the gate chain and are worked
  loose one at a time (the 12 segments); Venril's ward holds the last one until someone at the far end of the
  bridge breaks the ring as the last pike is drawn (the sync rule below). Internal names are the winch ones, which
  tests, the report checker and the driver use: stage `winch`, kinds and tags `winch`/`lever`,
  `R.winch`, log events `winch_segment`/`winch_break`/`winch_done`/`lever`/`lever_miss`, STATE fields, the
  `winch` checkpoint and stage budget. Commands: `exo pikes` (also `exo pike`, and `exo winch` unlisted) works a
  pike loose; `exo ring` / `exo break` (and `exo lever` unlisted) breaks the ring; `exo draw` works a pike loose
  and, once the ring is broken, draws the last pike (= `exo confirm`, which still works). `exo gm visit pikes|ring`
  (aliases `winch|lever`). Rules: entering: spawn the pikes; runner two starts (director). An operator near the
  pikes starts `exo pikes`: one `segment_seconds` (10) × time scale segment (same break rules; a broken segment
  does not count; anyone can do the next). A wave comes every `waves.winch.every_segments` (2) segments and jams
  the pikes (no segment starts) until it is cleared. The rear sentry at progress 0; the cantors (director's
  rule). At 12 segments (`far_at` 120): the far sentry and the ring. Then a scout near the ring breaks it; within
  `lever_confirm_seconds` another member near the pikes draws the last pike (test: same character allowed, longer
  window). A miss keeps all segments; the ring knits whole and can be broken again. Success → `set_stage("gate")`.
- **gate**: entering: runner three starts (director), then spawn Thane (`spots.thane`), plus an Oathguard if
  alarm >= guard_at (director does it on the threshold too, once). Thane's death → checkpoint `thane`,
  `set_stage("exit")`.
- **exit** (the Way Out, after the rift's end-of-run portal; no rift code is used): entering spawns npc
  1210207 `the_Way_Out` (the look of the rift's Rift_Portal: race 329, gender 2, size 12, on the prop template)
  at `spots.exit`, open for `exit.open_seconds` (120: at 60 the skill lab's learning raids, which regroup after each stage, reached it closed) × time scale in test runs, never past the deadline
  (`R.exit.closes_at`; 10 s before it closes a warning). Vague text: an emote when it opens ("The Way Out opens
  beyond the Dreadlands gate."), no instruction. A member who is active and alive within `exit.radius` / `exit.z`
  of it hails it (NPC say "hail") or says `exo leave` (a saylink is offered beside it; headless members can say
  it): `R.roster[id].escaped` is set (status stays active), "<name> steps through the Way Out.", their
  `exo_active_` marker is cleared and they are moved to the hub (`cfg.hub`, as `exo retire` does). On the
  deadline's own second it refuses (the clock wins). Settle: once no member is left who could still follow
  (nobody active, alive and in the castle, and nobody linkdead), or when it closes. The last one out settles
  before being moved, so they are paid and titled in person; anyone already out is paid by a claim (the Shade of
  the Seal pays it on hail, as for any member away at the end) and their titles wait in `exo_titles_<id>` and are granted
  with the claim; the passport is set by character id. Once the exit opens the 90 s return grace stops
  counting; when it closes, a member still linkdead is carried out (`m.escaped`, `m.carried`; finished, paid by
  claim, titles waiting) and every other member not out and not retired is
  left behind (`retire(id, "left behind")`: banked marks kept, the clear lost, rating not full roster), "The Way
  Out closes. Left behind: ...". With nobody out the run fails `time ran out`; otherwise checkpoint `exit`,
  `exo.finish()` (the usual rating and pay). Member rules: dead with a rescue: dragged to the rally pad, can still
  walk out while it is open; a real death retires them and never blocks the settle; with members out
  and nobody alive left, core settles at once (no wipe); linkdead: waited for until it closes, then left behind;
  out members are never marked linkdead by the sweep, pass the zone-line block, and on re-entering the castle are
  told they are already out; `exo retire` is refused to them. `exit.proximity_counts = true` (default false)
  adds the proximity rule beside it: every member active or linkdead (not out) alive inside the circle for
  `hold_seconds` consecutive ticks finishes the run (nobody left behind), with the "Missing:" names. `exo gm
  visit exit` views it (and puts it up if it is not there yet). The props show "[56 WAR]" in Hailstone (INSTALL
  known limits).

## Director (`exodus_director.lua`)

`director.on_stage(exo, R, stage)` · `director.tick(exo, R, now)` · `director.on_alarm(exo, R, old, new)` ·
`director.on_npc_spawn(exo, R, info, npc)` · `director.on_npc_death(exo, R, info, npc)` ·
`director.status_lines(exo, R)`.

- **Picks**: at stage `captains` entry choose per run one herald lane per runner (1 or 2) and one cantor pad;
  store in `R.director.picks`, log and announce at the relevant time.
- **Heralds** (runners): three, started by: lock opened (stage `towers` entry), stage `winch` entry, stage `gate`
  entry. A herald spawns at the lane's `from`, runs to `to` (`npc:MoveTo(x, y, z, h, true)` or `RunTo`: verify;
  it must not fight back: no hit band, and re-issue the move each tick if it stopped), and must die within
  `herald.seconds`. Reaching `to` or the timeout = escaped: depop, `add_alarm(herald.alarm, "herald")`,
  `flags.runner_escaped = true`. Killed in time: announce. If its distance to `to` has not shrunk for 6 s (stuck),
  it stays put and "signals": the same 20 s clock applies. Snare/root slow it but never extend the clock.
  At its post it stays there: one that runs on past it is put back and stopped (`herald_held`). The gate lane's
  posts (164, 2 and 179, 41) lie near Thane on purpose: chasing the herald into his range can pull him, a fair trap.
  (164, 2 replaced 180, -2, which lay under a stair: the herald ran on to 183, -18, off the map's floor by a wall.)
- **Alarm thresholds** (each once, in `R.alarm_fired`): 25 → one Hollow Patrol at the current stage's approach
  (`adds.approach`; a stage without one: an add pad of the raid's section) (deferred while stage is `lock`: fires when it ends); 50 → Huntmaster Iven likewise (at most one
  patrol and one elite alive at once: otherwise queue); 75 → Oathguard beside Thane (now if Thane is up, else when he
  spawns); 100 (`venril_at`) → every Venril due not yet passed comes `alarm_hurry` (120) s sooner (once).
- **Herald reinforcements**: an escaped herald also brings `reinforce.per_living` → 1 patrol per 6 living (1..6) at
  the current stage's approach (`adds.approach`:
  `reinforce count= section= at=x,y`; `R.flags.heralds_escaped`).
- **Add pads**: every wave and hound wave picks one of its section's two `cfg.add_pads` at random.
- **Adds come to the raid** (otherwise three reinforcement patrols spawned on a B pad while the raid fought Vor,
  stood there, and the raid walked back into B for them, making B overdue): every add of
  `adds.bring_kinds` (sentry, patrol, hound, Iven, Oathguard) starts with all living members on its hate list, the
  NEAREST on top; Veyr (the seal's sample), Orra and the cantors: one at random. `adds.wait_kinds` (Vor, Thane),
  the stages' placed elites, get no hate at spawn and wait on their spot until a member engages them (live 2026-12-15: the raid-wide hate at towers start sent Vor after a member 470
  units off, onto a block by herald post 1). One that has had no living member within `adds.reach` (40) for
  `adds.bring_seconds` (12, × time scale) and took no member damage in `ground.hit_seconds` is `GMMove`d to
  `adds.bring_dist` (15) from the nearest living member, on its own side, its hate kept (re-aggroed if the engine
  dropped it: `npc_aggro_max_dist` 600 for karnor v62); logged `add_brought kind= tag= from= times=`. The raid is
  never expected to walk back for an add. (In a raid test's approach records, chamber wave sentries were fought
  at -745, -92, beside the raid, 20+ from their pads: they converge on their own; tower-stage patrols were fought
  where they spawned or ~35 from it, 80-100 from the raid.)
- **Wave cap and clear** (without a cap a raid test had ~20 tower sentries alive by the winch, 290 s to clear):
  a repeating wave (`waves.lock/towers/winch.cap`, 4) never has more than cap of its sentries alive: one due at the
  cap waits (`wave_held`, retried each tick; a partial wave fills up to the cap). With `waves.clear_on_bank` a
  stage's leftover wave sentries depop when its checkpoint banks (`wave_cleared name= count=`).
- **Venril Sathir** (npc 1210221, kind `venril`: Karnor's #Venril_Sathir model on the prop template, never
  damaged, tanked or controlled). Always visible:
  - Staging: in his chamber beside the seal. Each stage: he stands at `venril.watch[stage]` (a vantage on verified
    ground; `GMMove` with the heading toward that stage's working spot `visit.work[stage]`, computed from the two
    points, every stage checked: staging 256, captains 162, lock 370, towers 120, winch 384, gate 385, exit 129;
    `FaceTarget` would turn him to one member, his back to the work), "Venril Sathir watches from <place>." That
    heading is only his first frame (a stage's working spot can be off where the fights are: at the captains it is
    the arrival pad, while the fights are at Veyr, then Orra). While watching or warning he faces the centre of the
    raid, the mean x/y of `exo.living_clients()` (active, alive, in the zone), never one member, re-aimed every
    `venril.face_every` (3) s and only when the bearing moved more than `face_min_deg` (5) degrees (`GMMove` in place
    with the new heading). With nobody living in the zone he takes the vantage heading. While hunting he also faces
    the raid.
  - Stage work (the towers' herald posts, x -436 / -433, and the yard west of -330 are in section B, due 780 s at
    full length; without this rule Venril hunted all 18 of a raid test there at the towers while they fought Vor on
    pace): `venril.stage_work` names each stage's required-work spots (captains: arrive, seal, Veyr, Orra; lock:
    posts; towers: standards, Vor, tower sentries, herald lane 1's start posts; winch: winch, lever, cantor pads,
    lane 2's posts; gate: Thane, oathguard, lane 3's posts; exit: the Way Out). A stage's own section is the first
    whose `through` is that stage or later (captains, lock: A; towers: C; winch, gate, exit: D). A section holding a
    later stage's work takes that stage's own section's due time, after the jitter (`director.due_floors`): B = C.
    And the current stage's working sections are never hunted (time or stragglers) while the stage is within its
    own section's due time (`director.stage_protects`). The move grace still applies. Normal at full length: A 702,
    B 1080 (780 by its own budgets), C 1080, D 2016.
  - Schedule (seal): section S is due at `director.venril_enter` = (stage budgets through
    `venril.sections[S].through` + `plus`) × `slack` (or a `venril.enter` override), × a seeded ±`jitter_pct`
    (5), × (1 - `director.heroic_earlier(cfg, n)`/100) on Heroic (`heroic_earlier_pct`, 18 (lab: drilled Heroic 18 /
    36 clear 60 / 73 percent; at 15 ~90 cleared, at 25 0), + `heroic_earlier_per12_pct`
    per 12 members above `heroic_earlier_from` = 18), / `difficulty_dial`, × the time scale. Shown only in
    `exo gm state`. Taunts at `taunt_at` (50, 80) percent of the raid's section's time.
  - When the raid's section is due, or a member has been behind the raid's section for `straggler_seconds` (10)
    and he watches within one section of them: 20 s zone-wide marquee warning, then he descends on that
    section's pad (empty by then → he withdraws to watch). The move grace (`venril.move_grace` 60 × time scale):
    when the section's stage (`sections[S].through`: its checkpoint time, `R.checkpoint_at`) was completed by the
    section's due time, he never descends before completion + move_grace; the warning still comes at the due time
    (the later of it and the stage's completion) and says the longer wait. A stage still open at the due time gets
    no grace: a slow raid is hunted at the due time. (Without the grace, a raid test at scale 0.5 finished the
    towers at 450, on budget, with C due at 540 − 10 percent jitter = 487, and was hunted at 503 with all 18 still
    in C.) A stage completed during its section's "time" warning, before the descent, gets the same grace (the
    descent moves to completion + move_grace, re-announced, `venril_warn ... grace=yes`). Stragglers' warnings
    keep it too, and a straggler is prey only once his own section is due (live 2026-12-16: one member lingering
    in C 25 s after the towers were done, C not due for 70 s more, was warned on and hunted; the raid wiped). A
    stragglers' hunt holds the stragglers only: the members in the section at his descent (`V.prey`) take Dominion,
    count for it (an empty hunt ends when none of them is left there) and die to him there; nobody who steps in
    later is struck, and it brings no hounds (`venril_hunt ... why=stragglers`). The rally pad after the towers is
    the pikes (-108, 20, D), not Vor's yard in C (a rescued member landed a straggler); every stage's work spot,
    rally pad and approach lie in its own working sections (test_director). **D is spared by Thane's death** (`venril.sections.D.spared_by = "thane"`; live 2026-12-16:
    Thane down with 464 s left, D hunted 3 s later on a warning from before his death, 14 of 16 lost at the Way
    Out): once that checkpoint is banked he never warns on or hunts D; a pending warning is called off
    (`venril_skip section=D why=thane_dead`), a hunt there breaks off (`venril_recall section=D why=thane_dead
    hounds=N`: the section's hounds depopped, the ramp reset, back to the stage's vantage). The Way Out's close
    timer and the main clock are the only pressure at the exit. (A GM-forced hunt is not called off.) Dominion (checked in a raid test): each tick is exactly its ramp
    share of the victim's own max HP, one per `every` per victim (21,583 / 34,532 / 47,482 / 60,432 / 73,382 = 25 /
    40 / 55 / 70 / 85 percent of 86,332); the death line's `through=` is the kill-through number (HP left + a full
    max HP, so the engine's death fires; e.g. 118532), `amount=` the tick's own share. Hunting: one Wake Hound wave per section
    (`hounds.base + floor(n / per_chars)`), and **Venril's Dominion** every 3 s to every living member in his
    section (a special: guaranteed, spell class). It **ramps per member**: 25 percent of max HP, then +`ramp_pct`
    (15) for each consecutive tick that member takes (25, 40, 55, 70, 85, 100; above the usual spell cap it lands
    exact, times the heroic multiplier), reset only after `reset_seconds` (20) without a tick; the victim is told
    "Venril's Dominion tightens: N percent." Healing cannot be blocked, so the ramp is what makes him wipe the raid
    he catches: nobody outlives about 15 s in his hunted section (lab-asserted). He never
    moves backwards (`floor`). When his section empties he follows: watches the raid's new section if it still
    has time, else warns and hunts again.
  - Rescues: the rally choice skips a pad in his section (the next pad ahead; none ahead → a real death). The
    `rescue` line logs `rally=` (the pad used) and `unlocked=` (the last pad unlocked).
  - His deaths: judged at `event_death` (where and when the member fell; the body has moved by death_complete):
    Dominion struck them this second, or they fell in the section he hunts. Such a final death logs
    `death by=venril final=yes`, counts `venril_kills` and sets `caught_by_venril`. The run's cause is `venril`
    when the last member to fall was his, or he was hunting the raid's section when the run ended.
  - Vantages (`venril.watch`, one `{ x, y, z, heading }` line per stage, from the live collision-mesh probe; none
    on a spawn, wave, add or rally pad): staging -739,-51 · captains -748,-107 (the probe's -739,-111 is the arrival,
    rally and add pad: moved 10 units toward Veyr) · lock -731,-97 (sees posts I and II) · towers -290,23 (sees the
    west standard and Vor: live LOS 2026-12-14, -288,20 had none; the east is walled off: `venril.watch_lines.towers` says his voice carries) · winch
    -44,20,5.3 · gate 226,19,4.6 · exit 180,20. **Each needs an in-game line-of-sight check** from where the raid
    works. Oath post III stands at -754, -70 (`spots.posts[3]`; -733,-118 is inside the south wall).
- **Waves** (`cfg.waves`): a wave costs about `focus_total` seconds of raid damage at any size: count =
  ceil(living / per_living) (1..max), each `max(min_focus, focus_total / count)` s of focus (`exo.spawn(..., focus)`).
  chamber guard between Veyr and Orra (Orra comes when it is down); lock every 30 s until the oath is answered;
  towers every 45 s until both standards burn; winch every 2 segments (it jams the winch until cleared).
- **Specials** (all numbers in `cfg.specials`; from `director.tick`; schedules in `R.director.specials[entity id]`,
  counted from the mob's engagement = first tick it has a hate target; effects on members in
  `R.director.effects` = `burn`, `bleed`, `charm`, `snare` by char id and `fixate` by hound entity id). A special
  hit is `strike()`: `R.special_hit[npc id] = { char_id, amount, class }`, then
  `target:Damage(npc, amount, spell_id, 24, false[, -1, true for a damage-over-time tick])`, then the mark is
  cleared; the player event returns the exact amount. A dead, stunned or mezzed caster skips (a skipped warning
  skips the landing). Warned specials pick at the warning (marquee or raid tell + a tell to the victim + a
  cosmetic `SendBeginCast`) and land on that member if still standing; a rescue clears the mark. Visuals:
  `SendSpellEffect(spellanim)` of the named spell on the victim (packets only, no spell effect).
  1. **Cinder Writ** (Orra): at 6 then every 10 s, 2 s warning, top-hate member; spell band (15–20 percent, max 25),
     then a burn of 4 percent every 3 s for 12 s (refreshed by the next writ, never stacked). Below 50 percent HP
     each writ strikes `half_targets` (2): the marked member and a random other.
  2. **Mending Chant** (Ash Cantor): at 4 then every 8 s, announced; unless the cantor is stunned or mezzed when it
     is due, every living event fighter within 60 (not heralds, not Veyr during his sample) regains 25 percent of
     its own max HP. Cantors: 1 + floor(n / 18) (max 3), at 40 s of winch progress, 10 s earlier per 12 members
     (at least 10).
  3. **Frost Writ** (Ash Cantor): at 3 then every 8 s, 2 s warning, a member not channelling or winching (checked at
     the warning and again at landing); spell band hit plus a real snare buff (spell 22717, SE_MovementSpeed -40,
     resist type none) kept on by the script for 8 s and faded with `BuffFadeBySpellID`.
  4. **Turncoat's Brand** (Jailer Vor): at 10 then every 30 s, 2 s warning: the raid line names the victims and
     each victim gets a personal marquee "You are branded: get away from your friends!". `charm_count` =
     ceil(living / 12), 1..6, never all of the living; fewer than 2 living → skipped and logged
     (`special name=charm skipped=solo`). Not his top-hate member if enough others; never one already branded.
     For 15 s each branded member is an aura: every 3 s, the first tick 3 s after the brand lands (5 ticks),
     EVERY living, unbranded member within 20 of them takes 10 percent of their OWN max HP (a hit from Vor:
     same death/rescue path, ceiling and Heroic multiplier as every special; near two branded members, a hit
     from each; all brands together take at most `lash.tick_cap_pct` (35 Normal, 50 Heroic) percent of
     a victim's max HP per tick). A member hit is told once per brand ("<Name>'s brand burns you: move away!"); each tick is
     logged (`special name=charm_tick branded=... tick=n hit=k`); the branded member is told when it ends.
     A real charm of a player is impossible on this server (`SE_Charm` in `spell_effects.cpp:811-923` is
     wrapped in `if (!IsClient())`; Lua has no client `AI_Start`), so nothing of the member's own state is
     touched: they keep their controls, hate lists and pet. Ends after 15 s, on Vor's death, the member's
     rescue or death, a stage change, the run's end and a resume.
  5. **Hunter's Mark** (Iven): on engagement and every 20 s one more living, unmarked member (at most 3 at once)
     bleeds 5 percent every 3 s until Iven dies (or the member is rescued or falls).
  6. **Fixate** (Wake Hound): each hound fixes on one living member (told), held on top of its hate list every
     second (`AddToHateList(c, top + 1000)`, `SetTarget`), re-picked when the member falls or is rescued; that
     member takes 50 percent more from that hound.
  7. **Judgment** (Thane): at 12 then every 18 s, 3 s marquee warning on a member (the first random, then top hate;
     the member also gets a personal marquee "Stand with your friends!"); shared by N members within 15:
     max(40 / N, 6) percent each; ALONE (more than one living) 100 percent (an exact share: a deliberate one-shot
     the rescue pool catches).
  8. **Gate Shockwave** (Thane, phase 2: below 66 percent): first 25 s after he drops below 66, then every 25 s,
     2 s warning; 12 percent to every living member within 20 of him, and `DoKnockback(thane, 15, 4)`.
     Thane's phases: 100-66 melee + judgment; 66-33 + shockwave + `thane_call` (2 sentries at 66); 33-0 last stand.
  **Enrage** (Thane, `specials.enrage`): 540 s (× time scale) after Thane's first engagement in the gate stage
     (`R.director.thane.engaged_at`: the first controller tick he has anyone on his hate list; he spawns when the
     gate stage starts, so a raid that pulls him on arrival enrages him 540 s after the stage start). It is NOT
     his fight clock (scale's clock starts at his first damage taken). Melee band × 2 (scale) and shockwave
     cadence × 0.5; kept across a resume.
  **Veyr's call** (after the lock): two sentries at 50 percent HP, once per run.
  **True damage text**: every special and DoT tick tells the victim the real amount ("Cinder Writ hits you for
     16,152."), as the engine's combat text showed the replaced number. No per-swing melee text.
  9. **Last Stand** (Thane): at or below 33 percent HP his attack delay drops 30 percent
     (`ModifyNPCStat("attack_delay")`), announced once (`R.director.last_stand`), re-applied to a resumed Thane.
  `iron_call` (Vor, Iven): at `at` seconds of engagement announce a `rally`-second rally; unless the NPC is stunned at
  any tick of the rally (`npc:IsStunned()`), spawn one sentry beside it (once per NPC). `thane_call`: once when
  Thane's HP ratio <= 66: two sentries. Every effect ends with its source's death, the member's rescue or fall, its
  time, the run's end (`director.end_effects`, core) and a resume (core calls it before depopping).
- New event NPCs get `exo.aggro(npc)` unless they are heralds, props or the marker.

## Thin scripts

`quests/karnor/v62/player.lua`: `event_say`, `event_death`, `event_death_complete`, `event_damage_taken`,
`event_zone`, `event_click_door`, `event_enter_zone`, `event_disconnect` → `return exo.player_event("<name>", e)`.
`quests/karnor/v62/1210201.lua` (controller): `event_spawn` → `exo.controller_spawn(e)`; `event_timer` →
`exo.controller_timer(e)`. Every other event npc id: `event_spawn`, `event_death_complete`, `event_damage_taken`,
`event_combat`, `event_say` → `exo.npc_event(...)`.

## Small groups (2026-12-14)

Tower and winch waves are sized for the members free to fight them (`stages.free_members`): living (`exo gm
size`: its living share) minus the holders needed (2; 1 under the solo rules) or the winch's turner (1); with
nobody free no tower (winch) wave spawns at all in the stage (a solo or duo faces Vor and the heralds). Every wave
add and winch sentry starts with `waves.lure_hate` (1000) on the nearest living member not holding or turning.
A test run, or a GM-mode run down to one living member, may hold both standards (test sync) and pull and confirm
the lever alone. Scenario `small groups`: 1, 2, 3 and 6 reach the gate.

## Text and marks (2026-12-14)

Player text tells what happens, never what to do: learning the mechanics is the event. Every mechanic line is a
key in `exodus_text.T` with an explicit wording `x` (the instructive line) and a vague one `v`, or one shared
`s`. `cfg.text.hints = "vague"` (default) or `"explicit"`; a run's `exo gm hints` overrides it (`R.hints` ->
`text.run_mode`). Channels: all / all15 / marquee (raid-wide beats only: Venril stirs/descends, enrage; the
seal and the escape are core's own marquees) / me / me15 / mequee / emote / shout (from the source mob, zone-wide 263 / 262)
/ none. True-damage lines stay ("X hits you for N."), without percentages. `exo status` in vague: stage, clock,
the castle's mood, rescues, marks; Venril "watching / stirring / hunting".
Marks: a member marked by a mechanic carries a harmless icon (`cfg.marks`, ApplySpellBuff with a duration override;
-1 = until faded) for its duration: cinder_writ 5413, charm (brand) 24193, hunters_mark 5386, judgment 24194,
fixate 42072. All are detrimental, resisttype 0, with effect 254 or CHA +0, no cast text, recourse or nimbus.
`director.mark/unmark_member/tick_marks`. They are faded at the mechanic's end, on rescue, and by `end_effects`
(run end / resume).

## GM modes and tools (2026-12-14, see GM-TESTING.md)

Hub `exo gm` mode: only a GM launches; the GM's raid/group comes whatever their status, at least
`cfg.gm_min_roster` (1); members of a run may always hail/return/retire. In the run, `exo gm ...` answers GMs
only (any mode). Knobs live in R (reset per run): `size_override` (`exo.eff_living` scales waves, brands,
reinforcements by the living share of the pretend size), `dial` (-> `cfg.difficulty_dial`), `hints`, `pay`
(`off`: nothing banked/paid, no last/claim/passport/records/titles; stats mode=test), `pay_explicit`,
`venril_slack` / `venril_off` (any mode), `assisted`. Every command logs `gm who= cmd=`; all but
state/riddle/report/stats/help/pay set `R.assisted` (result `assisted=yes`, stats field). Best times and titles
only when `not assisted and (mode == "on" or pay_explicit)`. `director.gm_cast` / `gm_venril`; `exo gm reset`
deletes `exo_state_`, `exo_run_`, `exo_active_` and moves members to the hub.
`exo gm visit <prop>` stands the GM `cfg.visit.distance` (18) from the prop (`spots`; the door from
`FindDoor`), stepped back toward `cfg.visit.toward[...]`, facing it. `cfg.visit.from[prop] = { x, y, z }`
(keys seal post1 post2 post3 west east pikes ring door exit) is used when present: the GM stands there facing the
prop (the step-back put the GM inside the walls at the lock door, -616, -39, and against a wall at the west
standard). All ten are probed open floor (2026-12-15); `visit.aim.door` (-592.5, -29.8, 14.0) is faced instead of
the door's hinge position. The exit view (272, 18, 6.0; at 20 units the size-12 ring filled the view, its top
cropped) is 30 west of the_Way_Out (302, 18, 6.0), on the bridge line. Every visit move in the zone (props, venril
stops) puts the GM at the zone map's floor under x, y, + the player's standing offset 0.2 × size × 3.125 (size 6:
3.75; the towers yard floor 0.05 is /loc 3.8) (a constant lift of 4 left the GM floating at z 17.8 at the door:
the client does not settle after a move). The ray starts at spot z + `visit.ray_above` (3; the engine's own +1
taken off; from spot z + 11 the door read z 17.8), and a standing z more than `visit.max_off` (4) off the spot's z
is not used: the configured z, the reply saying "config; ground G rejected". No floor (no map: BEST_Z_INVALID
-99999): the configured z. `visit.lift` (0) on top. The reply gives the z and its source: "Viewing the door from
x, y, z Z (floor|config; spot z S) (heading H)". The keeper visit (another zone) keeps the configured z. Rescue,
rally and hub moves are unchanged.
`exo gm visit venril [stage]` goes to `cfg.visit.work[stage]`, facing `venril.watch[stage]`. A named stage
also calls `director.gm_show_venril` (test and gm-mode runs): `V.shown_until` holds him there for
`venril.force_hold`; there are no director ticks before the seal.
A forced `venril hunt` sets `V.forced_until` (+`force_hold`, 60 s). He holds the section even when it is
empty. After the hold, if the section is empty, he goes back to watching, with his floor as before the hunt.
In gm-mode runs the lone member is rescued like in test runs (`cfg.test.solo_rescue`).

## Hub NPC (`quests/thevoida/1210200.lua`)

Copy the Warden's structure. `exo_mode` gate (GM says `exo open`, `exo gm`, `exo test`, `exo status`). Hail:
pitch + links: `preview` (difficulty Normal/Heroic, roster that would go: raid or group members within
`party_range`, or solo in test; rescue pool; what it pays; the rules in five lines), `launch normal` / `launch
heroic` (leader only; roster within min/max (test: `cfg.test.min_roster`); nobody with an active run; writes
`exo_run_<inst>` = `difficulty|mode|leader_id|id:name:account,id:name:account,...`, sets `exo_active_<char>`, assigns
and moves everyone to `spots.arrive`), `return` (back to the last rally pad while the run is live; core moves them
on `enter_zone`), `retire`, `records`, `claim` (also automatic on hail: `pay.claim`). Must not `require` anything
that only exists inside the instance; it may `require("exodus_core")` for keys/helpers and `exodus_pay`.

## Tests (`test/`)

Run with `~/menagerie-tools/.venv-tests/bin/python test/run.py <file.lua>` (lupa, Lua 5.1; write `run.py` like
`rift/nemesis/test/run_sim.py`). `test/mock_eq.lua`: a mock world (see `rift/nemesis/test/sim.lua` for the idea)
that errors on any call to a function it does not define (no silent `__index` fallbacks), checks every
`Message` text for unescaped `%`, and provides controllable time. Unit tests for pure modules; scenario tests
drive the real modules through the mock.
