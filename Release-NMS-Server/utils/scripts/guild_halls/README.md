# Guild halls: scripts and SQL

Phase 1 of the design in `docs/guild_halls/GUILD_HALLS.md`: Infamy, the guild treasury and the T1 hall (the
existing guild hall zone). No server code changes; Phase 2 (map entry, guild bank outside the guild hall zone,
halls that don't expire) needs a rebuild.

## The switch

Guild halls are **off** until a GM turns them on. Hail the Guild Steward in the Bazaar as a GM and click
**turn on** or **turn off** (or say `guild halls on` / `guild halls off`). It's the data bucket
`guild_halls_enabled` (`1` = on).

While off:

- The Steward and the porter answer GMs only (account status 80 or higher).
- Only GM characters earn Infamy, and only GMs see the guild messages.
- Nobody else's guild hall access changes.

Test Infamy and purchases with GM characters in a test guild. A GM in a real guild adds to that guild's real
totals and uses up its first-kill bonuses.

## Files

| Here | Live location |
|---|---|
| `plugins/guild_halls.pl` | `plugins/` |
| `quests/bazaar/Guild_Steward.pl` (npc 1200124) | `quests/bazaar/` |
| `quests/bazaar/Guild_Hall_Porter.pl` (npc 1200118) | `quests/bazaar/` |
| `quests/highkeep/Guild_Hall_Mystic.pl` (npc 1200119) | `quests/highkeep/` |
| `quests/highkeep/Hall_Hearthkeeper.lua` (npc 1200122, regen pool) | `quests/highkeep/` |
| `quests/highkeep/Hall_Doorman.pl` (npc 1200123, back to the Bazaar) | `quests/highkeep/` |
| `sql/2026_11_13_01_guild_halls_phase1.sql` | Tables and the raid boss list |
| `sql/2026_11_13_02_guild_halls_npcs.sql` | The Steward and the Porter. Run `#zoneshutdown zone bazaar` first |
| `sql/2026_11_13_03_highkeep_hall.sql` | The T1 hall: Highkeep version 60 and its NPCs. Apply while Highkeep is down |
| `quests/highkeep/player.pl`, `quests/highpasskeep/player.pl` | Hall commands (`place provisioner`) |
| `sql/2026_11_20_02_hall_provisioner.sql` | The Hall Provisioner merchant (npc 1200125) and its list. No spawn row |
| `sql/2026_11_20_03_hall_guild_banker.sql` | Hall Guild Banker (npc 1200126, class 66) in both T1 hall zones |
| `sql/2026_11_20_04_guild_hall_waypoint.sql` | The Waypoints map's Guild Hall entry |
| `sql/2026_11_21_01_guild_decor.sql` | Decoration tables and the store catalog (1,073 furniture models) |
| `sql/2026_11_21_02_guild_trophies.sql` | Boss trophy tables, the 43 raid portal bosses' models, the Hall Trophy NPC (1200127) |

Hooks in the rift snapshot (`utils/scripts/rift`):

- `quests/global/global_npc.pl` EVENT_DEATH_COMPLETE calls `plugin::GuildInfamyNPCDeath`.
- `quests/global/global_player.pl` EVENT_LEVEL_UP calls `plugin::GuildInfamyMaxLevel`.
- `plugins/raid_portal.pl` RaidPortalDeath calls `plugin::GuildInfamyRaid` once per paid raid.
- `lua_modules/rift_core.lua` `rift.complete` sets `gr_cleared_<instance>`, which the Guardian's death reads.

Deploy the plugin before the hooks: a hook that calls a missing plugin sub errors on every NPC death.

## Infamy

Settings are at the top of `plugins/guild_halls.pl`. Each award is per guild member credited, grouped by guild.

| Source | Infamy | Who is credited |
|---|---|---|
| Rift clear (Guardian killed in time) | tier / 10, at least 1 | Everyone in the rift |
| Raid portal boss | 25 x raid tier | Everyone assigned to the raid |
| Open-world raid boss (`nms_guild_infamy_bosses`) | 10 / 15 / 20 / 25 / 30 by era | The killer (or pet owner) and their raid or group in the zone |
| Guild's first kill of a boss | 5x, once per boss | |
| Member reaches `Character:MaxLevel` | 100, once per character | |

Open-world bosses in raid portal or rift instances don't pay through the boss list. A boss with several phases
pays once per zone copy per 30 minutes.

## The T1 hall: Highkeep

T1 is Highkeep's third floor (the noble quarters), zone version 60, one private instance per guild. The Porter
creates the guild's instance on first entry (data bucket `gh_hall_instance_<guild>_highkeep_60`), assigns the
member and renews it to 90 days on every entry. Version 60 has none of Highkeep's NPCs and no zone exits; its doors
are copied unlocked. In the hall: the Guild Hall Mystic, a banker (personal bank), a guild tribute master, the
Hearthkeeper (regen pool, like the guild hall's Aporia) and the Doorman (back to the Bazaar). The guild bank only
works in the old guild hall zone until Phase 2. NPC positions are first guesses until the #loc walk-through.

## Guild Hall Mystic (hall buffs)

Stands in the guild hall. A member who hails it gets every spell of the guild's blessings tier, and so does their
pet, at normal duration and with normal stacking. No cooldown, and no levitation spells. The leader buys tiers in order at the Steward;
the guild must own a hall. Spells and prices are `%GH_BUFF_TIERS` in the plugin.

| Tier | Infamy | Platinum | Spells |
|---|---:|---:|---|
| 1 | 2,500 | 100,000 | Temperance, Talisman of Altuna, Clarity, Swift Like the Wind, Shield of Thorns, Spirit of Wolf |
| 2 | 7,500 | 250,000 | Aegolism, Talisman of Kragg, Clarity II, Wondrous Rapidity, Shield of Blades, Spirit of Wolf |
| 3 | 15,000 | 500,000 | Virtue, Focus of Spirit, Gift of Brilliance, Visions of Grandeur, Flameshield of Ro, Spirit of Wolf |
| 4 | 30,000 | 1,000,000 | Virtue, Focus of Soul, Voice of Quellious, Speed of Vallon, Maelstrom of Ro, Protection of the Nine, Spirit of Wolf |
| 5 | 50,000 | 2,000,000 | Conviction, Focus of Soul, Clairvoyance, Speed of Salik, Nettle Shield, Ferocity, Spirit of the Predator, Spirit of Wolf |

## Hall amenities (2026-11-20)

The leader buys these at the Guild Steward (`buy <id>`), one level each, stored in `nms_guild_unlocks`. Settings are
`%GH_AMENITIES` and `%GH_AMENITY_SPAWNS` in the plugin.

| Id | Amenity | Min tier | Infamy | Platinum |
|---|---|---|---:|---:|
| `void` | The Hall Doorman also offers "go to The Void" (the rift hub spot) | T1 | 1,500 | 100,000 |
| `merchant` | Hall Provisioner (npc 1200125): food, drink, bandages and the common spell reagents | T1 | 2,000 | 100,000 |

The Porter records each hall instance's guild (data bucket `gh_hall_guild_<instance>`). The Hall Doorman checks
every 30 seconds and spawns the amenity NPCs that guild owns, so a purchase shows up within a minute; a hall entered
before 2026-11-20 needs one more trip through the Porter first. The Provisioner's default spot (-148, 80) is a first guess.

Placing: the leader stands anywhere in their own hall and says `place provisioner`; the Provisioner moves there,
facing the way the leader faces, and spawns there from then on (data bucket `gh_amenity_pos_<guild>_<id>`). Handled by
`quests/highkeep/player.pl` and `quests/highpasskeep/player.pl` (version 60 only). The full decoration placement
system is still to come.

## Phase 2: guild bank and map entry (2026-11-20, server build)

The Porter stamps the guild's current hall copy in the data bucket `gh_hall_current_<guild>` (`<instance>:<time>`,
re-stamped only when the copy changes). The server reads it:

- **Guild bank** (`GuildBankManager::CanUseHere`, `zone/guild_mgr.cpp`): every zone keeps its own copy of a bank in
  memory, so a guild's bank opens in one place only. A guild with a hall banks only in its current hall copy, at the
  Hall Guild Banker; a guild without one banks in the old guildhall zone as before. A changed stamp makes a zone drop
  and reload its copy, so nothing can be withdrawn twice.
- **Waypoints map** (`zone/nms_waypoints.cpp`): the Guild Hall entry (category 8) is lit while the guild has a hall
  copy open and sends the member there alone (never the group), at the row's coordinates.
- **Halls that don't expire**: nothing needed. A hall copy keeps no state of its own (amenities, spots and the bank
  are in the database), and the Porter reopens a lapsed copy; the map entry goes dark until it does.

