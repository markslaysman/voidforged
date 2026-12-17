# Exodus: GM testing guide

How to test Exodus live with a small group, then open it to the public. All commands are typed in /say.
Hub commands go to the Shade of the Seal (The Void, NPC 1210200). Run commands work anywhere in the Karnor instance.
You need GM status `cfg.gm_status` or higher for anything that starts with `exo gm`, `exo open` or `exo test`.

## 1. Install, then GM mode

1. Deploy: `sh deploy_exodus.sh --sql` the first time. It copies the Lua and applies `sql/2026_12_14_01_exodus.sql`.
   - After any SQL change, the install or the undo, restart the server (world and zones). `#reload quest` is not
     enough for SQL.
   - Lua-only updates: `sh deploy_exodus.sh`, then say `#reload quest` in game.
   - Before the first install, run the commented pre-check in the SQL header. It shows any rows already in the id
     ranges the install deletes.
2. At the Shade of the Seal say **`exo gm`** (exactly that). The Shade of the Seal replies `Exodus is GM ONLY ...`.
   - Only a GM can launch. Everyone in the GM's raid or group within 150 units comes along, GM or not.
   - A run needs 1 or more members (`cfg.gm_min_roster`), not 6.
   - Non-GM players play the run fully: they hail the Shade of the Seal to `return` or `retire`, and use every `exo` player
     command in the instance. They cannot use any `exo gm ...` command. In the instance they get
     `GM commands are for GMs.`. At the Shade of the Seal, a non-GM who is not in a run gets only "The seal is not yet mine to
     give. Return another day." when they hail.
