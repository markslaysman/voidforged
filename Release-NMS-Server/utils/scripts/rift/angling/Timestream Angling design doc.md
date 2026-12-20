# Timestream Angling: design doc

Dec 15, 2026 · @Eric

## At a glance

Timestream Angling is a relaxing, non-combat fishing voyage on an instanced Ocean of Tears: a crew of 1 to 24 players fishes three stops of 7 minutes each, about 25 minutes in all, and is paid in Hold the Line marks by score. Each stop is a tear onto a different era, so the fish are from that era. Catching a spectral fish opens a Timecurrent, and for 2 minutes every bite is a rarer, higher-scoring era fish.

| Item | Default |
| --- | --- |
| Crew size | 1 to 24, one instance per crew |
| Length | 3 stops of 7 min, about 25 min with travel |
| Minimum level | 65 |
| Entry | The new shared event NPC that bundles events |
| Combat | None |
| Rewards | HtL marks by score, crew mission bonuses, titles, trophies, era illusions |
| Weekly cap | None |
| Inspired by | Final Fantasy XIV's Ocean Fishing |

Every number in this doc is a default in one config file, `angling_config.lua`, and can be changed without touching the scripts.

## Story and setting

The rifts over the Ocean of Tears weep, and what falls through them is water from other ages, fish and all. Captain Ysolde Brinewright, a sailor who drifted in from a century nobody remembers, charts the tears and takes crews out to fish them before they close.

- **Where it happens:** a private instance of the Ocean of Tears with only event spawns, so the sea's normal creatures stay out of the way.
- **The ship:** the crew boards at a dock and is moved between stops by teleport with a short sailing message, since moving boats are unreliable on emulator servers.
- **The stops:** six tears, each onto one era, sit at docks and island edges around the zone. Each voyage sails a route of three of them, chosen at random.
- **The captain:** Captain Brinewright rides along as an NPC who announces each stop, Timecurrents, crew missions and the scoreboard.

| Stop | Era behind the tear | Feel of the catch |
| --- | --- | --- |
| The Drowned Bell | Age of Scale, before the gods walked | Elder drake-blooded fish, scales like armor |
| Ssra Shallows | The Shissar Empire | Serpent fish, venom-green |
| Combine Reach | The Combine Empire | Fish bred in Combine aqueducts, banded in gold |
| Coldain Floe | Velious in the long winter | Ice pike and frost eels |
| Discord Shore | Mata Muram's Discord | Barbed, ash-grey Muramite fish |
| Ashen Tomorrow | A Norrath that has not happened yet | Pale, half-there fish from a burned future |

Discord Shore ties into The Muramite Warband, and Ashen Tomorrow is the one stop that looks forward in time rather than back.

## How a voyage runs

A voyage leaves on a schedule, sails three stops and ends with a tally, all in about 25 minutes.

1. **Boarding call (10 min window, every 60 min):** the shared event NPC announces the next voyage server-wide. Players say "angling" to it to sign up. Anyone without a fishing pole gets a no-drop Riftline Rod, and anyone without bait gets a stack of event bait.
2. **Departure:** at the end of the window, everyone signed up is moved into a fresh Ocean of Tears instance as one crew, grouped or not. Over 24 sign-ups, a second instance opens.
3. **Route reveal:** the captain names the three stops and the crew's three missions for this voyage.
4. **Stop 1 (7 min):** fish. Each catch scores points, and a spectral catch can start a Timecurrent.
5. **Sailing (1 min):** a teleport to the next stop, with the captain reading the top three scores so far.
6. **Stop 2 (7 min):** the same, with that stop's era table.
7. **Sailing (1 min).**
8. **Stop 3 (7 min):** the same.
9. **Hidden stop (5 min, sometimes):** if the crew started a Timecurrent at all three stops, the captain steers into The Unbound Reach, where the whole crew can land the Timestream Leviathan together.
10. **Tally:** final scores, mission results and rewards are paid, and everyone is moved back to the event NPC.

### Joining, leaving and dropping out

- A player who goes linkdead or zones out keeps their score if they come back to the same instance before the tally.
- A player who leaves for good still gets marks for the points they banked, but no mission or completion bonus.
- Nobody can join a voyage after it departs.
- A GM can call an extra voyage at any time with a command to the event NPC.

## Catches and scoring

Every successful cast at a stop is swapped for a fish from that stop's era table and scored on the spot. Common fish are points only, so inventories stay clean; fabled fish also leave a trophy item.

| Tier | When it can bite | Chance per catch | Points | Kept as an item |
| --- | --- | --- | --- | --- |
| Relic junk | Any time | 10% | 2 | No, but logged |
| Common | Outside a Timecurrent | 65% | 8 | No |
| Uncommon | Outside a Timecurrent | 22% | 25 | No |
| Spectral | Outside a Timecurrent | 3% | 15, and starts a Timecurrent | No |
| Era fish | Only in a Timecurrent | 89% | 60 | No |
| Fabled | Only in a Timecurrent | 1% | 300 | Yes, a no-drop trophy |

