# How to Build a New Zone (Step by Step)

A **zone** is one area of the game world: a forest, a cave, a rift. This guide walks you through making a brand-new one, from 3D models to a place you can walk around in game.

You run one tool, **`make_zone.py`**, five times, once for each step. Each step makes files, and the next step uses them.

> **Heads-up about "M3":** there is **no M3 converter** in this project. The Hailstone client reads zones as **`.eqg` + `.zon`** files, and `make_zone.py build` writes those for you. The only Hailstone model converter we have is for **creatures** (monsters), and it writes **M2** files (`ryzom_m2.py`), not zones. You don't need it to build a zone. See "Extra: creatures" at the end.

---

## Words you'll see (mini dictionary)

| Word | What it means |
|---|---|
| **Python** | A programming language. Our tools are Python scripts (files ending in `.py`). |
| **CLI / terminal** | The text window where you type commands. (CLI = Command Line Interface.) |
| **JSON** | A plain text file of settings, written like `"name": value`. Your zone's "recipe." |
| **.glb** | A 3D model file (a tree, a rock, a tent). |
| **.eqg / .zon** | The zone files the **Hailstone** game client loads. They hold the ground and props. |
| **Hailstone** | The new game client (the program players run). |
| **Server** | The computer that runs the game world ("the box"). |
| **DB (database)** | Where the server keeps its lists: zones, monsters, spawn spots. |
| **SQL** | The language used to talk to a database ("add this row", "show me that row"). |
| **Row / table** | A database is made of tables (like spreadsheets). Each line is a row. |
| **Spawn** | A spot where a monster appears. |
| **.map** | The server's **collision** file: where the ground and walls are, so things don't fall through. |
| **.nav (navmesh)** | The server's **walking** file: where monsters are allowed to walk. |
| **Lua** | A small scripting language the server uses for zone events (like the boss). |
| **SSH** | A secure way to send commands and files to the server from your PC. |
| **Docker** | A box-inside-the-server that runs a program in its own clean space. |

---

## What You Need Before You Start

### Tools (on your PC)

- **Python 3** with the `numpy` and `Pillow` packages.
  - Check: `python --version`
  - Install packages if missing: `pip install numpy pillow`