3. Other modes (exact words at the Shade of the Seal): `exo test` puts it in GM-only test mode, with test rules (min 1, time
   scale, Venril's slack 2.0, bigger rescue pool). `exo open` makes it public (minimum 6). `exo status` shows the
   current mode.
4. To launch, hail the Shade of the Seal and click `launch normal`. While `cfg.pay.heroic_enabled` is false, Heroic
   (`launch heroic`) can be launched only in test mode, or in gm mode by a GM leader (the GM's group or raid comes
   along, ordinary members included). That lets GMs trial Heroic with real players while the public cannot. Such a
   run plays full Heroic rules but pays no Heroic multiplier until `heroic_enabled` is true. In open mode, and for
   any non-GM, Heroic stays refused ("Heroic is not open yet.").

## 2. Three-session test plan

**Session 1: mechanics on demand** (`exo gm` mode, 1-3 people, about 30 minutes)
```
launch normal
exo gm scale 0.25         (a quarter-length run)
exo gm hints explicit     (instructive wording while you learn; switch back with: exo gm hints vague)
exo gm pay off
(break the seal)
exo gm dps 40000          (lock the damage sample to your group)
exo gm cast brand Bob     exo gm cast judgment      exo gm cast cinder Cat
exo gm cast frost         exo gm cast chant         exo gm cast mark
exo gm cast fixate        exo gm cast dominion      exo gm venril warn B / hunt B / watch
exo gm goto gate          exo gm cast shockwave     exo gm cast laststand   exo gm cast enrage
exo gm end failed
```
Check that each mechanic shows its line and its icon, and that the icon goes away when the mechanic ends.
Abilities without their own mob up (Orra, the Cantors, Iven, Vor) come from Venril instead. Thane's
abilities (judgment, shockwave, last stand, enrage) need Thane up: use `exo gm goto gate` first.

Thane's enrage timer runs from his first engagement in the gate stage, not from his first damage. He spawns when
the gate stage starts, so if the raid pulls him on arrival he enrages 540 s (times the time scale) after the stage
start. This is not his fight clock, which starts at his first damage taken.

**Session 2: a half-length run with pretend size** (`exo gm` mode, 3-6 people)
```
launch normal
exo gm size 18            (adds, brands, cantors, the rescue pool and reinforcements as for 18)
exo gm scale 0.5
(play it through honestly; exo gm state now and then)
```
HP still follows your real damage (the sample), so the fights last as long as they would for 18.

**Session 3: a full honest run** (`exo gm` mode, the real group, no knobs)
```
launch normal
exo gm pay on             (optional: the run banks and pays, even a calibration run with no reference dps
                          for the bracket (marks=yes why=gm_pay, no records then); KNOBS ends with
                          ref_suggest=<bracket>:<dps per member>)
(play; use only state, riddle, report, stats and help)
```
Any other gm command marks the run `assisted=yes`. An assisted run sets no best times or titles.

## 3. Commands

Every `exo gm` command writes `gm who=<GM> cmd=<words>` to the report. All of them except
state, riddle, report, stats, help and pay mark the run assisted. Knobs reset with every run.
`exo gm help` lists them in game, both in the instance and at the hub.

| Command | Example | What it does |
|---|---|---|
| `exo gm help` | `exo gm help` | Shows the command list. |
| `exo gm state` | `exo gm state` | Prints three lines: `VENRIL` (his schedule), `KNOBS mode= size= scale= dial= slack= venril= hints= pay= assisted= records= calibration= marks= why= ref_suggest=`, then `STATE ...`, which is always the last line. |
| `exo gm stats` | `exo gm stats` | Today's scoreboard (also works at the hub). |
| `exo gm riddle` | `exo gm riddle` | Shows the `RIDDLE post= gesture= nonce=` answer, plus a `BELL answer=` line on Heroic. |
| `exo gm report` | `exo gm report` | Writes the report bucket now. |
| `exo gm size <n>` | `exo gm size 18` | Before the seal. Pretends n members for adds, waves, brands, cantors, reinforcements and hounds, and resizes the rescue pool. The living share scales too: 2 of 3 alive count as 12. HP follows measured dps. `exo gm members <n>` is the old name. |
| `exo gm scale <x>` | `exo gm scale 0.25` | Before the seal. Sets the time scale: the clock, fight lengths, holds and Venril. |
| `exo gm dial <x>` | `exo gm dial 0.8` | Before the seal. Sets the difficulty dial: damage, reinforcements and how soon Venril comes. |
| `exo gm venril slack <x>` | `exo gm venril slack 2` | Before the seal. Multiplies Venril's schedule by x. Works in test, gm and live runs, and marks the run assisted. |
| `exo gm venril off` / `on` | `exo gm venril off` | Off: he only watches. |
| `exo gm venril watch` / `warn [A-D]` / `hunt [A-D]` | `exo gm venril hunt C` | After the seal. Forces his state. With no section, he picks the raid's section. A forced hunt holds that section for `venril.force_hold` (60 s), even if nobody is there; then he withdraws. |
| `exo gm visit <prop>` | `exo gm visit post2` | Any stage, staging included. You stand at the prop's configured viewing spot (`visit.from`) or about 18 units from it, facing it. Props: seal, post1, post2, post3, west, east, pikes (alias winch), ring (alias lever), door, exit, keeper. `exit` also puts up the Way Out if it is not there yet. `keeper` takes you out to the Shade of the Seal in The Void. |
| `exo gm visit venril [stage]` | `exo gm visit venril towers` | You go to the stage's working spot (the current stage if you name none), facing his vantage; he turns to face you within 3 s. Naming a stage also puts him at that vantage for 60 s, in test and gm-mode runs only. Before the seal he stays there until the seal. |
| `exo gm hints vague` / `explicit` | `exo gm hints explicit` | Sets the wording of mechanic lines for this run. The live default is `cfg.text.hints = "vague"`. |
| `exo gm pay off` / `on` | `exo gm pay off` | Off: no marks, titles, passport, best times, last-run lines or claims. Only the report and a stats row marked `test` are kept. On: banked marks are paid, and if nothing else assisted the run, best times and titles count too. The default in gm and test mode is on, but such runs set no records unless you say `pay on`. Marks need a reference dps for the raid's size bracket (`cfg.sample.reference_dps_per_char`, all unset today): without one, gm and open runs are calibration runs and bank 0 marks; test runs pay anyway. The KNOBS line of `exo gm state` shows `calibration=`, `marks=` and `why=`. See SPEC "What pays when". |
| `exo gm rescues <n>` | `exo gm rescues 5` | Sets the rescues left (`exo gm rescue <n>` also works). |
| `exo gm clock <s>` | `exo gm clock 600` | Sets the seconds left. |
| `exo gm alarm <n>` | `exo gm alarm 30` | Sets the alarm level. |
| `exo gm dps <n>` | `exo gm dps 40000` | Locks the damage sample. Needed before `goto` past the captains. |
| `exo gm skip` | `exo gm skip` | Completes the current stage: its checkpoint banks and the next stage starts. At the exit, the escape succeeds. |
| `exo gm goto <stage>` | `exo gm goto winch` | Jumps forward to captains, lock, towers, winch, gate or exit. Stages in between are granted. Same as `exo gm stage`. |
| `exo gm cast <ability> [name]` | `exo gm cast brand Bob` | Casts one ability now: cinder, frost, chant, brand, mark, fixate, judgment, shockwave, laststand, dominion or enrage. Abilities with a warning land after it. With no name, it picks a random living member. |
| `exo gm kill` | `exo gm kill` | Kills every event fighter. |
| `exo gm dc <name>` | `exo gm dc Bob` | Marks a member linkdead. |
| `exo gm end escaped` / `failed` | `exo gm end escaped` | Ends the run now. |
| `exo gm reset` | `exo gm reset` | Despawns everything and sends members to the hub. Clears `exo_state_<inst>`, `exo_run_<inst>` and `exo_active_<char>`. The report stays. |
| `exo gm save` / `load` | `exo gm load` | Saves the run and reloads it (resume test). |

### Prop and vantage sign-off (owner)

Use a gm-mode run in staging. Do one line at a time. Tick a line when the prop stands where the riddle and stage text say it does, nothing clips it, and you can see and click it from the viewing spot.

- [ ] `exo gm visit seal`: the seal is in Venril's chamber, and you can click it from the arrival pad.
- [ ] `exo gm visit post1`, `post2`, `post3`: oath posts I to III.
  - Each one stands clear of the walls.
  - Their numbering matches the riddle.
- [ ] `exo gm visit door`: the lock door (door 26) is shut. It opens only when the oath is answered.
- [ ] `exo gm visit west`, `east`: the tower standards.
  - Check each from its tower floor.
  - Holders standing there are not inside geometry.
- [ ] `exo gm visit pikes`, `ring`: the Gate Pikes (spear rack) and the Warding Ring (red spiked ring) are both reachable from the floor. The ring is at the far end of the bridge, past the pikes.
- [ ] `exo gm visit exit`: the Way Out (the rift portal's look) stands past Thane's spot; hailing it says there is no way out yet before the exit stage.
- [ ] Every `exo gm visit <prop>` stands on the probed `visit.from` spot facing the prop (the door: its leaf's centre, `visit.aim.door`), on the floor, neither sunk nor floating (the zone map's floor + your standing height; the reply gives the z and "floor" or "config": report a "config" or a wrong z with the spot). The door is at z 12.6 (floor) or "config; ground G rejected", never 17.8.
- [ ] GM-only pay check: a gm-mode run with ordinary members and `exo gm pay on`: `exo gm state` shows `marks=yes why=gm_pay records=no`; every member banks at each checkpoint; all who escape are paid the same; one who left early hails the Shade of the Seal and is paid that amount once. Set `sample.reference_dps_per_char` from the `ref_suggest=` the result line prints (see INSTALL.md).
- [ ] A member who steps through the Way Out and logs out is never shown "has left the castle ... seconds to return" and settles as escaped (marks line `status=active`), paid by claim the in-person amount.
- [ ] Rewards away from the castle (INSTALL.md "Who gets what"): one member steps out early and waits in The Void, one
  logs off after stepping out. At the end the one in The Void gets the claim line at once, and walking up to the
  Shade of the Seal they are greeted by name and paid; the logged-off one is paid on their next hail. Both get the Escapee
  title with the payment, once the size bracket's reference dps is set (a calibration run, `records=no`, pays marks
  but gives no title). (After install, repop the Shade of the Seal once so its greeting box is set.)
- [ ] `exo gm stage towers` with nobody near: Vor stays on his spot (-238, 20) and is not engaged until a member pulls him; when the fight drops away from it he is back on it within 6 s (`returned_home`). Pulled onto the block by herald post 1 (-364, 107), he is down at the member within about 3 s (`regrounded ... why=perched`).
- [ ] Vor idle at his spawn: no `regrounded`, `unstuck` or `leashed` at all; any odd floor shows as one `ground_invalid` line instead. During a stall the log shows `towers_blocked` / `winch_blocked` every 20 s, and `exolog.sh` shows lines from within the last 30 s. Older pages of a long log: buckets `exo_report_<run key>_p1`...
- [ ] A herald that escapes during the towers: its patrols appear at -315, -21 and come to the raid (`reinforce ... at=-315,-21`); any add left standing away from the raid for 12 s (× time scale) is moved beside it (`add_brought`). Tower waves: never more than 4 tower sentries alive (`wave_held`), none left after the towers bank (`wave_cleared`). Vor at his spawn before the fight: no `regrounded`.
- [ ] `exo gm visit exit` (from 272, 18): the whole Way Out ring is in view, its top not cropped.
- [ ] `exo gm visit keeper`: the Shade of the Seal is in The Void, and the hub NPC answers.
- [ ] `exo gm visit venril <stage>` for staging, captains, lock, towers, winch, gate and exit:
  - Venril stands on open floor, in view of the working spot.
  - He is not inside a wall or a pillar.
  - He faces the centre of the raid (you are the raid there, so he faces you), re-aimed every 3 s when it moves more than 5 degrees; never a single member of a group.
  - The towers vantage (-290, 23) sees the west standard and Vor.

Write down any spot that fails, with your `/loc` from a spot that works. The spots are in `exodus_config.lua`:
- props: `spots`
- viewing spots: `visit`
- his vantages: `venril.watch`

## 4. Report and stats fields

The report is in the bucket `exo_report_<run key>`. `exo_report_last` holds the run key. Each line is
`<seconds since launch> <event> key=value ...`. Lines to look for:

- `launch`: difficulty, mode (on / gm / test), n, leader, rescues and roster.
- `gm who= cmd=`: every GM command, in order.
- `seal`, `stage from= to= took= left=` and `checkpoint name= living= banked_total=`.
- `sample` / `ratchet` / `ratchet_peak` / `floor` / `catchup` / `catchdown` / `correction` / `correction_skipped` /
  `sandbag_suspected`: damage scaling (see SPEC "Scale").
  - `catchdown`: after a raise, a fight whose recent rate would run it past 1.25x its design has its HP lowered
    (never below its design-rate HP). `ratchet_peak` shows `offered=` (the raid's hits as made, before the floor).
  - `floor` and `catchup` show `max_from=` and `max_to=`. One raise is at most 4 times the max.
  - A floor is sized from the raid's rate, never from the hit that set it off. A hit still lethal after the raise is
    cut so the elite keeps 3 percent: the line then shows `hit=` and `cut_to=`.
  - A ratchet without 5 seconds of evidence raises D at most 2 times (`ratchet_bounded`). A GM kill never
    ratchets (`ratchet_skipped why=gm_kill`); its kill line ends `how=gm`.
  - `correction` lowers D after a slow elite fight, to at least 0.75 of the run's highest D. Pay stays on the highest D.
- `kill kind= fight= clock= active= engaged= aggro= dealt= dps= max_hp= focus= [how=gm]`:
  - `fight` counts from the elite's first damage taken.
  - `clock` is its fight clock: it starts at the first second it takes real damage (10 percent of its design
    rate), and goes back to zero after 10 quiet seconds if it lost under 5 percent of its HP (`fight_clock_reset`).
  - `engaged` is its engaged time: the clock minus every quiet stretch of 3 s or more. A bursty raid's short
    pauses count as fighting, time spent on adds or standing around does not. Every scaling measure uses it:
    design ratio (`engaged / focus`), floor, catch-up, ratchet, correction. `aggro=` is the seconds since its first
    engagement.
  - `active` is the seconds it took real damage.
  - `dps` is the damage dealt divided by `engaged`.
- `tethered kind= from= floor= home_floor= why=floor|range times=`: Vor (48 from his spot), Thane (60) or Veyr /
  Orra / Iven (floor only) was off its spawn floor, or out of its yard, for 3 s: put back on its spot, hate and HP
  kept.
- `venril_hunt ... why=stragglers`: a hunt for the members who lingered behind (only once their section is due);
  only they take Dominion.
- `venril_skip section=D why=thane_dead` / `venril_recall section=D why=thane_dead hounds=`: Thane's death spares
  D: a pending warning on D is called off, a hunt there breaks off (hounds gone, back to his vantage).
- `regrounded kind= z= floor= home_floor= times=`: an elite had left its floor and was put back on its spawn point.
  - `why=perched to=target|home target_floor=`: any fighter stood more than 4 above the floor of the nearest member
    on its hate list (within 60) for 3 s, nobody of its hate on its floor; it was put on that member's floor at his
    spot. Hits on it do not hold it up there.
  - `returned_home kind= from=`: a placed fighter (Veyr, Orra, Vor, Thane, a cantor) whose fight dropped away from
    its spot was put back on it after 6 s.
  - The floor is the z minus the model's height offset, so Thane at z 10 on the gate floor is not regrounded.
  - At most one reground per 10 s, and never while a member in melee reach (25 across the ground) is hitting it;
    ranged hits and procs from further off do not count. An elite within
    `ground.home_radius` (10) of its spawn point is never moved; otherwise it is moved only with a living member on
    its hate list that it has not reached for `ground.stuck_seconds` (12). A floor reading that makes no sense is
    logged once as `ground_invalid` and nothing is done.
  - An elite on the floor of a member near it (for example Vor following the raid onto the level above the yard)
    is left alone.
  - `unstuck kind= z= target_z= to=target|home times=`: an elite off its spawn floor held a member as its target for 12 s without
    taking any member's damage, on a different floor from that member (for example Vor on the west tower's upper
    level above a member). It is moved onto the member if the member is on its spawn floor, else back to its
    spawn point, then leashed.
  - `leashed kind= lowered= wiped=`: regrounded twice within 30 s. Members off its floor drop to the bottom of its
    hate list; with nobody on its floor, its hate list is wiped.
- `special name= target=`, `gm_cast name= target=`, `venril_warn`, `venril_hunt` and `death by=venril`: the
  mechanics.
- `rescue ... rally= unlocked=`, `death`, `retire` and `linkdead`.
  - Every lethal hit logs `death rescue=used|none_left|last_standing|venril cause= by= amount=`, including rescued ones.
    `amount=` is the hit's own share (a Dominion tick: its ramp percent of the victim's max HP). A hit
    that empties a member is sent a full max HP below zero so the death fires: that sent number is `through=`, and
    `hp_before=` is what the member had left. Read `amount=` for the hit's size, never `through=`.
    With nothing known about the hit (a `#kill`), it reads `cause=unknown by=unknown`.
  - The rescue keeps its own `rescue` line.