Each stop has 6 fish: 2 common, 2 uncommon, 1 era fish and 1 fabled, plus shared relic junk such as a boot that sank 3,000 years ago. Six stops make 36 fish for the fish log.

### Patience: keeping low fishing skill fair

Most 65s have barely trained Fishing, and a skill-200 angler lands far more casts. To keep it fair, every failed cast adds 1 Patience, up to 10. The next successful catch adds 3 points per Patience stack and resets it. A failed cast is never wasted, and skill still helps, just less.

### Rift lures

Lures are click items from the event NPC that put a 7 minute buff on the angler, so the script reads the buff instead of the bait slot. One lure buff at a time.

- **Chrono Lure:** spectral chance rises from 3% to 6%.
- **Deepline Lure:** fabled chance in a Timecurrent rises from 1% to 2%.
- **Steady Lure:** Patience gives 5 points a stack instead of 3.

Lures cost HtL marks, and their prices sit in the config.

### Crew missions

Each voyage draws 3 missions from a pool, and every crew member is paid when one is met. Missions scale with crew size where a count is involved.

- Catch 4 fish per crew member at one stop.
- Start 2 Timecurrents in one voyage.
- Land 3 uncommon fish per crew member across the voyage.
- Every crew member catches at least 3 fish at the last stop.
- Land any fabled fish.
- Catch every common fish of one stop's table.

### Scoreboard

The captain reads the top three scores at the end of each stop and the full board at the tally. Scores are kept per voyage, and a server-best board at the event NPC keeps the top 10 single-voyage scores.

## Timecurrents

A spectral catch tears the stop wide open for 2 minutes, and every crew member at that stop fishes the era table instead of the normal one.

- **Trigger:** any crew member lands a spectral fish (3% a catch, 6% with a Chrono Lure).
- **Who it helps:** the whole crew at that stop, not just the angler who caught it. The angler gets the spectral fish's 15 points.
- **What changes:** the catch table swaps to era fish (60 points) with a 1% fabled chance. The captain announces it, the water spawns a ring of glowing marker NPCs, and the stop's ambient sound changes if a sound is available.
- **Limit:** one Timecurrent per stop. A spectral fish caught during or after it scores its points but starts nothing.
- **Late starts:** if a Timecurrent starts with less than 2 minutes left at the stop, the stop is extended so the Timecurrent runs its full length.

### The hidden stop: The Unbound Reach

A crew that starts a Timecurrent at all three stops sails a fourth, 5 minute stop where no era is in charge. The whole stop is one Timecurrent, and every catch also counts toward landing the Timestream Leviathan.

1. The Leviathan surfaces with a Line meter of 30 per crew member.
2. Every catch at the stop pulls the Line down by 1, or by 3 for an era fish.
3. If the Line reaches 0 before time runs out, the Leviathan is landed: every crew member gets 500 points, the title "Leviathan Crew" the first time, and the Leviathan trophy.
4. If time runs out, it slips away and the crew keeps the points they scored at the stop.

The Leviathan is a non-combat finale: nobody fights it, and the crew lands it together by fishing.

## Rewards

Marks are paid at the tally from score, missions and finishing, with no weekly cap. A typical crew member who finishes, scores about 600 and meets two missions earns 16 marks with these defaults.

| Source | Marks (default) |
| --- | --- |
| Finishing the voyage | 4 |
| Score | 1 per 75 points, rounded down |
| Each crew mission met | 2 |
| Landing the Leviathan | 5 |
| Top score on the voyage (crews of 3 or more) | 2 |

The mark values are placeholders sized against nothing yet; the real numbers should match what you pay for a Hold the Line run.

### Titles

- **Timestream Angler:** score 1,000 in one voyage.
- **Tearcatcher:** land any fabled fish.
- **Leviathan Crew:** land the Timestream Leviathan.
- **Keeper of the Six Tides:** finish the whole fish log.
- **One per era:** finish an era's page of the log, for example "of the Drowned Bell".

### The fish log

Every fish a character lands is recorded in a 36-fish log, six pages of six, plus the relic junk as a bonus page. The event NPC reads the log back on request.

| Page finished | Reward |
| --- | --- |
| The Drowned Bell | Title and a small drake illusion |
| Ssra Shallows | Title and a Shissar illusion |
| Combine Reach | Title and a cosmetic gold-banded rod |
| Coldain Floe | Title and an ice-wreathed rod |
| Discord Shore | Title and a Muramite illusion |
| Ashen Tomorrow | Title and a spectral illusion |
| All six pages | Keeper of the Six Tides title and the Rod of Every Hour, a cosmetic rod that never breaks |

### Trophies

Fabled fish and the Leviathan leave a no-drop trophy item. Trophies are display pieces and are meant to fit Homestead decor when that part of Homestead is built.

## Configuration

Every tunable value lives in `lua_modules/angling_config.lua`, in the same style as `laststand_config.lua`. Item and NPC IDs are left as zeros until they're made.

