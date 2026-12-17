# Exodus offline harness

`mock_eq.lua` is a strict mock of the EQEmu zone process; the real modules and quest scripts run on it unmodified.

```
~/menagerie-tools/.venv-tests/bin/python test/run.py test/test_mock.lua    # the mock's own self-tests
~/menagerie-tools/.venv-tests/bin/python test/run.py test/scenarios.lua   # whole runs end to end (EXO_FUZZ=n: fuzz runs, default 200)
~/menagerie-tools/.venv-tests/bin/python test/run.py test/scenarios.lua crash heroic   # only scenarios whose name contains a word
```

Environment: `EXO_FUZZ=n` fuzz runs (`EXO_FUZZ_FROM=k` to replay one seed), `EXO_LAB_FUZZ=n` lab fuzz runs,
`EXO_SKILL=n` seeds per row of the skill lab (default 2; the tuning used 30), `EXO_DEBUG=1|2|3` report dumps.
The skill lab (`lab: skill profiles`) plays novice / learning / drilled raids (walking speed, regroup linger,
riddle think time, odds of answering chants, obeying brands and judgments, missing heralds, wrong answers and
bells) over the mixed 18 and 36 and prints clears, clear times, the drilled stage timeline and where the others
fail. `lab: sandbagging` compares an honest raid with a sandbagger (10 percent dps for 25 s after the seal), a raid
that grows 1.5x stronger at the towers and one that loses a third there. `lab: Venril's Dominion` runs the
drilled 36 of seed 4 and asserts nobody stays more than 15 s alive in his hunted section and that he wipes it.

Wording: scenarios read the explicit (GM) lines (`cfg.text.hints = "explicit"`, set in `load_modules`, so it
survives a crash); `setup{ hints = "vague" }` plays the live lines (the gm toolkit scenario, the lab 36 fuzz, every
even seed of the fuzz). Unit tests: `test_director` / `test_stages` set explicit at load; their "vague:" tests
check the live lines carry no instruction (percent, seconds, sections, stand/move/kill/...) and the mark icons.
`gm toolkit` covers gm mode with plain players, permissions, size, pay off, skip, cast, venril, end, reset and
assisted (no records); `test_hub` the gm-mode launch rules.

## Writing a scenario

```lua
local W = require("mock_eq")            -- installs the global `eq`, replaces os.time
W.reset()                               -- clean world; drops package.loaded["exodus_*"]; keeps config below
W.set_zone("karnor", 102, 62, 1000)     -- default already; also registers instance 1000 (2 h)
W.npc_types[1210210] = { name = "Captain_Veyr", hp = 2000000000, mindmg = 1, maxdmg = 2 }
eq.set_data("exo_mode", "test")
local gm = W.add_client{ name = "Gm", char_id = 9, admin = 255, gm = true, x = -745, y = -100, z = 12.6 }
local ctl = W.spawn(1210201, 0, 0, 0, 0)  -- runs quests/karnor/v62/1210201.lua event_spawn
W.enter_zone(gm)                        -- player.lua event_enter_zone
W.say(gm, "exo seal")                   -- player.lua event_say + event_say of NPCs within 200
W.advance(25)                           -- 25 one-second steps: movement, stuns, timers
local veyr = W.npcs(1210210)[1]
W.hit(gm, veyr, 50000)                  -- NPC event_damage_taken, override, HP, death events
W.npc_hits(veyr, gm, 9000, 334)         -- player event_damage_taken / event_death (cancel) / death_complete
assert(W.saw(gm, "measure"))            -- substring search in gm's messages
```

Scripts: NPC `<type>.lua` is looked up in `W.quest_root/<zone>/v<version>/` then `W.quest_root/<zone>/`; the player
script likewise (`player.lua`). Override with `W.load_npc_script(path, type_id)` / `W.load_player_script(path)`.
Each file gets its own environment (globals fall back to `_G`) and is loaded once, shared by all NPCs of the type,
as in the engine. `W.reset()` keeps configuration: `W.quest_root`, `W.npc_types`, `W.engine_src`, `W.allow`ed methods.

### Scenario API (not engine API)

