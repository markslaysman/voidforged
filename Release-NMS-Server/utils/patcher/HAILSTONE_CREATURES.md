# Getting the Voidforged Creatures in Hailstone

Voidforged has new creature models. Only the Hailstone client can show them.
The Voidforged Patcher can put them into Hailstone for you.
This guide shows you how.

---

## What you need

- The **Voidforged Patcher** (`VoidPatcher.exe`), version 1.4.0 or newer (1.4.1 or newer if you use your own merged creature tables).
  It updates itself, so just run it like you always do.
- **Hailstone**, already installed somewhere on your computer.
- About **100 MB** of free space for the first download.

---

## Step 1: Tell the patcher where Hailstone is (one time only)

1. Open the Voidforged Patcher.
2. At the bottom of the window, click **"Using Hailstone? Choose its folder"**.
3. Find the folder that has `hailstone.exe` in it, and click **OK**.
4. The bottom line now says **"Hailstone folder:"** and shows the folder you picked.

The patcher remembers this folder. You only do this once.

> **Tip:** Want to change it later? Click the folder name at the bottom of the
> patcher and pick a new folder.

---

## Step 2: Patch

1. **Close Hailstone** if it is open. (If it is open, some files have to wait for the next patch.)
2. Click **Patch** in the patcher.
3. Wait for it to say **"Patching complete"** or **"Everything is up to date."**

The first time, the patcher downloads the creature pack (about 95 MB).
After that, it only downloads files that changed.

---

## Step 3: Play

Click **Play Hailstone** in the patcher. That's it!

---

## How to tell it worked

Look at the patcher's log (the big text box). You should see a line like:

```
Hailstone texture pack: C:\...\hailstone\textures\default
```

That is where the creatures were put.

---

## Where the files go

Hailstone keeps "texture packs" in its `textures` folder.
The patcher puts the creatures in the pack **Hailstone is using right now**.
Most people use the `default` pack.

The patcher adds or updates only these 4 files:

| File | What it is |
|---|---|
| `archives\patch-voidforged.MPQ` | The creature models and their skins (the big one) |
| `m2\assets.txt` | Tells Hailstone where the models are |
| `m2\eq_race_model_overrides.txt` | The list of creatures (race numbers) |
| `voidforged-creatures-credits.txt` | Credits for the artists |

**It does not touch anything else.** Your settings, your UI, your other
textures, and your other packs are all left alone.

---

## Using a different texture pack?

If you picked a different pack in Hailstone's **Options**, the patcher
puts the creatures in that pack instead.

**Switched to a new pack?** Run the patcher again. It will add the creatures to the new pack.

**Texture packs turned off?** If Hailstone's texture setting is **off**,
the patcher skips the creatures and tells you in the log. Turn a pack on in
Hailstone's Options, then patch again.

---

## Adding your own creature models (advanced)

You can add your own creatures to the creature list. For example, you
could use models from another game you own. To keep them safe, follow one rule:

### Use race numbers 20000 and up

- **Below 20000** belongs to Voidforged. The patcher will replace these blocks with ours.
- **20000 and up** belongs to **you**. The patcher keeps these blocks, even when it updates the list.

So in `m2\eq_race_model_overrides.txt`, your blocks should look like this:

```
[race 20001]
creaturedisplay = 12345
scale = 1
```

When the patcher updates the list, it puts our part back and adds your
20000+ blocks to the end. The log says:
**"Kept your own creature races (20000 and up)."**

### Your own merged creature tables (patch-zz-local.MPQ)

Hailstone reads only **one** copy of the creature tables. If you made your own
merged pack (it puts `archives\patch-zz-local.MPQ` in your texture pack), that
file holds your own rows **and** a copy of ours. From version **1.4.1**, the
patcher keeps that copy up to date for you after each patch:

- It takes your own rows from your `patch-zz-local.MPQ` itself (nothing is read
  from anywhere else, and nothing is ever sent).
- It adds the Voidforged rows from the `patch-voidforged.MPQ` it just installed.
- It keeps the old file as `patch-zz-local.MPQ.bak`.
- If anything goes wrong, it leaves your file as it was and says so in the log.

The log says **"Updated your own creature pack (patch-zz-local.MPQ)"** when it
did this. No `patch-zz-local.MPQ`? Nothing happens.

Voidforged creature rows use display numbers **70000 and up** and model numbers
**20000 and up**. Keep your own rows below those numbers.

### Do not edit these

- `archives\patch-voidforged.MPQ`
- `m2\assets.txt`
- Any `[race]` block **below 20000**

The next patch puts the Voidforged version back. Any changes you made there will be lost.

> **Important:** Your own models stay on your computer. Voidforged never sends
> them to anyone, and other players will not see them unless they set them up too.
> If the models come from another game, follow that game's rules.

---

## Problems and fixes

| Problem | What to do |
|---|---|
| I don't see the new creatures | Make sure you picked your Hailstone folder (Step 1), then patch again. Restart Hailstone after patching. |
| The log says a file is "in use" | Hailstone was open. Close it, then click **Patch** again. |
| The log says texture packs are switched off | Turn a texture pack on in Hailstone's Options, then patch again. |
| I changed texture packs and the creatures are gone | Run the patcher again. It adds them to the pack you're using now. |
| My own creatures disappeared | Check their race numbers. Only blocks numbered **20000 and up** are kept. |
| Hailstone crashes when zoning | Turn off neighbour-zone streaming in Hailstone's settings and try again. |
| I use the regular EverQuest (RoF2) client, not Hailstone | You don't need to do anything. The patcher only downloads the creatures if you picked a Hailstone folder. |

Still stuck? Post in **#bugs** on Discord. Include what the patcher log says.