```lua
return {
  enabled            = true,
  min_level          = 65,
  zone               = "oot",
  instance_version   = 0,      -- dedicated event-only version

  -- schedule and crew
  voyage_every_min   = 60,
  boarding_window_min = 10,
  min_crew           = 1,
  max_crew           = 24,     -- a second instance opens past this

  -- voyage shape
  stops_per_voyage   = 3,
  stop_length_sec    = 420,
  sail_length_sec    = 60,
  hidden_stop_enabled = true,
  hidden_stop_sec    = 300,
  stop_pool = { "drowned_bell", "ssra_shallows", "combine_reach",
                "coldain_floe", "discord_shore", "ashen_tomorrow" },

  -- catch chances (percent) and points
  normal_table = { junk = 10, common = 65, uncommon = 22, spectral = 3 },
  current_table = { junk = 10, era = 89, fabled = 1 },
  points = { junk = 2, common = 8, uncommon = 25, spectral = 15,
             era = 60, fabled = 300, leviathan = 500 },

  -- timecurrent
  current_length_sec = 120,
  currents_per_stop  = 1,
  extend_stop_for_late_current = true,

  -- patience
  patience_max       = 10,
  patience_points    = 3,

  -- lures: buff spell IDs, mark cost, effect
  lures = {
    chrono  = { spell = 0, cost = 1, spectral_chance = 6 },
    deepline = { spell = 0, cost = 2, fabled_chance = 2 },
    steady  = { spell = 0, cost = 1, patience_points = 5 },
  },
  lure_length_sec    = 420,

  -- leviathan
  leviathan_line_per_crew = 30,
  leviathan_pull = { normal = 1, era = 3 },

  -- missions
  missions_per_voyage = 3,

  -- rewards (HtL marks)
  marks_finish       = 4,
  points_per_mark    = 75,
  marks_per_mission  = 2,
  marks_leviathan    = 5,
  marks_top_score    = 2,
  top_score_min_crew = 3,

  -- scoreboard
  best_board_size    = 10,
}
```

## Build checklist

Nothing here looks like it needs a server source change; these are the checks to make and the pieces to script when the build starts.

### Server checks

- [ ] Confirm the player fishing events (start, success and fail) fire in Lua and what each passes, above all the caught item.
- [ ] Confirm the success event lets the script remove the stock catch. Fallback: delete the stock fish by item ID right after the event, then record the era fish.
- [ ] Check whether fishing in an instance uses the zone's fishing table, and set the event version's table so failures still happen at a normal rate.
- [ ] Check whether a pole can be kept from breaking during the event. Fallback: the Riftline Rod is cheap and the NPC hands out a new one.
- [ ] Check that a script can read a buff on a player, for lures.
- [ ] Check which illusion races the client can show for the drake, Shissar, Muramite and spectral illusions.
- [ ] Confirm a second instance of the same version can run at once for crews over the cap.

### Pieces to build

- [ ] An Ocean of Tears instance version with no normal spawns.
- [ ] Six stop locations with water access, plus one for The Unbound Reach. Pick the /locs in game.
- [ ] Captain Brinewright NPC script: the voyage timer, stops, sailing, announcements, missions and the tally.
- [ ] Player script: catch swap, scoring, Patience, Timecurrent check, lure check and the fish log.
- [ ] Timecurrent marker NPCs that spawn in a ring and despawn at the end.
- [ ] Event NPC entries: "angling" sign-up, lure vendor, fish log readout, server-best board and the GM start command.
- [ ] Items: Riftline Rod, event bait, 3 lures with buff spells, 6 fabled trophies, Leviathan trophy, 3 cosmetic rods.
- [ ] Data buckets: per-character fish log, titles earned and best score; per-instance crew scores, missions, Line meter and Timecurrent state.
- [ ] Fish names and flavor text for the 36 log entries and the relic junk.
- [ ] `angling_config.lua` with every value above.

## Open questions

Answer by number; every default above stands until you change it.

1. Should voyages leave on a schedule (every 60 minutes by default) or whenever someone asks the event NPC, given how many players are usually on?
2. Can a player sail solo (minimum crew 1), or should a voyage need at least 2 or 3?
3. How many HtL marks should a typical voyage pay compared to one Hold the Line run? The defaults pay about 16.
4. Should the top scorer get a bonus, or should rewards stay fully cooperative?
5. Should lures cost HtL marks, platinum, or be free?
6. Should era fish also be kept as items for cooking or Homestead trade skills, or stay points only?
7. Do the six eras fit Voidforged's story (Age of Scale, Shissar, Combine, Coldain winter, Discord, Ashen Tomorrow), or would you swap any?
8. Should the hidden Leviathan stop need a Timecurrent at all three stops, or something easier to reach?
9. Is Patience enough to keep low Fishing skill fair, or should the event also raise skill for the voyage?
10. Should the minimum level stay 65, or drop for this event since it has no combat?
