# Pit Fights: a nightly boss fight players bet on

Every evening two legends fight in The Arena Two (arena2). Players bet platinum or Chronal Shards with the Pit
Bookie in The Void all day, can watch from around the fight circle, and collect winnings later. 28 bosses (classic,
Velious, Planes of Power, Plane of Time) rotate automatically. Lua, SQL, one Perl patch and one client text file:
no C++, no zone rows, no static zone.

(The folder and internal names still say "arena"/`ab_`; only player-facing text says Pit Fights.)

## Files

| Here | Live location |
|---|---|
| `lua_modules/arena_config.lua` (fight time, currencies, limits, house cut, layout, bosses, odds) | `lua_modules/` |
| `lua_modules/arena_core.lua` (schedule, rotation, the secret result, bets, settlement, ladder, announcements) | `lua_modules/` |
| `lua_modules/arena_fight.lua` (plans and runs the fight, announcer, fence, stables, report) | `lua_modules/` |
| `quests/thevoida/1220000.lua` (Pit Bookie: bets, collect, results, ladder, watch, GM commands; also the clock) | `quests/thevoida/` |
| `quests/arena2/1220001.lua` (invisible fight controller) | `quests/arena2/` |
| `quests/arena2/1220002.lua` (Pit Usher: back to The Void) | `quests/arena2/` |
| `quests/arena2/1220010.lua`, `1220011.lua` (fighter and stable bodies: fly mode for hovering bosses) | `quests/arena2/` |
| `sql/2026_12_06_01_arena_betting.sql` (5 npc types, 3 spawns, the secret salt; rerunnable) | apply once |
| `patches/global_player_EVENT_SAY.txt` (the [Watch the fight] link) | paste into `quests/global/global_player.pl` |
| `client/arena2_chr.txt` (Arena Two's model list, 16 models added) | **ship with the client files** |
| `Pit_Fights_Guide.pdf` (player guide) | for players |

## Install

1. Back up the database.
2. Apply the SQL. The last statement prints a check row: expect `5, 3, 1`.
3. Paste `patches/global_player_EVENT_SAY.txt` at the top of `sub EVENT_SAY` in `quests/global/global_player.pl`
   (only one global player script can run, so it can't be its own file).
4. Copy `lua_modules/` and `quests/` into the live server folder.
5. Restart the server (or `#repop` and `#reload quest` in **both** The Void and The Arena Two: reload is per zone).
6. **Client file:** add `client/arena2_chr.txt` to the files players download (it replaces arena2_chr.txt in the
   game folder). It is the stock list plus 16 `code,archive` lines that make Arena Two load the models of Venril
   Sathir (from Karnor's), Kerafyrm, the Planes of Power and Plane of Time gods, Sontalak and Zlandicar. Every
   archive it names already ships with the game. **Without it, players see those bosses as plain humans**
   (the fight still works). Tested on the Hailstone client.

Tuning is config only, then `#reload quest` in both zones. A posted match keeps its pair and odds.

**It installs OFF.** Nothing shows to players (the Bookie and Usher are invisible and untargetable, no fights,
no announcements) until a GM switches it on. See "On / test / off" below.

## How it works

- **Schedule:** `cfg.schedule` in the config, written in `cfg.tz_offset_hours` (default US Central standard
  time, a fixed offset: no daylight saving). Each line is `days` ("daily" or a list like `{ "mon", "wed", "fri" }`)
  plus `hour`/`min`; several lines give several fights, on chosen days or more than one a day. Default: daily at
  7 PM Central. Players see it as text built from the schedule ("Mon, Wed and Fri at 7:30 PM Central"). Server-wide
  announcements at 60 and 30 minutes (the arena "opens"), a countdown at 10, 5, 2 and 1 minutes, 30 and 10
  seconds, at the start, and with the result. All but the first carry a [Watch the fight] link. They come from
  the Bookie's 5 s timer, so The Void must be up (it is whenever anyone is in it).
- **The rotation:** every pair of bosses fights once per cycle (28 bosses = 378 pairs, about a year), in an order
  shuffled by the secret salt so nobody can work it out ahead, with no boss two days running (except rarely at a cycle boundary or after a roster change). Odds come from each
  boss's `rating`: A / (A + B), rounded to 5, kept between 30 and 70. A match's pair and odds are stored the first
  time anyone looks, so config edits never change a posted match.
- **The result** is fixed by a keyed hash of the secret salt (data bucket `ab_salt`, made by the SQL) and the
  match, weighted exactly to the posted odds. Nobody can see it before the fight; the arena and the Bookie compute
  the same answer without talking. If the salt is missing, nothing is posted, bet, fought or settled (the script
  never makes a new one). GMs: `gm winner` (private message).
- **No zone needs to stay up.** If someone is in The Arena Two at fight time, the fight plays out; if not, bets
  settle anyway. A zone that boots or reloads mid-fight joins the fight where it is (the plan is seeded).
- **The fight:** both bosses use one body (npc 1220010; the script sets look and name), scaled equal. They walk
  out from the south and north gates and fight rooted on either side of the circle's middle, as close as their
  sizes need to reach each other (the server's melee reach rule). A plan sets their health every second (a huge HP
  pool, floored at 1% until the finish, so real hits are cosmetic). Hovering bosses (`fly`, `lift`) fly in at
  their height.
- **Spectators can't change anything:** the fighters never aggro players or bots, can't be damaged by them,
  health follows the plan, and every 5 s buffs/debuffs are stripped and hate lists reset (so a pet can't pull one
  away). **The fence:** from the walk-out until the fighters leave, anyone but a GM inside the fight circle is
  moved to the spectator spot.
- **The stables:** 8 bosses not in tonight's fight stand in a ring around the circle (npc 1220011, immune to
  everything), a different 8 each day.
- **The announcer** (The Pit Announcer, shout chat in the arena) calls lead changes, big hits, stuns, heals,
  health milestones, half-time and the last minute, at most once a beat, using only what has already happened.
- **The report:** 3 lines at the end (who won, why, the loser's best answer), in the arena, by the Bookie
  (`last fight`), and the headline server-wide.
- **Bets:** each currency has its own pool per side. Winners split the losing side's pool less the house cut (10%)
  by stake, in whole numbers, so a winning bet never returns less than its stake. A currency with bets on only one
  side is refunded. One side per player per fight; plat 1,000 to 5,000,000 a fight, shards 10 to 500.
- **Settlement** runs only in the main Void, from the Bookie's timer or when someone talks to it. Each match is
  settled in its own protected call (one bad match can't block the others). Each bettor's credit and the match id
  are written in one value, so a crash part-way can never pay twice; the match is marked settled last.
- **Called-off matches:** if a posted match names a boss that has since been removed from the config, there is no
  fight and every bet is refunded. To take a boss out of rotation, set `retired = true` instead of deleting it.
- **Weekly ladder:** ranked by hit rate, correct picks out of picks, with at least `ladder_min_picks` (5) picks to be ranked (weeks start Monday UTC, shifted 6 h so a Sunday-evening US
  fight counts for Sunday's week). The champion is announced at the first settlement of the new week.

## Adding a boss

1. Add an entry to `cfg.bosses`: key of lowercase letters/digits, `name`, `race`, `gender`, `texture` (`helm` if
   different), `size` (about 8-20), `rating`, at least one damage trait, a `victory` emote. `fly`/`lift` if the
   model has no walk animation (keep `lift` under about 15 + size).
2. The client must load the model in Arena Two: player races always work; otherwise add a `code,archive` line to
   `client/arena2_chr.txt` (find the model code in any zone's `*_chr.txt`) and ship it.
3. `#reload quest` in both zones. The rotation, odds and stables pick it up; matches not yet posted reshuffle.

A boss without a name, race, size or damage trait is left out and named in the zone log.

## IDs and buckets

- npc_types `1220000-1220099` (in use: 1220000 Pit Bookie, 1220001 controller, 1220002 Pit Usher, 1220010
  fighter, 1220011 stable resident), spawngroups `1220000-1220002`.
- Data buckets, all `ab_`: `ab_salt` (never expires; keep it out of git and logs), per match `ab_m_`, `ab_bet_`,
  `ab_pool_`, `ab_who_`, `ab_set_`, `ab_rep_`, `ab_paid_`, `ab_said_` (30 days), `ab_owed_<char>` (until
  collected; also lists the last 20 credited matches), `ab_wk_`/`ab_wktop_` (8 weeks), `ab_open`, `ab_last`,
  `ab_last_week`, `ab_gate` (the watch link's destination while open), GM test keys `ab_test_at`, `ab_test_mu`, the switch `ab_mode`, GM command hand-off `ab_gm_cmd`.

## On / test / off (data bucket `ab_mode`; missing = off)

- **off:** the Bookie and Usher are invisible and untargetable, the arena is empty (no fights, no stables), no
  announcements. Bets placed before the switch still settle and can be collected once it's back on.
- **test:** everything runs (scheduled fights and GM tests), but only GMs (status 100+) see the Bookie's answers,
  can bet, and get the announcements (tagged "[Pit Fights test]"). The NPCs stay hidden from players.
- **on:** open to everyone.

## GM commands (account status 100+)

Say `pitfights <command>` anywhere in The Void (works while the Bookie is hidden; needs the global_player.pl
patch), or `gm <command>` to the Bookie when you can target it.

- `pitfights help`: the list. `pitfights status`: mode, schedule, salt, next fight.
- `pitfights mode on|test|off`.
- `pitfights test <minutes> [boss boss]`: an extra fight that many minutes from now (walk-out 2 minutes before), with two
  boss keys or the day's pair. Needs test or on. Refused if it would overlap a scheduled fight. A newer test replaces a running test.
- `pitfights seed <boss> <amount> <currency>`: money on a side from nobody, to test payouts with one character.
- `pitfights winner`: the next fight's winner. `pitfights settle`: settle anything due now.

## Dependencies

- Copies npc_types `1200050` (Chronal Artificer), `1200000` (rift controller) and `32040` (Lord Nagafen) in the SQL.
  Uses the `items` module (returns handed-in items). Alternate currency 2 (Chronal Shards).
- The Bookie is a Rallos Ogre (race 325), a model The Void already loads.

## Tested (local NMS server, Hailstone client, 2026-12-05)

- In-server self-test: 28 bosses valid; all 378 pairs once per cycle; fight spacing for every pair; no fight plan
  drops a boss early; exact payouts at the 5M cap; no double credit after a forced rerun; called-off match refunds.
- In game: every boss's walk-out, models and sizes; Kerafyrm's hover; fights in the true middle; the fence,
  stables, announcer, countdown and watch link; payouts and collect.
- Reviewed twice by a second AI model; all findings fixed.
