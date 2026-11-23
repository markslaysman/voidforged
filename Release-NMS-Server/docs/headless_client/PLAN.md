# Headless client plan

This is a client that speaks the EverQuest RoF2 network protocol itself, so a
test character can log in and play on the server with no game client running.
The goals are autonomous test characters and regression runs after builds.

Code: `utils/headless_client/` (start with `run.py`; the package is `hc/`).

## Language: Python (stdlib only)

Two options were weighed:

| | Link EQEmu `common` (C++) | Fresh implementation (Python) |
|---|---|---|
| Protocol code | Reuse `DaybreakConnectionManager`, the RoF2 patch encoders and the structs | Rewrite the Daybreak session (~400 lines) and the packet layouts we need |
| Build | Needs the full dependency tree (libuv, fmt, cereal, mbedtls, MySQL headers via common) and a CMake target; slow on this low-RAM PC; never on the live box | None. Runs anywhere Python 3.10+ runs |
| Iteration | Rebuild for every change | Edit and rerun |
| Behaviour scripting (phase 4) | C++ or an embedded Lua | Plain Python with asyncio |
| Docker on the box (phase 5) | Image with the build toolchain or a copied binary | `python:3-slim` plus this folder, about 50 MB, easy memory cap |
| Risk | Encoders run server→client only; for client→server we would invert them by hand anyway | Must keep layouts in step with `rof2.cpp`; layouts are stable (RoF2 is frozen) |

**Choice: Python.** The server side is the reference, so the client only has to
mirror it. The parts that would be reused from C++ (Daybreak and struct
layouts) are small, while the build cost and the risk to the box are not. The
old C++ `hc/` folder at the repo root is an unfinished EQEmu headless client
from upstream. It is kept only as a reference.

The only crypto needed is the loginserver's DES-CBC with an all-zero key. It
is implemented in `hc/des.py`, so nothing needs installing.

## Layout

```
utils/headless_client/
  run.py                 CLI: one character, login -> zone -> stay
  config.example.json    copy to config.local.json (gitignored) and fill in
  hc/daybreak.py         reliable UDP session (common/net/daybreak_connection.cpp)
  hc/des.py              loginserver DES (loginserver/encryption.cpp)
  hc/opcodes.py          reads utils/patches/patch_RoF2.conf + login_opcodes_sod.conf
  hc/client.py           login, world, zone flows; packet log
  hc/spawn.py            RoF2 spawn packet parser (ENCODE(OP_ZoneSpawns))
  logs/                  per-run packet logs (gitignored)
```

Opcode numbers are read from the server's own `.conf` files, so they never
drift from what the server uses.

## Protocol notes (from the server source)

- **Daybreak:** protocol fields are big-endian, app payloads little-endian.
  The CRC is the low 2 bytes of `crc32(key as 4 LE bytes + packet)`, appended
  big-endian. Encode passes come from the SessionResponse (login/world/zone
  currently use none). Stream 0 only. Big packets are sent as fragments, and
  the first fragment carries the total size. Acks are cumulative.
- **Login** (port 5999, SoD/RoF2 opcodes):
  1. SessionReady → ChatMessage.
  2. Login (10-byte base header, then the DES block `user\0pass\0`). The
     server's size check counts the 2-byte opcode, so add nothing after the
     block. → LoginAccepted (DES; ls account id at +8, key at +12). The
     client never logs this packet, because zero-key DES is as good as
     plain text.
  3. ServerListRequest → ServerListResponse.
  4. PlayEverquestRequest → PlayEverquestResponse.
  - A login name the server doesn't know creates a new account
    (auto-create is on).
- **World** (port 9000):
  1. SendLoginInfo (488 bytes, `"<lsid>\0<key>\0"`). The server replies with
     GuildsList, LogServer, ApproveWorld, EnterWorld, PostEnterWorld,
     ExpansionInfo and SendCharInfo.
  2. EnterWorld (name) → MOTD, SetChatServer and ZoneServerInfo (ip, port).
     The client then drops world.