| Call | Does |
|---|---|
| `W.client{name, char_id, account_id, admin, gm, hp, max_hp, x, y, z, h, level, class}` | a character, not in zone |
| `W.add_client{...}` / `W.connect(c)` | put in zone silently (new entity id each entry, like zoning) |
| `W.enter_zone(c[, x, y, z])` / `W.disconnect(c)` / `W.linkdead(c[, false])` | with `event_enter_zone` / `event_disconnect` / `IsLD()` |
| `W.move(c, x, y, z)` | move a client |
| `W.say(c, text[, npc])` | player `event_say`, then NPC `event_say` (only `npc` if given) |
| `W.click_link(c, label_or_text)` | says the text of the latest `eq.say_link` with that label |
| `W.click_door(c, door_id)` / `W.try_zone(c, zone_id[, inst])` | player events; returns the script's value; door toggles if not blocked; zoning leaves unless < 0 |
| `W.add_door{door_id, name, x, y, z, h, open}` / `W.door(id)` | doors (`W.state(door).open`; the engine has no IsOpen) |
| `W.spawn(type, x, y, z, h)` / `W.pet(owner, {type_id, name})` / `W.npcs([type])` | NPC handles |
| `W.hit(att, npc, amt[, spell_id[, skill]])` / `W.npc_hits(npc, c, amt[, spell_id])` | damage as `Mob::Damage` (`attack.cpp:4364`); returns damage landed. spell_id defaults to 65535 (melee). Only `amt > 0` reaches the runes and the event (`:4423`): a miss (0) or an avoided hit (negative) never does. Test fields `rune` / `spell_rune` on a client absorb melee / spell damage first (fully absorbed melee arrives as DMG_RUNE -6, spell as 0, `:4506`/`:4514`) |
| `W.hits` / `W.fx` / `W.knockbacks` / `W.buff_log` | every landed hit `{ t, victim, char_id, before, max, landed, attacker, spell_id, tic }`; cosmetic packets (SendBeginCast, SendSpellEffect); DoKnockback pushes on clients; ApplySpellBuff calls |
| `W.calls` / `W.timer_cpu` / `W.timer_calls` / `W.timer_n` | cost probe: every binding and `eq.*` call is counted; CPU seconds and calls spent inside NPC timers (the controller tick) and how many ran. `W.call_names = {}` also counts by name |
| `W.buff_spells` | the buff spells the mock knows (from `spells_new`); ApplySpellBuff of any other id fails the test. Buffs expire after ticks × 6 s; BuffFadeBySpellID / BuffFadeDetrimental / BuffFadeAll remove them |
| `W.mez(npc[, false])`; fields `npc.rooted`, `npc.speed` (40/s), `npc.mezzed` | conditions (Stun via the real `Stun(ms)`) |
| `W.make_raid(leader, {members})` / `W.make_group(...)` | for `GetRaid()/GetGroup()` |
| `W.advance(n)` / `W.time` | time; `os.time()` returns `W.time` |
| `W.texts(c[, needle])` / `W.saw(c, needle)` / `c.log` / `W.messages` | messages `{t, kind, color, text, from, to, char_id}`; kinds msg, marquee, say, shout, emote, world, zone_emote |
| `W.buckets[k] = {v, exp}` / `W.bucket(k)` | data buckets |
| `W.links`, `W.world`, `W.speech`, `W.casts`, `W.moves`, `W.debug_log`, `W.timers()`, `W.instance(id)` | records |
| `c.zoned_to` | where a client went when it left (`{zone_id, instance_id, x, y, z}`; `zone_id = "bind"` after death) |
| `W.state(obj)` / `W.as(state, kind)` | internal table behind an object / object of a kind |
| `W.reload_quests()` / `W.crash()` | `#reloadquest` or a new zone process: script envs and `exodus_*` modules load again (NPCs that stay up get the new script on their next event); `crash` also removes every NPC (clients, buckets, time stay) |
| `W.allow(kind, name, fn[, sigs])` | add a method the mock lacks; refused unless the engine binds it. `fn(state, ...)` (`eq`: `fn(...)`); sigs like `{ "n,s", "n,s,n" }` |

## What is strict

- Unknown method/field on any object or `eq` → error naming it, saying whether the engine has it (the mock greps
  `W.engine_src`, the `zone/` folder) and on which class (`cast first`).
- Overloads are matched like luabind: argument count and types (`n` number, `s` std::string, `S` const char* (nil ok),
  `b` boolean, `m` Mob, `c` Client, `N` NPC). A numeric string is not a number, a number is not a string, nil is not a
  Mob, a Mob is not a Client.
- Static types: `eq.spawn2`, `GetMobID`, `GetHateTop`, `GetOwner`, hate entries' `.ent`, `group:GetMember` are Mobs;
  `raid:GetMember`, `GetClientByCharID` are Clients; `GetNPCByID`/`GetNPCList` are NPCs; `e.self` is NPC/Client.