## Decorations (Phase 3, 2026-11-21)

**Catalog:** every model in the client's `furniture*.eqg` archives (on-demand, so they draw in any zone) that an item
in the database names: 1,073 pieces in 9 categories, sorted by name keywords in the SQL. Prices: 5,000 (seating,
lighting, plants, banners and rugs), 10,000 (tables, storage, other), 25,000 (beds), 100,000 (statues and large,
which need a T3 hall). Change a price or category with an UPDATE on `nms_guild_decor_catalog`.

**Buying** (Guild Steward, leader only, from the treasury): hail and click [browse], or say `decorations`; categories,
10 per page, `find <word>` to search, `decor stored` for the guild's storage. Bought pieces go to storage.

**Placing** (in your own hall, leader and officers; `quests/<hall zone>/player.pl`):

| Say | Does |
|---|---|
| `decor` | Stored pieces with [place]: it goes where you stand, facing the way you face |
| `decor near` | Placed pieces within 40 feet, closest first, with [edit] |
| (clicked) turn left / right / around, move here, remove | Adjust one piece; remove puts it back in storage |

Placed pieces per hall: 25 at T1 (50, 75, 110, 150 at T2-T5). They're static ground objects tagged with the entity
variable `gh_decor`; the Hall Doorman's 30-second timer spawns what's missing and removes what's gone. When the guild
moves to another hall zone, pieces placed in the old one go back to storage (on the next Porter trip).