- **Zone:**
  1. ZoneEntry (76 bytes; the server identifies the client version by this
     length) → PlayerProfile, our own spawn (OP_ZoneEntry), inventory and more.
  2. ReqNewZone → NewZone.
  3. ReqClientSpawn → doors, objects, zone points, SendExpZonein, ClientReady
     and WorldObjectsSent.
  4. The client sends WorldObjectsSent (the server sends the zone-in packets),
     then ClientReady (CompleteConnect).
  5. After that the client sends ClientUpdate (46 bytes, spawn id + position)
     every few seconds, plus Daybreak keepalives. The server drops a session
     after 60 s of silence.
  6. The client also sends OP_FloatListThing (movement history, one 17-byte
     entry) every 30 s. Without it the MQGhost check in
     `zone/cheat_manager.cpp` flags the character every 70 s.
- **Leaving:** Camp starts the server's camp timer (29 s, 0.1 s in the
  Bazaar), and the server saves when it fires. The client then sends Logout,
  and the server replies and disconnects. That's what the real client does.
- **Patch check (Custom:ServerAuthStats):** a client that never answers is
  told "You are not using the latest ... client" every 6 s from about 20 s
  after zone-in, and is moved to the Bazaar after 66 s (`client_process.cpp`).
  The patched client answers automatically (`FireCAuthHandshake` in
  `eqgame_dll/eqgame.cpp`). OP_ServerAuthStats stat key 1 carries the class
  bitmask, and the client sends OP_CAuth (260 bytes) with the 8-byte
  `bitmask * spawn_id` XOR'd with the server's auth key. OP_CAuth is a
  connected-only opcode, so it is sent after ClientReady, and the server
  echoes it back when accepted. The key lives only in `config.local.json`
  (`cauth_key`), and the packet is never logged.
- World sends the zone as its configured address (the tailnet one), and that
  works from the LAN too. Zone sessions use the compression pass; login and
  world use none.

## Phases

1. **Log in and stay in zone (this milestone).** Go through login, server
   select, world and character select; zone in; stay connected with keepalives
   and position; log every packet. Done when the character shows in game and
   stays 10+ minutes.
2. **Movement and pathing.** **Walking done 2026-11-22** (`hc/navmesh.py`,
   `hc/movement.py`):
   - Loads the server's Detour navmesh. That's `maps/nav/<zone>.nav`, or
     `<zone>_vN.nav` when it's the one that covers our position.
   - Finds paths the way the server's FindPath does: nearest polygon, A* with
     the same area costs, then the funnel algorithm.
   - Walks with ClientUpdate every 0.25 s at the server's NPC run speed
     (runspeed x 40 x 0.58, about 16 units/s). It keeps the player's height
     above the detail mesh.
   - Takes the server's word when it moves us (summon, #goto).
   - Behaviours in config: `stand`, `goto` (a list of points) and `wander`
     (random reachable points within a radius).
   - Test: 25 walks in the Bazaar, all complete. No warp or ghost flags, and
     the saved position matched the client's.
   - Maps aren't in git. Copy `<runtime>/maps/nav/<zone>*.nav` into
     `utils/headless_client/maps/nav/` (gitignored) or set `maps_dir`.
   - **Finished 2026-11-22:**
     - **Zone lines:** walk into the zone line region (from the water map),
       send OP_ZoneChange, then go back to world with the zoning flag and
       zone in. There's no new login.
     - **Doors:** OP_SpawnDoor is parsed, OP_ClickDoor is sent, and a
       teleport door's OP_RequestClientZoneChange is answered.
     - **Water and lava:** the server's navmeshes have no liquid flags, so
       polygons are tagged from `maps/water/<zone>.wtr` (`hc/watermap.py`).
       Paths skip lava by default.
     - **Moves started by the server** (portals, summons, the patch check)
       carry on in the new zone.
     - Behaviour is a list of `steps` in the config (`hc/script.py`): stand,
       wander, goto, zone_line and click_door.
     - Tested live: Bazaar → Shadowhaven → Bazaar by zone line, door IT78 to
       East Commonlands, and 3.5 minutes there with the patch check answered.
   - Not done: `.map` line of sight for when the navmesh is missing.
3. **Targeting, melee and casting.** Track spawns (ZoneEntry/NewSpawn/
   DeleteSpawn/MobUpdate/HPUpdate). Then: target (TargetMouse), auto attack,
   cast (CastSpell / BeginCast / InterruptCast), mem spells from the player
   profile's spell book, sit and stand to rest, track buffs.
   Parse PlayerProfile for stats, spells and buffs.
4. **Grouping.** Invite, follow and disband (GroupInvite/GroupFollow/
   GroupUpdate). Accept invites from named players. Several headless characters
   group with each other, within the 2-per-IP limit, or from a GM account.