- The **Zone Kit** folder: `C:\NMS\riftzones\zonekit\`
  - `make_zone.py`: the main tool.
  - `README.md`: the kit's own notes.
  - `example_forest.json`: a sample recipe to copy.
  - `local.json`: how to reach the server (SSH settings). **Keep it private.** Never share it.
  - `race_models.inc`: a list used to check monster models (only for "premade" zones).
- **`C:\NMS\lego\lib\pfs.py`**: a helper `make_zone.py` loads to pack `.eqg` files. It must exist.
- **`C:\NMS\maptools\work_orrery\azone.exe`** and **`zlib1.dll`**: these make the server's `.map` file.
- **`utils/scripts/rift/gen_zone_spawns.py`** in this server repo: writes the spawn SQL and Lua.

### Things on the server (already set up)

- The **`voidforged-navbuild`** Docker image (builds the `.nav`).
- The server's backup script `~/voidforged/src/docker/backup.sh`.
- SSH access with the key named in `local.json`.

### Your art

- A folder of **`.glb` or `.obj` models** (trees, rocks, tents...). OBJ files are converted for you (see Step 1b). Textures sit next to them or in a `../Textures` folder.
- **Only models you made or have the rights to** (CC0 or a licence that allows it).
- Keep the whole zone under about **450,000 triangles**. Above that, Hailstone loads slowly.

### Numbers you need to pick

- **`zone`**: a short name, letters and digits only (example: `vfrift03`).
- **`zone_id`**: a free number from **900 to 995**. The deploy step refuses one that is already taken.
- **Monster NPC ids**: the monsters to spawn. They must already exist in the database (`npc_types` table).

---

## Step-by-Step Zone Build

Open a terminal **in the Zone Kit folder** first. Every command below runs from there.

```powershell
cd C:\NMS\riftzones\zonekit
```

### Step 1: Make your recipe (JSON file)

Copy the example and give it your zone's name:

```powershell
copy example_forest.json my_zone.json
```

Open `my_zone.json` and change at least these settings:

| Setting | What to put |
|---|---|
| `zone` | your short name, e.g. `"myzone"` |
| `zone_id` | a free number 900-995, e.g. `950` |
| `long_name` | the name players see, e.g. `"Mossy Hollow"` |
| `kit` | the folder that holds your `.glb` files |
| `copy_zone_row_from` | a zone whose sky, fog and weather you copy (`"gfaydark"` = outdoor forest) |
| `seed` | any number. A different number gives a different random layout. |
| `spawns.roles` | your monster ids: `trash` (regular), `named` (tougher), `boss` |
| `min_status` | keep `255` (GMs only) until the zone is ready for players |

Model names in the recipe are the file names **without** `.glb` (`tree.glb` → `"tree"`).

**Already have a finished `.eqg` zone?** Use `"premade": "C:/path/to/myzone.eqg"` instead of the `kit`/`scatter`/`camps` parts. See "Bring your own zone" in the kit's `README.md`.

### Step 1b (only if you have an OBJ file)

An **OBJ** (`.obj`) is another common 3D model file. It often comes with a `.mtl` file (its colours) and some pictures (its textures). The Zone Kit reads OBJ files **directly**, so you don't need Blender. A helper called `obj2glb.py` turns each OBJ into a `.glb` behind the scenes and saves it in `zonekit\objcache\`, so it only converts once (and again if you change the OBJ).

1. **Keep the files together.** Put the `.obj`, its `.mtl` and its texture pictures in the same folder (or the pictures in a `textures` folder next to it).
2. **Is it one prop, or a whole level?**
   - **One prop** (a tree, a hut): put the `.obj` (+ `.mtl` + pictures) in your `kit` folder. Use its name without `.obj` in `scatter` or `camps`, like any other model (`hut.obj` → `"hut"`). Then go on to Step 2.
   - **A whole level** (ground and buildings together): turn it into zone files with `glb2zone.py`. It takes the `.obj` straight in:
     ```powershell
     python glb2zone.py C:\path\to\myzone.obj myzone --scale 5
     ```
     This makes `imports\myzone\myzone.eqg` and `myzone.zon`. In your recipe, use `"premade": "imports/myzone/myzone.eqg"` (see "Bring your own zone" in the kit's `README.md`). Then go on to Step 2.
3. **Get the size right.** `--scale` changes metres into game units. A player is about 6 units tall. At `--scale 1`, a 1-metre thing is 1 unit, which is tiny. The tool prints the size; start with `5` and check it in game.
4. **Optional check.** Convert an OBJ by hand to see if it reads cleanly. It prints the point, triangle, material and texture counts, and warns about any missing pictures:
   ```powershell
   python obj2glb.py C:\path\to\hut.obj
   ```
   This writes `hut.glb` next to the `.obj`.

What it understands: shapes of any number of sides, colours (`Kd`), textures (`map_Kd`), see-through (`d`/`Tr`, `map_d`) and normal maps (`map_Bump`/`norm`). An OBJ with no normals gets flat (blocky) shading.

### Step 2: Build the zone files

```powershell
python make_zone.py build my_zone.json
```

- Takes about 20 seconds.
- **Makes** (in `out\myzone\`):
  - `myzone.eqg` and `myzone.zon`: the zone for the Hailstone client.
  - `myzone_chr.txt`: which monster models the client loads early.
  - `layout.json`: where everything goes (starts, camps, spawns).
  - `preview.png`: a picture from above.
- **Look at `preview.png`.** Cyan squares = start spots, red dots = regular monsters, orange = named, pink = boss.
- Don't like it? Change `seed` (or other settings) and run Step 2 again.

### Step 3: Make the server's collision map

```powershell
python make_zone.py map my_zone.json
```

- Runs `azone.exe`, then cleans up the result.
- **Makes:** `out\myzone\myzone.map`.

### Step 4: Make the navmesh and check every spawn

```powershell
python make_zone.py nav my_zone.json
```

- Sends the `.map` to the server over SSH and builds the `.nav` inside Docker.
- Then checks that every spawn spot is reachable.
- **Makes:** `myzone.nav` (it **stays on the server** until Step 6).
- **Must say:** `off mesh ... 0`, and every point in `region #0`. If not, see Troubleshooting.

### Step 5: Make the spawn SQL and Lua

```powershell
python make_zone.py spawns my_zone.json
```