## Boss trophies (Phase 3, 2026-11-21)

Every raid portal kill (`GuildInfamyRaid`) adds a kill and the best raid tier to each credited guild's record in
`nms_guild_trophy_records`, under the same switch rule as Infamy. Records start on the day the SQL is applied.

**Buying** (Guild Steward, [browse] next to decorations, or say `trophies`): one trophy per boss the guild has
slain, 50,000 platinum from the treasury, leader only. It goes to storage.

**Placing** (in your own hall, leader and officers): `trophy` lists them with [place] or [edit], then turn left /
right / around, move here, remove (back to storage). No cap: there are 43.

**The look** follows the record, refreshed by the Hall Doorman's 30-second timer (`GuildTrophyLook`):

| Record | Shows |
|---|---|
| Any | The boss's own model (from `npc_types` when the SQL ran), a quarter of its size (3 to 6), named for the boss |
| Best raid tier 1-5 | Last name "Bronze / Silver / Gold / Platinum / Void - N kills" (player-race bosses would also get a tint; none are) |
| 10 / 25 kills | 1.25x / 1.5x size |
| 50 / 100 kills | A glow (nimbus 95), then a stronger one (13) |

When the guild moves to another hall zone, trophies placed in the old one go back to storage.

## Tables

- `nms_guild_halls`: Infamy, treasury platinum and hall tier per guild.
- `nms_guild_infamy_log`, `nms_guild_treasury_log`: every award, donation and purchase.
- `nms_guild_unlocks`: amenities bought and their level (`buffs` = Mystic tier, `void`, `merchant`).
- `nms_guild_first_kills`, `nms_guild_max_level`: one-time awards already paid.
- `nms_guild_decor_catalog`, `nms_guild_decor_owned`, `nms_guild_decor_placed`: the decoration store, storage and placed pieces.
- `nms_guild_trophy_bosses`, `nms_guild_trophy_records`, `nms_guild_trophies`: trophy models, each guild's raid kills, trophies bought.
- `nms_guild_infamy_bosses`: the open-world bosses that pay, by era.

To clear test data before going live:

```sql
TRUNCATE nms_guild_halls; TRUNCATE nms_guild_infamy_log; TRUNCATE nms_guild_treasury_log;
TRUNCATE nms_guild_first_kills; TRUNCATE nms_guild_max_level; TRUNCATE nms_guild_unlocks;
TRUNCATE nms_guild_trophy_records; TRUNCATE nms_guild_trophies;
```

## The stripped hall zone (2026-11-20)

The T1 hall moves from High Keep version 60 to **highpasskeep (412)**: High Keep's client files with the placeables,
signs, shields and wall art removed (build_hall_zone.py, a client-file tool kept outside the repo). Server side applied 2026-11-20:
`sql/2026_11_20_01_highpasskeep_hall.sql` (zone row v60, 51 unlocked doors and the 5 hall NPCs copied from High Keep
v60), High Keep's `.map`/`.nav`/`.wtr` copied to `highpasskeep.*`, and `quests/highpasskeep/` (copies of the High Keep
hall scripts). The Porter sends GMs (status 80+) there now; set `$GH_HALL_412_LIVE = 1` in `plugins/guild_halls.pl`
when the 6 client files ship in a patch (planned 2026-11-29). Until then players still use High Keep v60.