- Standards: a test-mode run of 6 or more plays the real rules (each side fills only while both are held).
  Only a lone tester may hold both sides.
- `wave name= free=` / `wave_skipped name= free=0`: small groups. At the lock, one member is the reader, so a solo never gets a lock wave.
- `result result= rating= seconds= rescues_used= alarm= guided= runner_escaped= bell= D_sample= D_final= ratchets= new_best= calibration= assisted= pay= [gm_pay=yes] ref_suggest=`.
- `carried_out who=`: a member linkdead when the Way Out closed, carried out with the raid (finished, paid by claim).
- `marks who= status= banked= paid=`: one line per member.

There is one stats row per run, in the bucket `exo_stats_<yyyymmdd>`. Rows are separated by `;` and the fields
by commas:
`run, size, difficulty, dial, result, stage, seconds, deaths, rescues, alarm, heralds, venril, enrage, cause, ratchets, assisted, mode`.
- `cause` is one of: escaped, clock, gm_end (`exo gm end failed`), venril, wipe, too_few, withdrawn or void.
- `deaths` counts every lethal hit, rescued or not. `rescues` is the rescued part.
- When the last member left in the escape uses `exo retire`, the result is `withdrawn`, not `everyone_fell`.
- `assisted` is yes when a non-quiet GM command was used.
- `mode` is on, gm or test. A run with `pay off` is always `test`.