5. **Scripted behaviour layer.** Scenarios built from a small set of primitives
   (say, hail, target, move to, wait for spawn/message, attack until dead, loot,
   zone). Later anti-cheat checks to satisfy as features land: warp and speed
  (move at real run speed), fast-mem, and the AntiCheat spawn appearance. The
  first scenario is "run a rift": hail the Rift Keeper, zone in,
   clear, loot, leave. Each scenario reports pass/fail plus the packet log, so it
   can serve as a post-build regression check.
6. **Unattended on the box.** A Docker container (`python:3-slim`, this folder,
   `--memory 128m`) on the box's compose network. It talks to login/world/zone
   by service name or the LAN IP. Credentials come from a mounted, gitignored
   file. It runs after the nightly build or on demand, and writes reports to
   `~/voidforged/headless/`.

## Stretch goals (2026-11-22)

1. **Merric, Sylvie and Nixie play on their own**, rifts included. The bot
   decides spells, burns and timing; the user's MQ2/AutoCombat settings give
   the starting rules. Needed first:
   - Phase 3, plus:
     - spells and abilities (spell bar, buffs, mana, cooldowns, pets);
     - group play (follow, assist, heal and buff each other, loot);
     - a priority-based decision layer;
     - the rift flow (Rift Keeper, tiers, champion affixes, claims).
   - Blockers: World:MaxClientsPerIP 2 (a third client needs a GM account or
     the user's go to change it), and each account's credentials in
     `config.local.json`.
   - These are real characters, so new behaviour is tried on Testtest first.
2. **Gear chosen for each class, and dynamic items rerolled for the best
   rolls.** Scoring builds on the dynamic items system:
   - `dynamic_affix_pool` gives each class's affix weights and min/max rolls.
     The weights act as a class stat value table, and the ranges show how
     close a roll is to the top. Use #dyninfo's compare and roll ranges
     (`zone/dynamic_items.cpp`).
   - Set bonuses, tier ladders and the uncapped % stats (DynamicItemPctCap 0)
     also count.
   - Rerolls spend real currency, so each session and item gets a budget and
     an "accept above X% of max" stop, and every reroll is logged.
   - **AA spending** is decided in the same place: rank the AAs each class
     can buy by the same class values, and spend points as they come in.
3. **The MQ2 AI personas, run headless.** The persona package
   (`aipersona_bridge.py` plus one Lua script per toon) talks through files:
   - `inbox/<Name>.log` lines: time, kind, channel, receiver, speaker, text.
   - `outbox/<Name>.log` lines: time, channel, text.
   - `state.txt`: group members.

   The headless client writes the inbox from the packets it reads and sends
   the outbox lines as real chat, so the bridge runs unchanged. It can run on
   the box next to the clients, which frees the streaming PC. The characters
   talk to Taurus through ordinary tells, say and group chat.

   Later, each persona gets its own Discord bot user. The user creates the
   applications and tokens; the tokens stay in a gitignored config on the box.
   They post in character from the same persona and game memory.
4. **Combat rules from Triune.** The user's Triune loadouts
   (`config/triune_loadout__<Name>.lua`) already define each gem's rule:
   spell, target (current target, me then group), condition (target HP <=,
   has Poison), %, burn-only and min XTarget. The decision layer reads them
   as they are.
5. **AI on any budget.** The bot plays on rules (Triune loadouts, scoring
   tables) and needs no AI. AI is only for persona talk and the occasional
   judgement call, through one small adapter chosen in config:
   - **Local and free:** Ollama, LM Studio, llama.cpp, KoboldCpp. All of
     these speak the OpenAI-style API.
   - **Cheap cloud:** Gemini (the personas' current setup), OpenRouter, Groq.
   - **Paid:** OpenAI, Anthropic, Mistral.
   - **"none":** canned lines from the persona files.

   Each character can use a different backend. A calls-per-hour budget and
   a cheap/better model split keep costs down. Keys stay in local config or
   environment variables.
6. **A bot's whole life, from character creation to rifts (2026-11-23).**
   One bot does everything a new player would, with no one stepping in:
   - **Class selection:** picks its race and starting class at creation, and
     later its other classes on this multiclass server, aiming at a role mix
     (for example, a pet caster or a healer hybrid). The choice is part of
     the routine and is recorded with why.
   - **Character creation:** makes the character through world (name, race,
     class, deity, start city, stats).
   - **Leveling:** picks zones that suit its level, hunts, rests, and
     moves on as it outgrows them.
   - **Flagging:** follows the flag and key quests (progression, planes,
     Void unlocks) as steps it can check and resume.
   - **Gearing:** keeps upgrades, buys spells and gear, scribes new spells,
     rebuilds its spell sets and spends AAs as it goes.
   - **Rifts:** once it is ready, joins the rift loop like Merric, Sylvie and
     Nixie.

   Once each role (tank, melee, priest, caster, pet class, bard) has had its
   first bot, a new bot is mostly configuration: an account, a name, and the
   class plan it chose.

## Decisions the bot makes itself

The user's rule (2026-11-22): the characters run with no intervention, so
every open question becomes something the bot decides, with a safe default
that can be improved later.

1. **Rule order:** heals ("my HP <="), then cures, mana, buffs, then damage,
   in gem order inside each group.
2. **Burns:** burn_only rules fire on a named mob (Triune's "boss"). Later:
   rift and raid bosses, and fights going badly.
3. **Buffs:** the buff planner (`hc/buffplan.py`, a copy of the server's
   CheckStackConflict) casts a buff only when it would stack or improve on
   what's there. It refreshes when 3 tics are left. A buff that lands but
   never shows is dropped for 10 minutes.
4. **Spell bar:** the bot's own (`hc/spellbar.py`). It memorizes loadout
   spells missing from the bar, and swaps a gem doing nothing (a buff
   blocked by a lasting buff, or an unused spell) for the blocker from its
   own book, or else the newest useful self buff that would stack.
5. **Discs, AAs and clickies:** loadout discs, AAs and clickies fire from
   their rules. Clicky buffs we carry with unlimited charges are kept up
   on their own. Only named or lasting-buff clickies are ever clicked
   (some clicks are quest hooks, such as Timeshift's weapon cycle).
6. **Downtime buffing:** follows each loadout's `downtime_buffing`.
7. **Gear** (`hc/gear.py`): items score in HP-equivalent points from the
   stats they actually have (dynamic rolls included), their augments,
   worn and focus effects, and the armor set bonuses they keep or break.
   Weights come from all of a multiclass character's classes, tilted by
   the loadout style. Between fights the bot wears one bag item at a time
   that beats the current one by 10 points and 3%. Weapons, the power
   source and attuneable items that are not bound yet are never swapped
   (decisions for later).
8. **Loot** (`hc/loot.py`): each personal loot offer is inspected (an item
   link click) and answered: keep upgrades, better weapons, augments,
   and NO DROP items; sell the rest when it has a price, quest items
   included (set `keep_quest_items` to keep anything a quest script mentions,
   data/quest_items.txt, a read-only export of the item ids in quests,
   plugins and lua_modules); leave it to expire
   when there's neither a price nor room. It never destroys or passes loot.
   `loot_keep` in the config is a list of names that are always kept.
   Selling (`hc/merchant.py`): when the bags get low on room (6 free slots,
   `sell_when_free`), the bot opens the Nautilus Vault merchant
   (`#vault_merchant`) and sells what it looted that the rules would sell.
   It only ever sells items in its loot ledger (`data/loot_ledger_<name>.json`,
   what it kept from loot offers), so nothing the character already owned
   is touched.
9. **Party** (`hc/group.py`, `run.py --party Leader,Member,...`): our
   characters run in one process and share what each knows exactly (HP,
   mana, buffs, target). Before a follower logs in, the leader checks /who
   all for it, after first checking it can see itself; a follower who is
   online, or who can't be checked, is not logged in. The leader invites
   the others, waits for anyone far behind or low on HP or mana, and pulls.
   Followers follow, fight the leader's mob once it is near the leader, and
   rest when low. Single-target heals go to whoever in range is lowest, and
   "Me, then Group" buffs go to members missing them. A character's
   `party_steps` (for example a waypoint or door to reach the leader's
   zone) run before it assists.

## Rules for test runs

- Test accounts and characters only. World:MaxClientsPerIP is 2 (GMs are
  exempt), so a headless character plus one real client is the most a
  non-GM account can have on one IP.
- Credentials live only in `config.local.json` or a mounted file, never in
  git.
- No server rule, DB or restart changes from the client side. It is a player
  like any other.