- Runs `gen_zone_spawns.py` from the server repo.
- **Makes** (in `out\myzone\server\`):
  - `myzone_v0_spawns.sql`: the spawn rows for the database.
  - `quests\myzone\...`: Lua stubs for the boss and the controller.

> **Shortcut:** Steps 2 through 5 in one go (it never deploys):
> ```powershell
> python make_zone.py all my_zone.json
> ```

### Step 6: Put it on the server (deploy)

This changes the **live** server, so it stops and asks first. **Get the server owner's OK before you run it.**

```powershell
python make_zone.py deploy my_zone.json
```

- Type `yes` when asked. Anything else stops with nothing changed.
- What it does is in the next section.

### Step 7: Put the files in the game client

Copy these three files from `out\myzone\` into the **Hailstone client's main folder** (next to the `.exe`):

- `myzone.eqg`
- `myzone.zon`
- `myzone_chr.txt`

### Step 8: Visit your zone

In game, as a GM, type:

```
#zone 950
```

Use the **number**. The short name only works after the next server restart.

---

## Putting the Zone Into the Database

`deploy` does all of this for you. Here is what happens, so you know what to check.

### 1. It makes a backup first

It runs `backup.sh` on the server, so the database can be put back if something goes wrong.

### 2. It checks your zone number is free

It looks for your `zone_id` in the `zone` table. If another zone already has it, deploy stops.

### 3. It adds one row to the `zone` table

It **copies** the row of the zone in `copy_zone_row_from` (for sky, fog, weather) and changes:

| Column | Set to |
|---|---|
| `zoneidnumber` | your `zone_id` |
| `short_name`, `file_name` | your `zone` |
| `long_name` | your `long_name` |
| `safe_x`, `safe_y`, `safe_z` | the safe spot from `layout.json` (where you appear) |
| `min_status` | your `min_status` (255 = GMs only) |
| `min_level`, `flag_needed`, `expansion` | 0, empty, 0 (anyone allowed, once `min_status` allows it) |

Extra columns (like fog colour) can be set with `"zone_set": {"fog_red": 30}` in your recipe.

### 4. It adds the spawns (3 tables)

From `myzone_v0_spawns.sql`:

| Table | What one row means |
|---|---|
| `spawngroup` | a "slot" that picks a monster (named after your zone, so a rerun replaces old ones) |
| `spawnentry` | which monster ids that slot can pick, and how likely each is |
| `spawn2` | **where** the slot is: zone, x, y, z, facing, respawn time |

The SQL first **deletes** this zone's old spawn rows, then adds new ones. That makes it safe to rerun.

**New monsters?** If your spawns use NPCs that aren't in the database yet, put their SQL in a file and list it in the recipe: `"extra_sql": ["my_npcs.sql"]`. It runs before the spawns.

### 5. It copies the server files

- `myzone.map` → `~/voidforged/runtime/maps/base/`
- `myzone.nav` → `~/voidforged/runtime/maps/nav/`
- Lua → `~/voidforged/runtime/quests/myzone/`

### 6. It restarts idle zone processes

Only the **empty** ones (nobody is in them), so they learn about the new zone. Players aren't affected.

### Double-check it worked

Deploy prints a small table at the end. You want to see:

- Your `zoneidnumber`, `short_name`, `long_name` and `min_status`.
- A **spawns** count that matches the number of spawn points (about 300).

Want to check again later? On the server, this SQL shows the same thing (`myzone` = your short name):

```sql
SELECT zoneidnumber, short_name, long_name, min_status FROM zone WHERE short_name='myzone';
SELECT COUNT(*) AS spawns FROM spawn2 WHERE zone='myzone';
```

---

## Quick Troubleshooting / Sanity Check

- **Nav check says points are "off mesh".**
  - A big prop is sitting on a spawn spot. Change `seed` or make the prop `scale` smaller, then rerun `all`.
- **`#zone 950` says it can't find the zone.**
  - In game, type `#reload zone`, then `#reload content_flags`, then try again.
- **Hailstone is stuck at "Entering the zone" 20%.**
  - Zone processes still had the old zone list. Rerun `deploy` (safe to rerun) or ask for an idle-zone restart.
- **Black screen or no ground in game.**
  - The `.eqg`/`.zon` are in the wrong folder. They go **next to the Hailstone `.exe`**.
- **Deploy says "zone id ... already belongs to ...".**
  - Pick another `zone_id` between 900 and 995.
- **Deploy says "run ... spawns first".**
  - You skipped Step 5. Run `python make_zone.py spawns my_zone.json`.
- **Monsters show as a T-posed default man ("Doug").**
  - The client doesn't have that monster's model. Set `chr_from`, or pick monsters with models the client has.
- **My OBJ model has no colours, or it's grey.**
  - Look for `warning: ... not found` when it converts. Put the `.mtl` and pictures next to the `.obj`. The `.mtl` name must match the `mtllib` line inside the `.obj`.
- **My OBJ level is tiny, huge, or lying on its side.**
  - Tiny or huge: change `--scale` in `glb2zone.py`. On its side: the file was saved Z-up; rotate it in a 3D program (like Blender) and save it again.
- **I changed the OBJ but the old version shows up.**
  - Delete the matching file in `zonekit\objcache\` and build again.
- **Zone loads very slowly.**
  - Too many triangles (the build prints the count). Use fewer or simpler props, or lower `max_texture` to `512`.
- **Players can get in too early.**
  - Keep `min_status` at `255` until the zone is tested.

---

## Extra: New Monster Models (M2 creatures)

You don't need this to build a zone. It's for adding **new-looking monsters** to Hailstone.

> **Tested 2026-12-10, works end to end:** self-built Hailstone (commit d67d5e07), pack in `textures\default`, a test NPC (id 1299001) with `npc_types.model = 10000` showed the Mektoub. Spawn a DB NPC by id with `#npctypespawn <id>` (`#spawn` takes a name and makes a plain human).

### More words

| Word | What it means |
|---|---|
| **M2** | A 3D monster file format Hailstone can read. It holds the body, the skeleton and the moves. |
| **Skeleton / bones** | Invisible "bones" inside the model that bend the body when it moves. |
| **Animation (clip)** | One move: walk, run, attack, die. |
| **Race number** | The number the server uses to say "this monster looks like *that*." New ones start at **10000**. |
| **Pack** | A folder of extra art Hailstone loads on top of the normal game. |
| **MPQ** | One big archive file (like a zip) that holds the models and their tables. |
| **DBC** | A small table file inside the MPQ that lists models and animations. |

### What you need

- The M2 writer: `C:\NMS\riftzones\zonekit\ryzom_m2.py` (Python 3 + `numpy`).
- The Ryzom monster files it reads: a skeleton (`.skel`), a body (`.shape`), animation clips (`.anim`) and a texture picture. These come from the Ryzom Core art, which is CC-BY-SA, so the pack ships a `CREDITS.txt`.
- The new Hailstone release.

### Step 1: Add the monster to the list

Open `ryzom_m2.py` and find `CREATURES`. Add one line per monster:

```python
dict(display=2, race=10001, name='Kitin', like=42, skel='....skel', shape='....shape',
     prefix='....', set='kitin', texture='..../texture.png'),
```

| Field | What to put |
|---|---|
| `display` | the next free display number (1, 2, 3...) |
| `race` | the next free race number from **10000** up (never reuse a number) |
| `name` | the monster's name |
| `like` | an old race number it acts like (for things like size and sounds). `42` = wolf |
| `skel`, `shape`, `prefix`, `texture` | the Ryzom files, and the start of its clip names |
| `set` | which move list to use (next step) |

### Step 2: Match the moves

In `SETS`, list which Ryzom clip plays for each Hailstone move (`Stand`, `Walk`, `Run`, `AttackUnarmed`, `Death`...). Copy the `'mektoub'` set as a start. Moves you leave out fall back to a similar one (for example, `Attack2H` falls back to `AttackUnarmed`).

### Step 3: Build the pack

```powershell
cd C:\NMS\riftzones\zonekit
python ryzom_m2.py build
```

It **makes** `zonekit\m2pack\VoidforgedRyzom\`:

- `archives\patch-voidforged.MPQ`: every model, picture and table in one file.
- `m2\assets.txt`: tells Hailstone where the archive is.
- `m2\eq_race_model_overrides.txt`: one `[race 10000]` block per monster.
- `CREDITS.txt`: the art licence note.

All monsters go in **one** pack and **one** MPQ. Rebuild the whole pack every time you add one.

### Step 4: Load the pack in Hailstone

1. Copy the whole `VoidforgedRyzom` folder into the `hailstone\textures\` folder that sits next to `hailstone.exe` (make `textures` if it is missing). You should end up with `hailstone\textures\VoidforgedRyzom\m2\assets.txt`, which must say `mpq = archives`.
2. In Hailstone, pick the pack in its asset-pack settings.

### Step 5: Look at it in game (no server change yet)

Target any monster and type:

```
/debug_m2_creature_change 1
```

The `1` is the `display` number. The target should turn into your monster. Check:

- **Size:** about as tall as you expect?
- **Facing:** walks forward, not sideways or backwards?
- **Moves:** stand, walk, run, attack and die all play?

Changed something? Rebuild (Step 3), copy the pack again, and **change zones** to see it.

### Step 6: Make the server use it

Once it looks right, give a monster the new race number in the database. Use the `npc_types` table's **`model`** column, not `race`. When `model` isn't 0, the server shows that look to players but keeps the old `race` for game rules, so nothing else about the monster changes:

```sql
UPDATE npc_types SET model = 10000 WHERE id = <test npc id>;
```

To put it back, set `model = 0`.

> **Database rule:** make a backup and get the server owner's OK first, like any database change.

Then spawn that monster and look at it in Hailstone.

> **Still to check:** that the server lets a race number above 10000 through without changing it. If it doesn't, the server needs a small code change first.

### Creature troubleshooting

- **The monster is invisible or a default man ("Doug").** The pack isn't selected, or it isn't in `textures\`. Check Step 4.
- **Wrong size.** Change `SCALE` in `ryzom_m2.py`, rebuild, change zones.
- **It slides or "moonwalks."** The walk or run clip in `SETS` is the wrong one, or it moves too fast. Pick another clip.
- **A move is missing.** Add it to that monster's set in `SETS`.
- **Two monsters look the same.** Each one needs its own `display` **and** `race` number.
