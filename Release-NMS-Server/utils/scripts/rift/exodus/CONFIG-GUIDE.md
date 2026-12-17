# Exodus: configuration guide

Every tuning number lives in `lua_modules/exodus_config.lua`. This guide lists each knob with its shipped value, what moving
it does, and when a change takes effect. It states only what the config comments, `SPEC.md`, `GM-TESTING.md` and the
code show; anything else is marked "unknown" or "not specified". Code references are to `lua_modules/` and
`quests/thevoida/1210200.lua` (the hub).

## How and when a change takes effect

- Edit the file in the source tree and deploy (`sh deploy_exodus.sh`), then `#reload quest` in game (the config header says
  "edit, then #reload quest"). No server restart is needed for config changes. A restart is needed only after the SQL
  (SQL header). Whether `#reload quest` reaches an instance zone that is already running a run is not specified in these
  files; the tests only show that a run is saved and resumed after a reload (SPEC "Persistence"). So treat every
  change as "apply between runs" unless the table says otherwise.
- The "When" column says where the code reads the value:
  - **Hub**: read by the Shade of the Seal script when a player speaks to it (after a reload).
  - **Launch**: read when the Shade of the Seal launches the instance and stored in the run. A run in progress keeps its old value.
  - **Seal**: read when the leader breaks the seal and stored in the run state (`deadline`, Venril's schedule). A sealed
    run keeps its old value, including after a save/resume.
  - **Use**: read every time the mechanic runs (spawn, tick, hit, command). A run in progress would use a new value from
    its next use, if its zone has reloaded the config (unknown, see above). Changing these mid-run is not recommended; it
    is not tested in these files.
  - **Fixed**: ids and coordinates tied to the SQL rows and the map. Do not change without changing the SQL or checking
    the spot in game.
- "Safe live" below means: not frozen into a run and not an id; still apply it only when no run is active unless the
  row says otherwise. Per-run overrides exist as GM commands (`exo gm scale|dial|size|hints|venril slack ...`, before the
  seal) and do not need a reload.
- `exo_mode` (gm / on / test) is a data bucket set at the Shade of the Seal, not a config value (see INSTALL.md section 5).

## 1. Length and clock

| Knob | Value | Raising / lowering | When |
|---|---|---|---|
| `run_seconds` | 2400 | The hard deadline from the seal, never paused. Raising gives more time; lowering shortens it. It does not move Venril's schedule (that comes from `stage_budgets`). Test runs use `run_seconds x time_scale`, at least `test.min_run_seconds`. | Seal (`core` begin_clock); also shown in hub text |
| `warn_at` | `{300, 120, 60}` | Seconds left at which the raid is warned (marquee and chat), once each. Add or remove entries to change the warnings. | Use |
| `stage_budgets` | captains 420, lock 120, towers 360, winch 420, gate 420, exit 60 (sum 1800) | The clean pace of each stage. Drives (a) the "done by" time in `exo status` and (b) Venril's schedule: a larger budget pushes later Venril sections later (see section 6). Raising makes Venril more lenient; lowering makes him come sooner. Keep the sum below `run_seconds` (config comment: a drilled raid needs about 30 minutes). | Seal for Venril's schedule; Use for status. A mid-run edit would split the two: do not |
| `instance_seconds` | 7200 (2 h) | Life of the instance and the TTL of per-run buckets (`exo_run_`, `exo_state_`, `exo_active_`, `exo_paid_`). Must cover staging, the run and reading results. | Launch (instance creation); Use (state TTL, pay TTL) |
| `test.time_scale` | 0.25 | Test mode only: multiplies the clock, stage budgets, focus, holds, winch segments, wave intervals, Venril's schedule and Thane's enrage time (SPEC "Time scale audit"). 1.0 = real length. `exo gm scale <x>` (0.05-4) overrides per run before the seal. | Launch |
| `test.min_run_seconds` | 900 | Floor for the test-mode clock. | Seal |
| `difficulty_dial` | 1.0 | See section 3. | |

## 2. Scaling (how enemy health and wave size follow the raid)

Enemy HP is `D x focus`, where D is the raid's measured damage rate (Veyr's 20 s sample, then raised by every fight). A
focus of 120 means the whole raid needs about 120 s to kill it. Test mode multiplies every focus by `test.time_scale`.