- Lookups that miss return an invalid stub (`.valid == false`) that errors on any call. Objects of entities that
  died, depopped or left are stale: `.valid == false`, calls error. During `event_death_complete` the NPC is still valid.
- `ModifyNPCStat` errors on a stat name the engine would silently ignore.
- `eq.set_timer` outside any event errors (no owner). Timers repeat until stopped; period = ceil(ms / 1000) s.
- Printf: `Message`, `Say`, `Shout`, `Emote`, `world_wide_message`, `zone_emote` error on a `%` not in `%%`, and store
  the text with `%%` → `%`. `SendMarqueeMessage` is not formatted by the engine (strcpy): `%%` there is the error.

## Engine behaviour mirrored (and simplifications)

- Buckets: TTL string "N" seconds or "Ns|m|h|d|y"; expired when `expires < now`; unset → "".
- Damage: NPC victims add the attacker to their hate list (hate = damage) and fire `event_combat` (joined) on first
  hate; `event_damage_taken` return > 0 replaces, < 0 zeroes. HP ≤ 0 → `event_death` (non-zero cancels; HP left as
  set or 1) → `event_death_complete` → removed. Invulnerable mobs take nothing. Clients: same with the player script;
  a real death removes them from hate lists and sends them to bind (they leave the zone).
- `Kill()` = `Death(this, ...)`: no damage event, `e.other` is the victim itself.
- `MovePC` uses instance 0: inside an instance it leaves the zone. `MovePCInstance` to this zone+instance teleports.
- `SetHP` clamps to max. `ModifyNPCStat("max_hp")` lowers HP above it, never raises it.
- `FindDoor` / `GetDoorsByDoorID` find by door id; `GetDoorsByID` by entity id.
- Simplified: NPC `event_say` goes to every NPC within `W.say_range` (the engine: the client's target, plus
  proximity-say NPCs). No corpses, spells (casts are only recorded; buffs only those in W.buff_spells, which include the mark icons;
  a duration of -1 is permanent as in the engine; out-of-zone clients' buffs do not tick), aggro radius, AI melee, regen,
  `event_damage_given`, global player script. Movement is straight-line at `npc.speed` (walk = half).

## Mock method → engine binding (`zone/`)

| Kind | Methods (file:line of the `.def`) |
|---|---|
| eq | assign_to_instance_by_char_id `lua_general.cpp:6085`, check_instance_by_char_id `lua_general.cpp:6090`, create_instance `lua_general.cpp:6072`, cross_zone_message_player_by_char_id `lua_general.cpp:6576`, debug `lua_general.cpp:6149`, delete_data `lua_general.cpp:6059`, depop `lua_general.cpp:5923`, depop_all `lua_general.cpp:5927`, destroy_instance `lua_general.cpp:6073`, get_characters_in_instance `lua_general.cpp:6083`, get_data `lua_general.cpp:6055`, get_data_expires `lua_general.cpp:6056`, get_data_remaining `lua_general.cpp:6173`, get_entity_list `lua_general.cpp:6106`, get_instance_timer `lua_general.cpp:6079`, get_instance_timer_by_id `lua_general.cpp:6080`, get_remaining_time `lua_general.cpp:5906`, get_zone_id `lua_general.cpp:6110`, get_zone_instance_id `lua_general.cpp:6117`, get_zone_instance_version `lua_general.cpp:6118`, get_zone_long_name `lua_general.cpp:6112`, get_zone_short_name `lua_general.cpp:6115`, has_timer `lua_general.cpp:5905`, remove_from_instance_by_char_id `lua_general.cpp:6089`, say_link `lua_general.cpp:6050`, set_data `lua_general.cpp:6057`, set_proximity `lua_general.cpp:5964`, set_timer `lua_general.cpp:5908`, spawn2 `lua_general.cpp:5899`, stop_all_timers `lua_general.cpp:5919`, stop_timer `lua_general.cpp:5912`, unique_spawn `lua_general.cpp:5900`, update_instance_timer `lua_general.cpp:6074`, world_wide_message `lua_general.cpp:6708`, zone_emote `lua_general.cpp:6015` |
| entity | CastToClient `lua_entity.cpp:193`, CastToMob `lua_entity.cpp:197`, CastToNPC `lua_entity.cpp:198`, GetID `lua_entity.cpp:200`, IsClient `lua_entity.cpp:204`, IsCorpse `lua_entity.cpp:205`, IsDoor `lua_entity.cpp:206`, IsMob `lua_entity.cpp:209`, IsNPC `lua_entity.cpp:210` |
| mob | AddToHateList `lua_mob.cpp:3552`, ApplySpellBuff `lua_mob.cpp:3558`, BuffFadeAll `lua_mob.cpp:3584`, BuffFadeBySpellID `lua_mob.cpp:3591`, BuffFadeDetrimental `lua_mob.cpp:3592`, CalculateDistance `lua_mob.cpp:3596`, CastSpell `lua_mob.cpp:3615`, ChangeSize `lua_mob.cpp:3635`, Damage `lua_mob.cpp:3654`, DeleteEntityVariable `lua_mob.cpp:3692`, Depop `lua_mob.cpp:3693`, DoKnockback `lua_mob.cpp:3706`, Emote `lua_mob.cpp:3722`, EntityVariableExists `lua_mob.cpp:3723`, FaceTarget `lua_mob.cpp:3724`, FindBuff `lua_mob.cpp:3725`, GMMove `lua_mob.cpp:3733`, GetClass `lua_mob.cpp:3777`, GetCleanName `lua_mob.cpp:3781`, GetCloseMobList `lua_mob.cpp:3782`, GetEntityVariable `lua_mob.cpp:3800`, GetHP `lua_mob.cpp:3810`, GetHPRatio `lua_mob.cpp:3811`, GetHateAmount `lua_mob.cpp:3817`, GetHateList `lua_mob.cpp:3828`, GetHateListClients `lua_mob.cpp:3832`, GetHateListCount `lua_mob.cpp:3840`, GetHateRandom `lua_mob.cpp:3841`, GetHateRandomClient `lua_mob.cpp:3843`, GetHateTop `lua_mob.cpp:3845`, GetHateTopClient `lua_mob.cpp:3847`, GetHeading `lua_mob.cpp:3849`, GetInvul `lua_mob.cpp:3856`, GetLevel `lua_mob.cpp:3861`, GetMaxHP `lua_mob.cpp:3871`, GetMaxMana `lua_mob.cpp:3873`, GetNPCTypeID `lua_mob.cpp:3883`, GetName `lua_mob.cpp:3884`, GetOwner `lua_mob.cpp:3889`, GetOwnerID `lua_mob.cpp:3890`, GetRace `lua_mob.cpp:3899`, GetSpecialAbility `lua_mob.cpp:3913`, GetTarget `lua_mob.cpp:3918`, GetX `lua_mob.cpp:3932`, GetY `lua_mob.cpp:3933`, GetZ `lua_mob.cpp:3934`, Heal `lua_mob.cpp:3946`, HealDamage `lua_mob.cpp:3947`, InterruptSpell `lua_mob.cpp:3949`, IsCasting `lua_mob.cpp:3961`, IsEngaged `lua_mob.cpp:3966`, IsMezzed `lua_mob.cpp:3977`, IsMoving `lua_mob.cpp:3978`, IsPet `lua_mob.cpp:3980`, IsRooted `lua_mob.cpp:3987`, IsStunned `lua_mob.cpp:3990`, Kill `lua_mob.cpp:3998`, Message `lua_mob.cpp:4002`, RunTo `lua_mob.cpp:4036`, Say `lua_mob.cpp:4037`, SendBeginCast `lua_mob.cpp:4048`, SendSpellEffect `lua_mob.cpp:4052`, SetAppearance `lua_mob.cpp:4060`, SetEntityVariable `lua_mob.cpp:4071`, SetHP `lua_mob.cpp:4079`, SetHate `lua_mob.cpp:4080`, SetHeading `lua_mob.cpp:4083`, SetInvul `lua_mob.cpp:4085`, SetMana `lua_mob.cpp:4088`, SetLevel `lua_mob.cpp:4086`, SetPseudoRoot `lua_mob.cpp:4092`, SetRunning `lua_mob.cpp:4094`, SetSpecialAbility `lua_mob.cpp:4096`, SetTarget `lua_mob.cpp:4098`, Shout `lua_mob.cpp:4105`, SpellFinished `lua_mob.cpp:4109`, StopNavigation `lua_mob.cpp:4116`, Stun `lua_mob.cpp:4117`, TempName `lua_mob.cpp:4119`, UnStun `lua_mob.cpp:4125`, WalkTo `lua_mob.cpp:4126`, WipeHateList `lua_mob.cpp:4130` |
| client | AccountID `lua_client.cpp:3778`, AddAlternateCurrencyValue `lua_client.cpp:3781`, Admin `lua_client.cpp:3805`, ChangeLastName `lua_client.cpp:3843`, CharacterID `lua_client.cpp:3846`, CheckTitle `lua_client.cpp:3776`, EnableTitleSet `lua_client.cpp:3886`, GetAlternateCurrencyValue `lua_client.cpp:3918`, GetGM `lua_client.cpp:3992`, GetGroup `lua_client.cpp:3994`, GetRaid `lua_client.cpp:4036`, IsDead `lua_client.cpp:4093`, IsGrouped `lua_client.cpp:4096`, IsLD `lua_client.cpp:4098`, IsRaidGrouped `lua_client.cpp:4101`, IsSitting `lua_client.cpp:4102`, MovePC `lua_client.cpp:4129`, MovePCInstance `lua_client.cpp:4136`, SendMarqueeMessage `lua_client.cpp:4217`, SetAlternateCurrencyValue `lua_client.cpp:4239`, SetGM `lua_client.cpp:4280`, SummonItem `lua_client.cpp:4328` |
| npc | ChangeLastName `lua_npc.cpp:990`, GetGrid `lua_npc.cpp:1014`, GetMaxDMG `lua_npc.cpp:1023`, GetMinDMG `lua_npc.cpp:1026`, GetNPCHate `lua_npc.cpp:1032`, GetSwarmOwner `lua_npc.cpp:1056`, IsOnHatelist `lua_npc.cpp:1068`, ModifyNPCStat `lua_npc.cpp:1076`, MoveTo `lua_npc.cpp:1077` |
| door | ForceClose `lua_door.cpp:279`, ForceOpen `lua_door.cpp:281`, GetDisableTimer `lua_door.cpp:283`, GetDoorID `lua_door.cpp:292`, GetDoorName `lua_door.cpp:293`, GetHeading `lua_door.cpp:297`, GetID `lua_door.cpp:298`, GetKeyItem `lua_door.cpp:301`, GetLockPick `lua_door.cpp:302`, GetOpenType `lua_door.cpp:304`, GetX `lua_door.cpp:308`, GetY `lua_door.cpp:309`, GetZ `lua_door.cpp:310`, SetDisableTimer `lua_door.cpp:315`, SetKeyItem `lua_door.cpp:320`, SetLockPick `lua_door.cpp:322`, SetOpenType `lua_door.cpp:324` |
| entity_list | FindDoor `lua_entity_list.cpp:855`, GetClientByCharID `lua_entity_list.cpp:866`, GetClientByID `lua_entity_list.cpp:867`, GetClientByName `lua_entity_list.cpp:868`, GetClientList `lua_entity_list.cpp:870`, GetDoorsByDoorID `lua_entity_list.cpp:878`, GetDoorsByID `lua_entity_list.cpp:879`, GetDoorsList `lua_entity_list.cpp:880`, GetMob `lua_entity_list.cpp:885`, GetMobByNpcTypeID `lua_entity_list.cpp:887`, GetMobID `lua_entity_list.cpp:888`, GetMobList `lua_entity_list.cpp:889`, GetNPCByID `lua_entity_list.cpp:890`, GetNPCByNPCTypeID `lua_entity_list.cpp:891`, GetNPCList `lua_entity_list.cpp:893`, IsMobSpawnedByNpcTypeID `lua_entity_list.cpp:917`, RemoveFromHateLists `lua_entity_list.cpp:929` |
| raid | GetID `lua_raid.cpp:183`, GetLeader `lua_raid.cpp:192`, GetLeaderName `lua_raid.cpp:193`, GetMember `lua_raid.cpp:185`, IsLeader `lua_raid.cpp:190`, IsRaidMember `lua_raid.cpp:194`, RaidCount `lua_raid.cpp:196` |
| group | GetID `lua_group.cpp:153`, GetLeader `lua_group.cpp:154`, GetLeaderName `lua_group.cpp:155`, GetMember `lua_group.cpp:157`, GroupCount `lua_group.cpp:159`, IsGroupMember `lua_group.cpp:162`, IsLeader `lua_group.cpp:164` |

Client additions for the seal's refresh: GetMaxEndurance `lua_client.cpp:4021`, SetEndurance `lua_client.cpp:4275` (test fields `mana`, `endur`; `W.client{ max_mana, max_endur }`).