`exo gm stats` adds the rows up for today.

## 5. Opening to the public

1. Run Session 3 at least once with no assisted commands, and read the report.
2. Make sure `cfg.text.hints` is `"vague"`, and `cfg.pay.heroic_enabled` is as you want it.
3. At the Shade of the Seal say **`exo open`**. Anyone can now launch with 6-72 people.
4. To close it again, say `exo gm` (GM only) at the Shade of the Seal. Runs already going keep going.

## 6. Rollback

1. Close it: at the Shade of the Seal say `exo gm`, then wait for runs to end, or use `exo gm reset` in each instance.
2. Database: `sh deploy_exodus.sh --undo` applies `sql/2026_12_14_01_exodus_undo.sql`. It deletes exactly what
   the install created: NPCs 1210200-1210299, their spawns, karnor version 62 (zone row, doors, zone points),
   title sets 300206-300299, faction 12102 and the saved zone state of those spawns. The last SELECT should show
   zeros. Then restart the server (world and zones).
3. Buckets: all start with `exo_`. The list is in the `data_buckets` table, `key LIKE 'exo\_%'`:
   - `exo_mode`
   - `exo_run_<inst>`, `exo_state_<inst>`, `exo_active_<char>`
   - `exo_report_<run>`, `exo_report_last`, `exo_stats_<day>`
   - `exo_paid_<run>_<char>`, `exo_claim_<char>`, `exo_titles_<char>`, `exo_daily_<char>`
   - `exo_best_*`, `exo_mybest_*`, `exo_passport_karnor_<char>`, `exo_last_<char>`

   Delete `exo_claim_` and `exo_titles_` keys only once you have decided what to do with unpaid marks and titles
   (they never expire).
   Run-scoped keys expire on their own (instance life; reports after 7 days).
4. Lua: remove `quests/karnor/` v62 scripts, `quests/thevoida/1210200.lua` and `lua_modules/exodus_*.lua` from the
   runtime, then `#reload quest` (or let the restart from step 2 pick it up).