| Knob | Value | Raising / lowering | When |
|---|---|---|---|
| `mobs.<kind>.focus` | veyr 120, orra 120, sentry 12, vor 150, cantor 12, herald 6, patrol 30, iven 90, oathguard 36, hound 12, thane 360 | Seconds of the raid's damage needed to kill that mob. Raising = longer fights, lowering = shorter. | Use (at each spawn) |
| `mobs.<kind>.delay` | 30-34 (see file) | Attack delay passed to the NPC (higher = slower swings). | Use (at spawn) |
| `mobs.<kind>.class` | trash / elite / thane (herald `melee = false`) | Which melee damage band applies (section 3). `hard_cc_immune` flags on veyr, orra, thane. | Use |
| `waves.chamber` | focus_total 135, per_living 3, max 12, min_focus 6 | Wave after Veyr: count = ceil(living / per_living), 1..max; each sentry gets `max(min_focus, focus_total / count)` seconds of focus. `focus_total` is the wave's total cost in raid-seconds at any size. | Use |
| `waves.lock` | every 30, focus_total 18, per_living 9, max 4, min_focus 4 | Same meaning; `every` = seconds between waves until the oath is answered. | Use |
| `waves.towers` | every 45, focus_total 18, per_living 9, max 4, min_focus 4 | Same; until both standards burn. | Use |
| `waves.winch` | every_segments 2, focus_total 40, per_living 9, max 4, min_focus 4, jams true | A wave every 2 winch segments; `jams` stops new segments until it is cleared. | Use |
| `waves.*.cap`, `waves.clear_on_bank` | lock/towers/winch cap 4; clear_on_bank true | At most cap of a repeating wave's sentries alive (a due wave waits, `wave_held`); a stage's leftover wave sentries depop when its checkpoint banks (`wave_cleared`). | Use |
| `adds.approach` | captains/lock Orra's spot; towers add pad C2 (-315, -21); winch D1 (-108, 42); gate/exit the Oathguard's spot | Where a herald's reinforcements and the alarm's patrol / Iven spawn, per current stage. | Use |
| `adds.bring_kinds`, `adds.reach`, `adds.bring_seconds`, `adds.bring_dist` | sentry, patrol, hound, iven, oathguard; 40; 12; 15 | These adds start with the nearest member on top of their hate; one with nobody in reach for bring_seconds (× time scale), not fought, is moved to bring_dist from the nearest member (`add_brought`). | Use |
| `waves.lure_hate` | 1000 | Hate each wave add starts with on the nearest member who is not holding a standard or turning the winch. | Use |
| `sample.seconds`, `sample.bins` | 20, 4 | Length of Veyr's damage sample and its number of bins (the middle two are averaged). | Use |
| `sample.veyr_sample_hp` | 1000000000000000 | Veyr's HP during the sample (he is healed to full every second so he cannot die). | Use |
| `sample.clamp_low`, `sample.clamp_high` | 75, 125 | Percent of the reference DPS the sample may span. Applies only when a reference exists for the raid's bracket. | Use |
| `sample.reference_dps_per_char` | all three brackets `nil` | Reference DPS per character by size bracket. While `nil`, the sample is unclamped and the run is marked calibration, which banks 0 marks outside test mode (`exodus_pay.lua` 115). Fill from clean pilot runs before opening if you want pay. How to measure the numbers: not specified. | Use |
| `sample.floor_dps` | 1000 | A sample under this per character voids the run. | Use |
| `sample.min_hp_pct` | 10 | During the sample a guaranteed hit never leaves a member under this percent of max HP. | Use |
| `sample.grace_seconds` | 6 | Seconds with nobody on Veyr's hate list before the run is voided. | Use |
| `sample.min_share`, `sample.check_seconds` | 25, 5 | A sample under 25 percent of the raid's rate in the first 5 s after the lock is logged `sandbag_suspected` (no penalty). | Use |
| `ratchet` | share 0.9, trash_share 0.6, min_seconds 15, per_living true, window_seconds 10, window_pct 25, missize_mult 3, skip_seconds 8, peak_share 1.0, max_step 2, evidence_seconds 5, confirm_mult 1.25, clip_k 2 | How D is raised after elite fights and trash pools. Higher shares track the raid's rate more tightly (harder); lower shares leave D lower (easier). `per_living` keeps D per member so a raid that loses members is not left with HP for the full raid. `max_step`: one ratchet raises D at most this many times, unless the raid reached the higher rate in at least `evidence_seconds` seconds of the fight. The evidence that may carry a raise past max_step is the sustained rate, the best average over max(window_seconds, window_pct of the focus) seconds; `confirm_mult`: an elite that dies within this x its design confirms the D it was spawned at (the correction's floor and pay follow confirmed D). `clip_k`: every per-second series is held at its clip_k-th highest second (2: one giant second is not a rate, but an uneven fighter's big seconds count). Exact meanings: `SPEC.md` "The ratchet and catch-up". | Use |
| `catchup` | start_pct 20, min_seconds 5, min_active 5, every 5, fast_pct 75, target_pct 90, max_mult 200, min_fight_pct 50, floor_pct 3, min_engaged 3, max_hp_pct 35, raise_cap 4, opener_pct 15, clip_k 2, slow_pct 125 | Raises an elite's HP when the raid kills it too fast, and the lethal-hit floor. `raise_cap` limits one raise to 4x the current max. `clip_k`: each second of the projection is held at the second-highest. `slow_pct`: after a raise, a fight projected past this percent of its design has its HP lowered (never under its design-rate HP). Meanings: `SPEC.md`. | Use |
| `correction` | slow_mult 1.25, gap_seconds 3, active_rate_pct 10, floor_of_peak 0.75, reset_quiet 10, reset_dealt_pct 5 | Lowers D after a slow elite fight (never below floor_of_peak of the highest CONFIRMED D or the sample's; an unconfirmed raise is corrected fully); pay follows confirmed D (a refuted raise stops paying). Every fight measure uses engaged time: from the first second the elite took active_rate_pct of its design rate, minus every quiet stretch of gap_seconds or more. | Use |
| `ground.max_dz` | 6 | An elite more than this far off its spawn height (and its target's) is put back on its spawn point. | Use |
| `ground.stuck_seconds`, `ground.stuck_dz` | 12, 3 | An elite holding a member as its target this long without taking member damage, on a floor more than stuck_dz off that member's, is moved onto the member (or home) and leashed. | Use |
| `ground.perch_dz`, `ground.perch_seconds` | 4, 3 | A fighter whose floor is more than perch_dz above the floor of the nearest member on its hate list (within `near`), nobody of its hate on its floor, for perch_seconds, is put on that member's floor (`regrounded why=perched`), whatever damage it takes. | Use |
| `ground.tether` | dz 5, seconds 3, kinds vor 48, thane 60, veyr / orra / iven 0 | An elite of `kinds` off its spawn floor by more than dz, or farther than its radius (0: floor only) from its spot, for `seconds`, goes back on its spot (`tethered`). | Use |
| `ground.return_seconds` | 6 | A placed fighter (not of `adds.bring_kinds`) with an empty hate list this long off its spawn point (beyond home_radius) is put back on it (`returned_home`). | Use |
| `ground.leash_seconds` | 30 | A second reground within this many seconds: members off its floor drop to the bottom of its hate list (wiped if nobody is on its floor). | Use |
| `size_brackets` | 6-11, 12-23, 24+ (max 72) | Brackets for records and the sample reference. Names are used in bucket keys (`exo_best_...`); renaming orphans existing records. | Use; do not change after records exist |

## 3. Difficulty

All numbers are percent of the victim's own max HP unless stated. Damage to members is guaranteed (it replaces the engine's
number).

| Knob | Value | Raising / lowering | When |
|---|---|---|---|
| `difficulty_dial` | 1.0 | Multiplies every guaranteed damage share (not the lone judgment's 100 percent, never past `damage.ceiling`) and the reinforcement waves, and divides Venril's due times (code: `t / dial`), so a higher dial is harder and brings him sooner; a lower dial is easier. (The config comment's wording "1.2 = he comes 1/1.2 as late" reads the other way; the code divides.) Per run: `exo gm dial <x>` (clamped 0.1-5) before the seal. | Seal for Venril's schedule; Use for damage. Core writes the run's dial into `cfg.difficulty_dial` whenever a run loads; a run keeps its own value only if `exo gm dial` was used |
| `damage.melee` | trash 4-7, elite 8-12, thane 10-15 | Percent of the victim's max HP per landed melee hit (rolled in the band). | Use |
| `damage.spell` | 15-20 | Band for the writs (spell specials). | Use |
| `damage.spell_max` | 25 | No spell special hits above this (judgment has its own total). | Use |
| `damage.ceiling` | 60 | No single hit takes more than this percent (times the Heroic multiplier), so a full-HP member never dies to one hit. | Use |
| `heroic.hit_mult` | 1.15 | Heroic damage multiplier (may pass the caps by it). | Use |
| `heroic.pay_mult` | 1.5 | Pay multiplier for Heroic, only applied when `pay.heroic_enabled`. | Use (at settlement) |
| `specials.cinder_writ` | npc orra, first 6, every 10, warn 2, target top_hate, half_at 50, half_targets 2, spell_id 334, fx 276, burn pct 4 / every 3 / seconds 12 | Orra's writ on her top-hate member then a burn; below 50 percent HP it strikes 2 members. Per-field effects beyond the names are not written out in the config. | Use |
| `specials.mending_chant` | npc cantor, first 4, every 8, range 60, heal_pct 25, spell_id 7, fx 223 | An unanswered chant heals every event fighter in range by heal_pct of its own max HP. | Use |
| `specials.frost_writ` | npc cantor, first 3, every 8, warn 2, target non_operator, spell_id 656, fx 179, snare spell 22717 / ticks 2 / seconds 8 | Writ plus a snare on a member who is not channelling or winching. | Use |
| `specials.charm` (Turncoat's Brand) | npc vor, first 10, every 30, warn 2, seconds 15, per_members 12, max 6, min_living 2, spell 300, fx 236, lash pct 10 / every 3 / radius 20, tick_cap_pct normal 35 / heroic 50 | One branded member per 12 living (1..6, never all); unbranded members within 20 of a branded one take 10 percent every 3 s; one victim takes at most tick_cap_pct of max HP per tick from all brands together. | Use |
| `specials.hunters_mark` | npc iven, first 0, every 20, target random_unmarked, max_marked 3, spell 19247, fx 351, bleed pct 5 / every 3 / max_total_pct 40 / range 250 | A bleed mark on up to 3 members; one mark bleeds at most 40 percent of max HP in all. | Use |
| `specials.fixate` | npc hound, bonus_pct 50 | A hound's fixed member takes 50 percent more from it. | Use |
| `specials.judgment` | npc thane, first 12, every 18, warn 3, pct 40, min_share 6, alone_pct 100, radius 15, first_target random, spell 2508, fx 206 | Shared judgment: each member in range takes `max(pct / N, min_share)`; alone (with others alive) it is `alone_pct`. | Use |
| `specials.shockwave` | npc thane, first 25, every 25, warn 2, pct 12, radius 20, below_pct 66, push_back 15, push_up 4, spell 471, fx 202 | Phase 2 and 3 only. | Use |
| `specials.last_stand` | at_pct 33, delay_cut 30, fx 75 | Below 33 percent his attack delay drops 30 percent. | Use |
| `specials.enrage` | at 540, melee_mult 2, shockwave_every_mult 0.5, fx 75 | Seconds after Thane's first engagement (1.5 x his focus) his melee band doubles and shockwaves come twice as often. Scaled by `test.time_scale`. | Use |
| `specials.iron_call` | npcs vor, iven, at 12, rally 5 | Calls one sentry unless the NPC is stunned during the rally. | Use |
| `specials.thane_call`, `specials.veyr_call` | at_pct 66 / 50, count 2 | Sentries called at those HP percents. | Use |
| `alarm` | patrol_at 25, elite_at 50, guard_at 75, venril_at 100, max 100 | Alarm thresholds that bring a Hollow Patrol, Iven, an Oathguard and (at 100) pull Venril's pending times closer by `venril.alarm_hurry`. Each fires once. | Use |
| `herald` | seconds 20, alarm 25, reinforce per_living 6 / min 1 / max 6 | Time to kill a runner; alarm added if it escapes; reinforcement patrols = floor(living / per_living x dial), min..max. | Use |
| `bell` | beats 3, seconds 30, alarm 25 | Heroic bell riddle: time to answer; alarm added on a miss. | Use |
| `lock` | wrong_alarm 25, lockout_seconds 10, hint_seconds 30, guided_seconds 75 | Alarm per wrong oath answer, lockout, when the free hint and the guided answer (caps rating at Silver) are offered. | Use |
| `towers` | hold_seconds 90, sync_seconds 5, decay_per_second 0.2, need_vor true | Seconds each standard must be held (x time scale), the partner-lapse window, fill lost per second unattended, whether Vor must die. | Use |
| `winch` | segments 12, segment_seconds 10, spawn_at {[0]="sentry"}, cantors {at 40, earlier_per_12 10, min_at 10, per_chars 18, max 3}, far_at 120, lever_confirm_seconds 10 | Winch length and its cantor/sentry timing (in winch progress seconds, not clock seconds). | Use |
| `exit` | radius 35, z 8, hold_seconds 5, open_seconds 120, proximity_counts false | When Thane falls, the Way Out opens at `spots.exit` for open_seconds (x time scale in test runs, never past the deadline). A member within radius / z hails it or says `exo leave`: escaped, sent to The Void. The run settles when nobody alive and active is left in the castle (linkdead members are waited for), or when it closes: a member still linkdead then is carried out and counts as finished, anyone else not out is left behind (keeps their checkpoint banks only), and with nobody out the run fails. `proximity_counts = true` brings back the old rule as well: everyone alive in the circle for hold_seconds finishes the run. | Use |
| `interact_range`, `interact_z` | 25, 10 | How close a character must be to use a prop. | Use |
| `visit.from`, `visit.aim` | from: probed open floor for seal, post1-3, door, west, east, pikes, ring, exit; aim: door { -592.5, -29.8, 14.0 } | `exo gm visit` viewing spots `{ x, y, z }` per prop, used instead of stepping back from the prop; the GM faces the prop from there, or `aim[prop]` when set (the door's position is its hinge; aim is the leaf's centre). Exit: 272, 18, 6.0 (30 west of the Way Out, so the whole ring is in view). | Dev |
| `visit.ray_above`, `visit.max_off` | 3, 4 | A visit's floor is asked from spot z + ray_above; a standing z more than max_off from the spot's z is not used (configured z). | Dev |
| `ground.engine_adjust` | 1 | The server's Map:FindBestZHeightAdjust, taken off each ray's start (every ray starts at the asker's own z). | Dev |
| `ground.home_radius`, `ground.max_plausible` | 10, 25 | An elite within home_radius of its spawn is never moved; a floor answer above the ray's start or further than max_plausible from it is invalid (nothing done, `ground_invalid`). Grounding also waits for a living member on the hate list and stuck_seconds unreached. | Dev |
| `venril.warn_settle` | 10 | A "time" warning needs the raid's section (most living members) to have held this long; a warning on a section with no living member is skipped (`venril_skip`). | Use |
| `report_flush_seconds`, `blocked_log_seconds` | 30, 20 | The run log is written to its bucket this often while live; `winch_blocked` / `towers_blocked` at most this often. (Log caps: exodus_report.lua CAP 2000 lines, BYTES 60000, KEEP list.) | Dev |
| `visit.lift` | 0 | Added to a visit's z. A visit lands on the zone map's floor (FindGroundZ) + the player's standing height; the configured z only without a map. | Dev |

## 4. Venril Sathir

| Knob | Value | Raising / lowering | When |
|---|---|---|---|
| `venril.sections` | A through lock slack 1.3; B through lock plus 60 slack 1.3; C through towers slack 1.2; D through exit slack 1.12 | Section S is due at `(budgets through that stage + plus) x slack` seconds after the seal (A 702, B 780, C 1080, D 2016 with the shipped budgets; B takes C's 1080, see `venril.stage_work`). Raising a slack gives the raid more time before he hunts that section. | Seal |
| `venril.stage_work` | captains arrive/seal/veyr/orra; lock posts; towers standards/vor/tower_sentries/herald_from:1; winch winch/lever/cantor_pads/herald_from:2; gate thane/oathguard/herald_from:3; exit exit | Where each stage's required work is. A section holding a later stage's work is never due before that stage's own section (B, with the towers' herald posts, is due with C), and the current stage's working sections are not hunted while the stage is within its own budget. Add a spot here if a stage's work moves into another section. | Seal |
| `venril.enter` | nil | If set (`{ A = s, ... }`) it overrides the computed due times. | Seal |
| `venril.jitter_pct` | 5 | Each time is randomly shifted by up to this percent per run (seeded; shown in `exo gm state`). 0 = no jitter. | Seal |
| `venril.move_grace` | 60 | Seconds (x time scale) after a section's stage is completed before he may descend on it, when that stage was completed by the section's due time. A stage still open at the due time gets no grace. | Use |
| `venril.heroic_earlier_pct` | 18 | On Heroic he comes this percent earlier (offline skill lab: 15 cleared ~90 percent, 25 cleared 0, 18 clears 60 / 73 percent at 18 / 36). | Seal |
| `venril.heroic_earlier_from`, `heroic_earlier_per12_pct` | 18, 2 | Heroic only: an extra 2 percent earlier for every 12 members above 18. | Seal |
| `venril.alarm_hurry` | 120 | Seconds every pending time comes sooner at alarm 100 (once). | Use |
| `venril.warn_seconds` | 20 | Zone-wide warning before he descends. | Use |
| `venril.straggler_seconds` | 10 | Seconds a member must lag behind the raid's section before counting as a straggler. | Use |
| `venril.force_hold` | 60 | Seconds `exo gm venril hunt` holds a section. GM only. | Use |
| `venril.face_every`, `venril.face_min_deg` | 3, 5 | Watching or warning, he turns to the centre of the living raid in the zone every face_every s, only when the bearing moved more than face_min_deg degrees (no jitter). Nobody in the zone: the vantage heading. | Dev |
| `venril.dominion` | pct 25, ramp_pct 15, max_pct 100, reset_seconds 20, every 3, spell 2508, fx 206 | His hunt tick: first 25 percent, then +15 for each consecutive tick, reset after 20 s outside his section. Raising `pct` or `ramp_pct` makes his section deadlier; lowering gives more time in it. | Use |
| `venril.hounds` | base 2, per_chars 6 | Wake Hound wave size = base + floor(roster / per_chars). | Use |
| `venril.taunt_at`, `taunts`, `place`, `watch_lines` | {50, 80}, two lines, place names, one Towers line | Text and timing of his taunts and "watches from" lines. | Use |
| `venril.watch` | one `{x, y, z, h}` per stage | His vantage per stage. Each needs an in-game line-of-sight check (config comment; GM-TESTING sign-off checklist). | Use; Fixed |
| `test.venril_slack` | 2.0 | Test mode: multiplies his schedule (more time). Per run, `exo gm venril slack <x>` before the seal works in any mode and marks the run assisted. | Launch |

## 5. Rescue and roster

| Knob | Value | Raising / lowering | When |
|---|---|---|---|
| `rescue.base`, `per_chars`, `min` | 3, 6, 1 | Pool = max(min, base + floor(starting roster / per_chars)); 6 members = 4, 12 = 5, 18 = 6, 24 = 7, 36 = 9 (config comment). Test mode: at least `test.min_rescues`. Raising = more second chances. | Launch (pool stored in the run); Hub shows it |
| `rescue.hp_pct` | 30 | HP percent a rescued member returns with. | Use |
| `disconnect_seconds` | 90 | Linkdead members come back within this or are retired. | Use |
| `arrival_grace` | 45 | Seconds after launch a member not yet seen is treated as arriving (no linkdead sweep or messages). | Use |
| `wipe_ticks`, `wipe_dying_ticks` | 2, 15 | Seconds with no living member before "everyone fell"; the wait while someone lies unconscious. | Use |
| `min_roster`, `max_roster` | 6, 72 | Open-mode raid size limits ("the Raid Portal rule"). | Hub; core (seal, floor) Use |
| `party_range` | 150 | Members farther than this from the Shade of the Seal are left behind at launch. | Hub |

## 6. Pay, records and titles

| Knob | Value | Raising / lowering | When |
|---|---|---|---|
| `pay.currency_id`, `currency_name` | 4, "Chronal Marks" | Alternate currency paid and its display name. The id must exist; the SQL does not create it. | Use (at settlement) |
| `pay.checkpoints` | lock, towers, winch, thane, exit | Only the count is read (hub rule 4: "banked at N checkpoints"). The checkpoint names are fixed in `exodus_core.lua`; editing this list does not change what is banked. | Hub (text only) |
| `pay.rating_mult` | bronze 1.0, silver 1.25, gold 1.5 | Multiplier on the banked marks at settlement. | Use |
| `pay.gold_max_rescues` | 2 | Gold needs at most this many rescues used. | Use |
| `pay.daily_enabled`, `daily_mult`, `daily_seconds` | false, 2, 86400 | Daily first-clear bonus. Off in the pilot ("until earnings are measured"). | Use (at settlement) |
| `pay.heroic_enabled` | false | Gates public Heroic launches (hub: test mode, and a GM leader in gm mode, may launch Heroic regardless) and the Heroic pay multiplier (settlement). Flipping it while a Heroic run is active changes that run's settlement; do it between runs. | Hub and Use |
| `pay.tier` | max 500, kill_seconds 10, base_hp 14750, hp_step 0.15, ramp {from_tier 300, to_tier 500, max_mult 1.4} | The "equivalent tier" E, which sets marks per checkpoint (`1 + floor(E / 10)`). Copied from the rift HP formula (config comment). Raising `kill_seconds` raises E and pay. | Use |
| `titles.escapee`, `titles.unseen` | 300206, 300207 | Title sets given on any clear / Heroic Gold. Must match the SQL `titles` rows. | Fixed |
| `announce_records` | true | Zone-wide announcement of a new server best. | Use |
| `stats.keep_days` | 14 | TTL of the daily scoreboard bucket `exo_stats_<yyyymmdd>`. | Use |

## 7. Text and marks

| Knob | Value | Raising / lowering | When |
|---|---|---|---|
| `text.hints` | "vague" | "vague" lines say what happens, never what to do (live setting); "explicit" gives the instructive wording for GM/dev testing. A run's `exo gm hints` overrides it. GM-TESTING says it must be "vague" before opening. | Use |
| `true_damage_text` | true | Each scripted special, damage tick and Dominion also tells its victim the real amount. | Use |
| `marks` | cinder_writ 5413, charm 24193, hunters_mark 5386, judgment 24194, fixate 42072 | Spell ids whose icon is shown on a marked member (harmless, checked in `spells_new` per the comment). Changing an id needs the same check. | Use |

## 8. Small groups and GM/test

| Knob | Value | Raising / lowering | When |
|---|---|---|---|
| `gm_status` | 100 | Minimum admin status for the Shade's mode switch and every `exo gm` command (hub and core). | Hub and Use |
| `keeper_greet_radius` | 40 | Half-width of the Shade's proximity box (set on spawn). A member with a pending claim or titles who walks into it is greeted by name and paid. Takes effect when the Shade of the Seal respawns. | Hub (Keeper spawn) |
| `gm_min_roster` | 1 | Minimum members in gm mode (a GM's test group). | Hub; core Use |
| `test.min_roster` | 1 | Minimum members in test mode. | Hub; core Use |
| `test.tower_sync_seconds` | 30 | Test/solo partner window at the towers (normal is `towers.sync_seconds` 5); only for a lone tester or a group under `min_roster` living. | Use |
| `test.solo_channels` | true | One character may hold both standards (test runs, or a gm-mode run down to one living member). | Use |
| `test.lever_confirm_seconds` | 60 | Wider window in test mode between breaking the Warding Ring and drawing the last pike (normal 10). | Use |
| `test.exit_hold_seconds` | 5 | Exit hold in test mode. | Use |
| `test.solo_rescue` | true | The last living member is still rescued in test and gm-mode runs. | Use |
| `test.min_rescues` | 2 | Test mode never has fewer rescues than this. | Launch |
| `test.time_scale`, `test.min_run_seconds`, `test.venril_slack` | see sections 1 and 4 | | |

Tower and winch waves are sized for the members free to fight them (SPEC "Small groups"): not a config value.

## 9. Map, ids and structure (do not change live)

| Knob | Value | Note |
|---|---|---|
| `zone` | karnor, zone_id 102, version 62 | Must match the SQL zone row and the `quests/karnor/v62/` folder. |
| `hub` | zone 459, 215.2, -76.6, -61.28, h 292.75 | The Shade's spot; matches the SQL spawn2 row. Also where `exo gm reset` and `visit keeper` send people. |
| `npc` | ids 1210200-1210221 | Must match the SQL `npc_types` and the quest script file names. |
| `spots`, `visit`, `rally`, `sections`, `add_pads` | coordinates | Taken from Karnor's spawn points; the config says to confirm them in game. `spots.arrive` and the SQL controller spawn (-739, -111, 12.6) must agree. `spots.lock_door` = door id 26. |

## Unknown or not specified

- Whether `#reload quest` reloads the config inside an instance zone that already runs a run: not specified.
- How to measure `sample.reference_dps_per_char` ("clean pilot runs"): not specified.
- Per-field effects of each `specials.*` sub-field beyond its name and the comments quoted above: not written out in the config; see `SPEC.md` "Specials" for the mechanics.
