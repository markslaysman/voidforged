# The Shifting Canopy (Silan Breach 911) - install

Silan's opening quest line. GPT drafted the dialogue and scripts, and Claude wired them up on 2026-12-19.
The user's choices that day:
- Chiang keeps the turned-in proofs.
- The Herald takes the Seam Key.
- Chiang re-issues a lost Writ or Seam Key.
- The echo-stone is separate from the charm.
- Kills credit the whole group.
- Players bind at the camp centre.
- Travel onward is by Guilan's translocator only: no walk-through gate.
- There is no Arena; Faecan stands at the jungle edge.
- There is no Nixie scene.
- The tower guards are slaveni (race 540).

## What it adds
- **Items** 980200-980209: the Triune Writ, four creature parts, the drone core, the echo-stone, the Lens, the kipee gland and the Seam Key.
  - The parts, cores and glands can be traded.
  - The Writ, stone, Lens and key are no-trade.
- **Quest mobs** 1230900-1230911:
  - Echo of the High Syndic, with 4 slaveni tower guards.
  - Arken plus 4 Goo Heads.
  - 6 Karavan drones.
  - 4 Goo seeps, which raise Goo-touched slaveni when hailed.
  - 12 kipees.
  - The Kirosta Brood-Scout, a rare 2-4 hour spawn.
  - The Breach Warden, quest-spawned, on the vampignon boss model (10230).
  - Fabric Shards.
- **Spawn changes:**
  - The Echo takes the throne-room boss group; the Kirosta Matriarch moves to Kitins Jungle.
  - Faecan moves to the edge of the jungle.
- **Loot:** the parts drop at 50% from rendor, ragus, cray and javing. Cores drop at 100%, glands at 60%.
- **Scripts:** all 13 camp NPCs, the new mobs, and a new player.lua.
  - The old walk-through gate is removed; Guilan's translocator now needs the Frontier Passage Flag plus Hailstone.
  - Shared modules: silan_core, silan_scar and silan_journal (the journal stays off because it has no task id).
- **Warden fight** (all in 1230910.lua):
  - 900k base HP, with rift tier scaling applied.
  - At 75, 50 and 25% it splits off 2 shards. If the shards aren't dead within 30 seconds, it heals 10%.
  - Every 30 seconds it slams for 9000 in a frontal cone.
  - At 50% it casts Root (230) on its target.
  - Each character has an 18 hour lockout.
- **Not included yet:** Sap Shards, factions, and named or Warden gear. Those come with the Silan loot layer.

## Steps (ops session, after the user's go)
```
cd ~/voidforged/src/docker && DB_NAME=peq LOGIN_DB_NAME=voidforged_login ./backup.sh
c=$(docker ps -qf name=db); docker exec -i $c sh -c 'mariadb -uroot -p"$MARIADB_ROOT_PASSWORD" peq' < silan_quest.sql
R=~/voidforged/runtime
cp $R/quests/rzsilan/player.lua $R/quests/rzsilan/player.lua.bak_20261219_gate
cp lua_modules/silan_core.lua lua_modules/silan_scar.lua lua_modules/silan_journal.lua $R/lua_modules/
cp quests/rzsilan/*.lua $R/quests/rzsilan/
```
Then restart rzsilan so the new npc_types and spawns load: run `#zoneshutdown rzsilan`, or use the idle-zone restart from zonekit deploy.sh.

## Checks
- The zone boots with no Lua errors in the zone log.
- Hailing the Herald and answering [The Shifting Canopy] gives the Writ; Chiang takes it.
- The seeps are hailable, and the Echo and Arken are up.
- The Warden appears when the Herald is given a Seam Key. With a GM character, use `#setbucket` on silan_step 7 and the proof buckets to test this.

Rerun after any change: `python gen_silan_quest.py` regenerates silan_quest.sql and 1230907.lua.
If gen_silan_spawns.py is ever rerun, run this file's SQL again afterwards.
